# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_conversations
#
#  id                         :bigint           not null, primary key
#  available_model_tools      :jsonb            not null
#  available_user_tools       :jsonb            not null
#  config                     :jsonb            not null
#  conversation_entries_count :integer          default(0), not null
#  creator_type               :string           not null
#  generating_entry_response  :boolean          default(FALSE), not null
#  latest_entry_at            :datetime
#  llm_messages_max_length    :integer
#  llm_model_key              :string           not null
#  requested_language_key     :string
#  response_format            :integer          default("text"), not null
#  source_type                :string
#  subject_type               :string
#  system_prompt              :text
#  type                       :string           not null
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  creator_id                 :bigint           not null
#  source_id                  :bigint
#  subject_id                 :bigint
#
# Indexes
#
#  index_raif_conversations_on_created_at  (created_at)
#  index_raif_conversations_on_creator     (creator_type,creator_id)
#  index_raif_conversations_on_source      (source_type,source_id)
#  index_raif_conversations_on_subject     (subject_type,subject_id)
#
class Raif::Conversation < Raif::ApplicationRecord
  prepend Raif::Concerns::HasPromptTemplates

  include Raif::Concerns::HasLlm
  include Raif::Concerns::HasRequestedLanguage
  include Raif::Concerns::HasAvailableModelTools
  include Raif::Concerns::LlmResponseParsing
  include Raif::Concerns::LlmPromptCaching
  include Raif::Concerns::LlmDataRetention
  include Raif::Concerns::LlmReasoningEffort

  belongs_to :creator, polymorphic: true
  belongs_to :source, polymorphic: true, optional: true
  belongs_to :subject, polymorphic: true, optional: true

  class << self
    def before_prompt_model_for_entry_response(&block)
      @before_prompt_model_for_entry_response_blocks ||= []
      @before_prompt_model_for_entry_response_blocks << block if block
    end

    def before_prompt_model_for_entry_response_blocks
      blocks = []

      # Collect blocks from ancestors (in reverse order so parent blocks run first)
      ancestors.reverse_each do |klass|
        if klass.instance_variable_defined?(:@before_prompt_model_for_entry_response_blocks)
          blocks.concat(klass.instance_variable_get(:@before_prompt_model_for_entry_response_blocks))
        end
      end

      blocks
    end
  end

  has_many :entries, class_name: "Raif::ConversationEntry", dependent: :destroy, foreign_key: :raif_conversation_id, inverse_of: :raif_conversation

  validates :type, inclusion: { in: ->{ Raif.config.conversation_types } }

  after_initialize -> { self.available_model_tools ||= [] }
  after_initialize -> { self.available_user_tools ||= [] }
  after_initialize -> { self.llm_messages_max_length ||= Raif.config.conversation_llm_messages_max_length_default }
  after_initialize -> { self.config ||= {} }

  before_validation ->{ self.type ||= "Raif::Conversation" }, on: :create

  def build_system_prompt
    <<~PROMPT.strip
      #{system_prompt_intro}
      #{system_prompt_language_preference}
    PROMPT
  end

  def system_prompt_intro
    sp = Raif.config.conversation_system_prompt_intro
    sp.respond_to?(:call) ? sp.call(self) : sp
  end

  # i18n-tasks-use t('raif.conversation.initial_chat_message')
  def initial_chat_message
    I18n.t("#{self.class.name.underscore.gsub("/", ".")}.initial_chat_message")
  end

  def initial_chat_message_partial_path
    "raif/conversations/initial_chat_message"
  end

  # Override to refresh a custom UI on success or failure. A failed tool can
  # reach this hook from both the tool and the entry job, so keep it idempotent.
  def broadcast_entry_processed(entry:)
    Turbo::StreamsChannel.broadcast_render_to self,
      partial: "raif/conversations/entry_processed",
      locals: { conversation: self, conversation_entry: entry }
  end

  # @param entry [Raif::ConversationEntry]
  # @param extra_messages [Array<Hash>] Additional in-memory messages appended to
  #   this attempt's LLM request only. These are captured on the resulting
  #   `ModelCompletion.messages` for admin/debugging, but they are NOT persisted
  #   as `ConversationEntry` history — the user never sees them in chat UI. Used
  #   by the conversation entry retry loop to feed synthetic corrective feedback
  #   to the model after an invalid tool call.
  def prompt_model_for_entry_response(entry:, extra_messages: [], &block)
    self.class.before_prompt_model_for_entry_response_blocks.each do |callback_block|
      instance_exec(entry, &callback_block)
    end

    self.system_prompt = build_system_prompt
    self.generating_entry_response = true
    save!

    messages = llm_messages
    messages.concat(extra_messages) if extra_messages.present?

    model_completion = llm.chat(
      messages: messages,
      source: entry,
      response_format: response_format.to_sym,
      system_prompt: system_prompt,
      available_model_tools: available_model_tools,
      anthropic_prompt_caching_enabled: self.class.anthropic_prompt_caching_enabled,
      bedrock_prompt_caching_enabled: self.class.bedrock_prompt_caching_enabled,
      open_ai_store_responses: self.class.open_ai_store_responses,
      open_router_data_collection: self.class.open_router_data_collection,
      open_router_zdr: self.class.open_router_zdr,
      reasoning_effort: reasoning_effort_for(llm),
      &block
    )

    self.generating_entry_response = false
    save!

    model_completion
  rescue StandardError => e
    Rails.logger.error("Error processing conversation entry ##{entry.id}. #{e.message}")
    Rails.logger.error(e.backtrace.join("\n"))

    record_failed_entry_response(entry)
    Rails.error.report(e, handled: true, severity: :error, context: { component: "raif_conversation", action: "prompt_model_for_entry_response" })

    nil
  end

  def process_model_response_message(message:, entry:)
    # no-op by default.
    # Override in subclasses for type-specific processing of the model response message.
    #
    # IMPORTANT: this method is invoked on every streaming chunk and on every
    # retry attempt made by {Raif::ConversationEntry#process_entry!}. Do NOT
    # put persistent side effects (DB writes, broadcasts, external calls) in
    # here — those belong in {#on_entry_finalized}, which runs once the entry
    # is finalized and never for a discarded retry attempt.
    message
  end

  # Called after a {Raif::ConversationEntry} has been successfully finalized
  # (model response saved, all developer-managed tool calls validated and
  # ended, entry transitioned to `completed!`). This is the correct place for
  # per-entry side effects such as creating dependent records, enqueuing
  # follow-up work, or broadcasting UI updates tied to the final response —
  # anything you do NOT want re-executing for attempts that were discarded by
  # the retry loop, or for intermediate streaming callbacks.
  #
  # For an entry that dispatched tool calls, the hook runs in a transaction that
  # holds the entry's row lock, with the follow-up entry and the finalized_at
  # write. If the process stops before that transaction commits, its database
  # writes roll back and recovery runs the hook again. Effects outside the
  # database (an API call, an email) can then happen twice, so keep the hook
  # idempotent.
  #
  # No-op by default. Subclasses may override.
  #
  # @param entry [Raif::ConversationEntry] the freshly-finalized entry.
  def on_entry_finalized(entry:)
    # no-op by default.
  end

  # Restores host context around every step that works on an entry: generating
  # its response, each of its tool jobs, and the continuation that a deadline or
  # a host `complete!` call starts. Those steps run in jobs, outside the request
  # that created the entry, so per-request state is gone unless this method sets
  # it again. The entry carries its own `execution_context` for that purpose.
  # Override it and yield:
  #
  #   def with_run_context(entry:)
  #     Current.set(account_id: entry.execution_context["account_id"]) { yield }
  #   end
  def with_run_context(entry:)
    yield
  end

  def llm_messages
    messages = []

    # Apply max length limit to entries if configured (nil means no limit)
    included_entries = entries.oldest_first.includes(:raif_model_tool_invocations)
    included_entries = included_entries.last(llm_messages_max_length) if llm_messages_max_length.present?

    included_entries.each do |entry|
      unless entry.user_message.blank?
        messages << Raif::Messages::UserMessage.new(content: llm_user_message_content(entry)).to_h
      end

      next unless entry.completed?

      assistant_message = llm_assistant_message_content(entry).presence
      tool_invocations = entry.tool_invocations_in_call_order
      if tool_invocations.empty?
        messages << Raif::Messages::AssistantMessage.new(content: assistant_message).to_h if assistant_message
        next
      end

      tool_invocations.each_with_index do |invocation, index|
        arguments = llm_tool_call_arguments(invocation)
        unless arguments.is_a?(Hash)
          messages << Raif::Messages::AssistantMessage.new(content: assistant_message).to_h if index.zero? && assistant_message
          # A user message, like the tool result it replaces: some providers reject a request that ends with an assistant message.
          messages << Raif::Messages::UserMessage.new(content: "Tool exchange withheld.").to_h
          next
        end

        messages << invocation.as_tool_call_message(arguments: arguments, assistant_message: index.zero? ? assistant_message : nil)
        messages << invocation.as_tool_call_result_message(result: tool_result_for_llm(invocation))
      end
    end

    messages
  end

  # The text the model receives for an entry's user message. The entry's
  # `user_message` is what the person typed and what the conversation shows;
  # override this to send the model more than that, such as context recorded
  # on the entry when it was created. Return the same text for the same entry
  # on every call: each later prompt replays it, and a provider's prompt cache
  # only reuses a history whose earlier messages are unchanged.
  # Raif calls it for every replayed entry with a non-blank `user_message`,
  # including older entries whose execution_context is nil.
  def llm_user_message_content(entry)
    entry.user_message
  end

  # Return blank to omit the reply or the preface to the first tool call.
  def llm_assistant_message_content(entry)
    entry.model_response_message
  end

  # Return nil to withhold the call and its paired result. The text before the
  # first call is still sent; #llm_assistant_message_content controls it. An
  # empty hash is a valid set of arguments for a tool with no parameters.
  def llm_tool_call_arguments(invocation)
    invocation.tool_arguments
  end

  def available_user_tool_classes
    available_user_tools.map(&:constantize)
  end

private

  # Both writes skip validation and are tried on their own, so a conversation or
  # entry that no longer passes validation cannot leave the entry pending, the
  # flag set, or the original error unreported.
  def record_failed_entry_response(entry)
    self.generating_entry_response = false

    begin
      update_column(:generating_entry_response, false) if persisted?
    rescue StandardError => e
      Rails.logger.error("Error clearing generating_entry_response on conversation ##{id}. #{e.message}")
    end

    begin
      entry.fail_without_validation!
    rescue StandardError => e
      Rails.logger.error("Error marking conversation entry ##{entry.id} failed. #{e.message}")
    end
  end

  def tool_result_for_llm(tool_invocation)
    # The model-facing tool-result payload. Tools that need to send a different
    # shape than `invocation.result` (or that want to render live state at
    # message-build time) override `format_result_for_llm` on the tool class.
    # Falls back to the raw persisted result when the formatter returns blank.
    return tool_invocation.error_result_for_llm if tool_invocation.failed?

    tool_invocation.format_result_for_llm.presence || tool_invocation.result
  end

end
