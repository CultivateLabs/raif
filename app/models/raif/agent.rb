# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_agents
#
#  id                     :bigint           not null, primary key
#  available_model_tools  :jsonb            not null
#  completed_at           :datetime
#  conversation_history   :jsonb            not null
#  creator_type           :string           not null
#  failed_at              :datetime
#  failure_reason         :text
#  final_answer           :text
#  iteration_count        :integer          default(0), not null
#  llm_model_key          :string           not null
#  max_iterations         :integer          default(10), not null
#  requested_language_key :string
#  run_with               :jsonb
#  source_type            :string
#  started_at             :datetime
#  system_prompt          :text
#  task                   :text
#  type                   :string           not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  creator_id             :bigint           not null
#  source_id              :bigint
#
# Indexes
#
#  index_raif_agents_on_created_at  (created_at)
#  index_raif_agents_on_creator     (creator_type,creator_id)
#  index_raif_agents_on_source      (source_type,source_id)
#
module Raif
  class Agent < ApplicationRecord
    prepend Raif::Concerns::HasPromptTemplates

    include Raif::Concerns::HasLlm
    include Raif::Concerns::HasRequestedLanguage
    include Raif::Concerns::HasAvailableModelTools
    include Raif::Concerns::HasRuntimeDuration
    include Raif::Concerns::InvokesModelTools
    include Raif::Concerns::AgentInferenceStats
    include Raif::Concerns::LlmPromptCaching
    include Raif::Concerns::LlmDataRetention
    include Raif::Concerns::LlmReasoningEffort
    include Raif::Concerns::RunWith

    # Whether the agent may make multiple tool calls in a single iteration. When
    # false, a completion containing more than one tool call is rejected and the
    # model is asked to call one tool at a time (the historical behavior).
    class_attribute :parallel_tool_calls, instance_writer: false, default: true

    # Optional cap on the number of tool calls accepted in a single iteration.
    # nil means uncapped. A batch exceeding the cap is rejected with corrective
    # feedback rather than partially invoked.
    class_attribute :max_tool_calls_per_iteration, instance_writer: false, default: nil

    # When true, an exception raised by a tool does not fail the run. The agent
    # reports it through Rails.error, marks the invocation failed, and sends the
    # model an error as that call's result so it can try another approach. Override
    # #recoverable_tool_error? to let other errors fail the run. A model_completion_authorizer
    # veto fails the run by default.
    class_attribute :recover_from_tool_errors, instance_writer: false, default: true

    belongs_to :creator, polymorphic: true
    belongs_to :source, polymorphic: true, optional: true

    has_many :raif_model_completions, as: :source, dependent: :destroy, class_name: "Raif::ModelCompletion"

    after_initialize -> { self.available_model_tools ||= [] }
    after_initialize -> { self.conversation_history ||= [] }
    after_initialize -> { self.run_with ||= {} }

    boolean_timestamp :started_at
    boolean_timestamp :completed_at
    boolean_timestamp :failed_at

    validates :type, inclusion: { in: ->{ Raif.config.agent_types } }
    validates :task, presence: true
    validates :system_prompt, presence: true
    validates :max_iterations, presence: true, numericality: { greater_than: 0 }

    before_validation -> {
      populate_default_model_tools
      self.system_prompt ||= build_system_prompt
    },
      on: :create

    attr_accessor :on_conversation_history_entry

    # Runs the agent and returns a Raif::Agent.
    # If a block is given, it will be called each time a new entry is added to the agent's conversation history.
    # The block will receive the Raif::Agent and the new entry as arguments:
    # agent = Raif::Agent.new(
    #   task: task,
    #   tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::FetchUrl],
    #   creator: creator
    # )
    #
    # agent.run! do |conversation_history_entry|
    #   Turbo::StreamsChannel.broadcast_append_to(
    #     :my_agent_channel,
    #     target: "agent-progress",
    #     partial: "my_partial_displaying_agent_progress",
    #     locals: { agent: agent, conversation_history_entry: conversation_history_entry }
    #   )
    # end
    #
    # The conversation_history_entry will be a hash with "role" and "content" keys:
    # { "role" => "assistant", "content" => "a message here" }
    #
    # @param block [Proc] Optional block to be called each time a new entry to the agent's conversation history is generated
    # @return [Raif::Agent] The agent that was created and run
    def run!(&block)
      self.on_conversation_history_entry = block_given? ? block : nil
      self.started_at = Time.current
      save!

      logger.debug <<~DEBUG
        --------------------------------
        Starting Agent Run
        --------------------------------
        System Prompt:
        #{system_prompt}

        Task: #{task}
      DEBUG

      add_conversation_history_entry(Raif::Messages::UserMessage.new(content: task).to_h)

      while iteration_count < max_iterations
        update_columns(iteration_count: iteration_count + 1)

        # Update the system prompt on each iteration in case it has changed since the last iteration
        self.system_prompt = build_system_prompt

        # Hook for subclasses to perform actions before the LLM chat (e.g., add warnings)
        before_iteration_llm_chat

        messages = messages_for_llm

        model_completion = llm.chat(
          messages: messages,
          source: self,
          system_prompt: system_prompt,
          available_model_tools: native_model_tools,
          tool_choice: tool_choice_for_iteration,
          allow_parallel_tool_calls: allow_parallel_tool_calls?,
          anthropic_prompt_caching_enabled: self.class.anthropic_prompt_caching_enabled,
          bedrock_prompt_caching_enabled: self.class.bedrock_prompt_caching_enabled,
          open_ai_store_responses: self.class.open_ai_store_responses,
          open_router_data_collection: self.class.open_router_data_collection,
          open_router_zdr: self.class.open_router_zdr,
          reasoning_effort: reasoning_effort_for(llm)
        )

        logger.debug <<~DEBUG
          --------------------------------
          Agent iteration #{iteration_count}
          Messages:
          #{JSON.pretty_generate(messages)}

          Response:
          #{model_completion.raw_response}
          --------------------------------
        DEBUG

        process_iteration_model_completion(model_completion)
        break if final_answer.present? || failed?
      end

      finalize_run!
      final_answer
    rescue StandardError => e
      self.failed_at ||= Time.current
      self.failure_reason ||= e.message
      save!

      raise
    end

    def final_iteration?
      iteration_count == max_iterations
    end

    # Per-tool invocation counts for the admin agent show page, keyed by tool
    # class name (e.g. "Raif::ModelTools::ProviderManaged::WebSearch") so the
    # `_list` partial can look up `counts[tool_class.name]`.
    #
    # Combines two sources:
    # - Developer-managed tools persist as Raif::ModelToolInvocation rows via
    #   Raif::ModelTool.invoke_tool.
    # - Provider-managed tools (e.g. Anthropic / OpenAI web_search) never reach
    #   that path - they live as `server_tool_use` / `web_search_call` blocks
    #   in each completion's `response_array` and are surfaced via
    #   ModelCompletion#provider_managed_tool_calls.
    def model_tool_invocation_counts
      counts = raif_model_tool_invocations.group(:tool_type).count

      raif_model_completions.find_each do |completion|
        Array(completion.provider_managed_tool_calls).each do |call|
          tool_klass = completion.available_model_tools_map[call["tool_name"]]
          next unless tool_klass

          counts[tool_klass.name] = (counts[tool_klass.name] || 0) + 1
        end
      end

      counts
    end

  private

    def populate_default_model_tools
      # no-op by default. Can be overridden by subclasses to add default model tools
    end

    def finalize_run!
      validate_successful_completion
      return if failed?

      completed!
    end

    def validate_successful_completion
      # no-op by default. Can be overridden by subclasses to enforce success criteria.
    end

    def process_iteration_model_completion(model_completion)
      raise NotImplementedError, "#{self.class.name} must implement process_iteration_model_completion"
    end

    def native_model_tools
      # no-op by default
    end

    # Hook for subclasses to perform actions before the LLM chat on each iteration
    # Override in subclasses to add warnings, context, etc.
    def before_iteration_llm_chat
      # no-op by default
    end

    # Hook for subclasses to specify tool_choice for the current iteration
    # Override in subclasses to force specific tools (e.g., on final iteration)
    # @return [Class, nil] A model tool class (e.g., Raif::ModelTools::AgentFinalAnswer), or nil for default behavior
    def tool_choice_for_iteration
      nil
    end

    # Hook for subclasses: whether the current iteration's request should permit
    # the provider to return multiple tool calls. Returns false here in the base
    # class. Raif::Agents::NativeToolCallingAgent overrides this and permits
    # parallel calls by default, controlled by its parallel_tool_calls class
    # attribute (default true) and Raif::Llm#supports_parallel_tool_calls?.
    # @return [Boolean]
    def allow_parallel_tool_calls?
      false
    end

    # Hook for subclasses to require a specific tool on the current iteration.
    # Override to align prompt warnings and provider-level tool_choice.
    # Overrides should be deterministic and side-effect free for a given iteration.
    # @return [Class, nil] A model tool class, or nil if no specific tool is required.
    def required_tool_for_iteration
      nil
    end

    # The messages sent to the provider for this iteration. Defaults to the
    # persisted conversation history. Subclasses override it when an entry's
    # model-facing content must be re-derived on every turn rather than read
    # back from storage.
    #
    # @return [Array<Hash>] Message hashes in provider-agnostic form.
    def messages_for_llm
      conversation_history
    end

    def add_conversation_history_entry(entry)
      # Tool results carry arbitrary external content (fetched pages, search
      # results) that can contain NUL bytes, which Postgres cannot store in a
      # jsonb column. Strip them before persisting so a single poisoned tool
      # result doesn't abort the whole agent run.
      entry_stringified = strip_null_bytes(entry.stringify_keys)
      conversation_history << entry_stringified
      save!
      on_conversation_history_entry.call(entry_stringified) if on_conversation_history_entry.present?
    end

    def strip_null_bytes(value)
      case value
      when String
        value.delete("\u0000")
      when Hash
        value.transform_values { |v| strip_null_bytes(v) }
      when Array
        value.map { |v| strip_null_bytes(v) }
      else
        value
      end
    end

    def fail_run!(reason)
      self.failed_at ||= Time.current
      self.failure_reason ||= reason
      save!
    end

    def build_system_prompt
      raise NotImplementedError, "Subclasses of Raif::Agent must implement build_system_prompt"
    end

  end
end
