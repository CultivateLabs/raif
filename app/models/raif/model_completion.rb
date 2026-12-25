# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_model_completions
#
#  id                             :bigint           not null, primary key
#  available_model_tools          :jsonb            not null
#  cache_creation_input_tokens    :integer
#  cache_read_input_tokens        :integer
#  citations                      :jsonb
#  completed_at                   :datetime
#  completion_tokens              :integer
#  failed_at                      :datetime
#  failure_error                  :string
#  failure_reason                 :text
#  failure_response_body          :text
#  failure_response_status        :integer
#  llm_model_key                  :string           not null
#  long_decode_hops               :integer
#  max_completion_tokens          :integer
#  messages                       :jsonb            not null
#  model_api_name                 :string           not null
#  output_token_cost              :decimal(10, 6)
#  prompt_token_cost              :decimal(10, 6)
#  prompt_tokens                  :integer
#  raw_response                   :text
#  request_settings               :jsonb
#  response_array                 :jsonb
#  response_finish_reason         :string
#  response_format                :integer          default("text"), not null
#  response_format_parameter      :string
#  response_tool_calls            :jsonb
#  retry_count                    :integer          default(0), not null
#  source_type                    :string
#  started_at                     :datetime
#  stream_response                :boolean          default(FALSE), not null
#  system_prompt                  :text
#  temperature                    :decimal(5, 3)
#  tool_choice                    :string
#  total_cost                     :decimal(10, 6)
#  total_tokens                   :integer
#  created_at                     :datetime         not null
#  updated_at                     :datetime         not null
#  batch_custom_id                :string
#  raif_model_completion_batch_id :bigint
#  response_id                    :string
#  source_id                      :bigint
#
# Indexes
#
#  index_raif_model_completions_on_batch_custom_id                 (batch_custom_id)
#  index_raif_model_completions_on_batch_id_and_custom_id          (raif_model_completion_batch_id,batch_custom_id) UNIQUE WHERE (raif_model_completion_batch_id IS NOT NULL)
#  index_raif_model_completions_on_completed_at                    (completed_at)
#  index_raif_model_completions_on_created_at                      (created_at)
#  index_raif_model_completions_on_failed_at                       (failed_at)
#  index_raif_model_completions_on_raif_model_completion_batch_id  (raif_model_completion_batch_id)
#  index_raif_model_completions_on_source                          (source_type,source_id)
#  index_raif_model_completions_on_started_at                      (started_at)
#
# Foreign Keys
#
#  fk_rails_...  (raif_model_completion_batch_id => raif_model_completion_batches.id)
#
class Raif::ModelCompletion < Raif::ApplicationRecord
  include Raif::Concerns::LlmResponseParsing
  include Raif::Concerns::HasAvailableModelTools
  include Raif::Concerns::HasRuntimeDuration
  include Raif::Concerns::ProviderManagedToolCalls
  include Raif::Concerns::BooleanTimestamp
  include Raif::Concerns::RedactionFence
  include Raif::Concerns::ValidatesLlmModelKey

  attr_accessor :anthropic_prompt_caching_enabled, :bedrock_prompt_caching_enabled

  # raw_response is normalized in Raif::Concerns::LlmResponseParsing.
  normalizes :response_array, :response_tool_calls, :citations, with: ->(value) { Raif::Utils::NullBytes.strip(value) }

  # Not persisted. Set by Raif::Llms::Google from the response it is reading, so the check after
  # the request sees this completion's prompt block and not another request's.
  attr_accessor :prompt_block_reason

  # Every key request_settings may carry, with the provider parameter each one
  # controls. Validated, so the bag stays a declared set rather than a place
  # anything can be stashed. The first three each have a Raif.config default
  # of the same name, and an absent key defers to it. An absent stop_sequences
  # or reasoning_effort sends none; reasoning_effort never defers to
  # Raif.config, because Raif::Llm already applied the host default when it
  # built this row. Both are persisted because a batch request is built from
  # this row at submit time, not from the task that created it.
  #
  #   open_ai_store_responses      Raif::Llms::OpenAiResponses `store` (Raif::Llms::Mistral always sends false)
  #   open_router_data_collection  Raif::Llms::OpenRouter `provider.data_collection`
  #   open_router_zdr              Raif::Llms::OpenRouter `provider.zdr`
  #   reasoning_effort             Raif::Llms::Google `generationConfig.thinkingConfig.thinkingLevel`,
  #                                Raif::Llms::Mistral `completion_args.reasoning_effort`,
  #                                Raif::Llms::OpenAiCompletions `reasoning_effort`,
  #                                Raif::Llms::OpenAiResponses `reasoning.effort`
  #   stop_sequences               Raif::Llms::Anthropic `stop_sequences`, Raif::Llms::Google `stopSequences`
  #   long_decode                  Raif::Llms::Google: continue the response across hops (opt-in)
  #
  # The prompt caching and parallel tool call flags below stay request-scoped.
  # Persisting Anthropic's would start sending `cache_control` on batched
  # requests that omit it today, moving the bill in a direction that depends on
  # prefix reuse against a 5-minute cache TTL - a cost change that belongs on
  # its own. The other two have no batched request to change: Bedrock has no
  # batch API, and every parallel-tool-call read sits behind a tool_choice that
  # Raif::Task#prepare_for_batch! never sets.
  REQUEST_SETTING_KEYS = %w[
    open_ai_store_responses
    open_router_data_collection
    open_router_zdr
    reasoning_effort
    stop_sequences
    long_decode
  ].freeze

  # Request-scoped (not persisted): when true, the provider request permits the
  # model to return multiple tool calls. Adapters that can disable parallel tool
  # use map this onto their provider parameter. Any value other than true
  # (including nil, the default for an instance built outside Raif::Llm#chat)
  # is treated as false (single call).
  attr_accessor :allow_parallel_tool_calls

  # Request-scoped (not persisted): the hop loop's state for a long decode
  # completion (Raif::Concerns::Llms::Google::LongDecodeState). It lives across
  # retries inside one Raif::Llm#chat call so a retry resumes from the last kept hop.
  attr_accessor :long_decode_state

  boolean_timestamp :started_at
  boolean_timestamp :completed_at
  boolean_timestamp :failed_at

  belongs_to :source, polymorphic: true, optional: true
  belongs_to :raif_model_completion_batch,
    class_name: "Raif::ModelCompletionBatch",
    inverse_of: :raif_model_completions,
    optional: true

  # Durable cost/token record that outlives this row. dependent: :nullify
  # covers the AR destroy path; raw delete_all culls rely on the DB-level
  # ON DELETE SET NULL on the foreign key.
  has_one :raif_inference_cost_event,
    class_name: "Raif::InferenceCostEvent",
    foreign_key: :raif_model_completion_id,
    dependent: :nullify,
    inverse_of: :raif_model_completion

  validates :model_api_name, presence: true
  validates :long_decode_hops, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :request_settings_keys_are_declared
  validate :request_settings_values_are_valid

  scope :pending, -> { where(started_at: nil, completed_at: nil, failed_at: nil) }

  def pending?
    started_at.nil? && completed_at.nil? && failed_at.nil?
  end

  # Provider data retention settings, resolved against Raif.config. An absent
  # key means "use the config value", so read request_settings directly to tell
  # an unset setting from an explicit false.
  def open_ai_store_responses
    value = request_settings["open_ai_store_responses"]
    value.nil? ? Raif.config.open_ai_store_responses : value
  end

  def open_ai_store_responses=(value)
    write_request_setting("open_ai_store_responses", value)
  end

  def open_router_data_collection
    (request_settings["open_router_data_collection"].presence || Raif.config.open_router_data_collection).to_s
  end

  def open_router_data_collection=(value)
    write_request_setting("open_router_data_collection", value&.to_s.presence)
  end

  def open_router_zdr
    value = request_settings["open_router_zdr"]
    value.nil? ? Raif.config.open_router_zdr : value
  end

  def open_router_zdr=(value)
    write_request_setting("open_router_zdr", value)
  end

  # Google rejects a request with more than 5 stop sequences.
  MAX_STOP_SEQUENCES = 5

  def self.valid_stop_sequences?(stop_sequences)
    stop_sequences.is_a?(Array) &&
      stop_sequences.size.between?(1, MAX_STOP_SEQUENCES) &&
      stop_sequences.all? { |sequence| sequence.is_a?(String) && sequence.present? }
  end

  def reasoning_effort
    request_settings["reasoning_effort"]&.to_sym
  end

  def reasoning_effort=(value)
    write_request_setting("reasoning_effort", Raif::ReasoningEffort.normalize(value)&.to_s)
  end

  def stop_sequences
    request_settings["stop_sequences"]
  end

  def stop_sequences=(value)
    write_request_setting("stop_sequences", value.presence)
  end

  def long_decode?
    request_settings["long_decode"] == true
  end

  # Raw provider-reported finish/stop reasons that indicate the response was cut off
  # before completing - either at the maximum output token limit, or (on Anthropic
  # models) because the request exhausted the model's context window
  # (model_context_window_exceeded), or (on Gemini 4 models) because a non-streaming
  # request reached Google's per-request output cap (CONTINUATION). The response
  # (including any tool calls in it) is incomplete and should not be trusted.
  #
  # Deliberately excluded: content-filter stops (e.g. OpenAI's "content_filter" /
  # incomplete_details.reason "content_filter"). Those responses are also cut short,
  # but the truncation-recovery guidance ("be more concise and retry") would be wrong
  # for them; their partial tool calls are still rejected by argument validation.
  TRUNCATED_FINISH_REASONS = %w[
    max_output_tokens length max_tokens MAX_TOKENS CONTINUATION incomplete model_context_window_exceeded
  ].freeze

  def truncated?
    TRUNCATED_FINISH_REASONS.include?(response_finish_reason)
  end

  # Admin-friendly summary of the tool calls this completion requested,
  # e.g. "5: google_search_tool (4), web_search". Combines developer-managed calls
  # (response_tool_calls) with provider-managed calls (provider_managed_tool_calls,
  # e.g. OpenAI/Anthropic web search). nil when no tool calls were requested.
  def tool_call_summary
    names = Array(response_tool_calls).map { |call| call["name"] }
    names += provider_managed_tool_calls.map { |call| call["tool_name"] }
    names = names.compact
    return if names.empty?

    tally = names.tally.map { |name, count| count > 1 ? "#{name} (#{count})" : name }
    "#{names.length}: #{tally.join(", ")}"
  end

  # Scope to find completions that have response tool calls
  scope :with_response_tool_calls, -> { where_json_not_blank(:response_tool_calls) }

  delegate :json_response_schema, to: :source, allow_nil: true

  before_save :set_total_tokens
  before_save :calculate_costs
  # The event write must happen OUTSIDE this record's transaction: a DB-level
  # failure (statement error, unique violation) aborts the enclosing
  # PostgreSQL transaction even when rescued in Ruby, which would silently
  # roll back the terminal save this event exists to record. So after_save
  # only marks the sync as pending (the per-save predicate correctly catches
  # a terminal transition even when later saves happen in the same
  # transaction) and after_commit performs it.
  after_save -> { @inference_cost_event_sync_pending = true }, if: :inference_cost_event_sync_needed?
  # No on: restriction: when a completion is terminalized and destroyed in
  # the same outer transaction, Rails consolidates the commit into a destroy
  # action; the pending flag still fires the sync there, which creates a
  # detached event (nil FK, as if the completion had been culled) so reaching
  # a terminal state always yields a durable event.
  after_commit :sync_inference_cost_event, if: -> { @inference_cost_event_sync_pending }
  after_rollback -> { @inference_cost_event_sync_pending = nil }
  # A destroyed completion can never be repaired (the repair job scans
  # existing completion rows), so a terminal completion must not be deleted
  # until its event is durable. Syncs inline when the event is missing; any
  # failure aborts the destroy, leaving the completion in place and
  # repairable instead of silently losing the spend record.
  before_destroy :ensure_durable_inference_cost_event!

  # On create rather than a later save so a subscriber gets the record itself, which Raif::Llm
  # then mutates in place as the request progresses - no re-query needed to see the result.
  after_create -> { ActiveSupport::Notifications.instrument("create.raif_model_completion", model_completion: self) }

  after_initialize -> { self.messages ||= [] }
  after_initialize -> { self.available_model_tools ||= [] }
  after_initialize -> { self.response_array ||= [] }
  after_initialize -> { self.citations ||= [] }
  after_initialize -> { self.request_settings ||= {} }

  def json_response_schema
    source.json_response_schema if source&.respond_to?(:json_response_schema)
  end

  def set_total_tokens
    self.total_tokens ||= completion_tokens.present? && prompt_tokens.present? ? completion_tokens + prompt_tokens : nil
  end

  def calculate_costs
    # A key in neither registry (removed from the manifest, or a host model since
    # unregistered) has no pricing, so the stored costs are left as they are.
    return if llm_config.nil?

    # Each retry resends the same prompt, so the provider charges input tokens
    # for every attempt. Factor in retry_count to reflect actual billing. A long
    # decode completion's token columns already sum every billed attempt.
    total_attempts = long_decode? ? 1 : (retry_count || 0) + 1
    rates = token_rates

    if prompt_tokens.present? && rates[:input].present?
      self.prompt_token_cost = calculate_prompt_token_cost(total_attempts, rates)
    end

    if completion_tokens.present? && rates[:output].present?
      self.output_token_cost = rates[:output] * completion_tokens
    end

    if prompt_token_cost.present? || output_token_cost.present?
      self.total_cost = (prompt_token_cost || 0) + (output_token_cost || 0)
    end

    apply_batch_inference_discount if raif_model_completion_batch_id.present?
  end

  # Maximum number of characters of an upstream HTTP body we persist on
  # failure. The body usually carries the provider's actual error reason
  # (e.g. OpenAI/Anthropic structured error JSON), which `failure_reason`
  # cannot fit in 255 chars. 4 KB is enough to capture realistic error
  # payloads without bloating storage.
  FAILURE_RESPONSE_BODY_MAX_CHARS = 4_000

  # One response can put the same unsaveable text in several of these.
  RESPONSE_PAYLOAD_COLUMNS = %w[raw_response response_id response_array response_tool_calls citations].freeze

  # When the database rejects the unsaved response, the response is dropped, so
  # the failure, the usage and the cost are still saved.
  def record_failure!(exception)
    # A completed! whose save failed leaves its timestamp assigned.
    self.completed_at = nil
    self.failed_at = Time.current
    self.failure_error = exception.class.name
    self.failure_reason = exception.message.truncate(255)
    # Always clear before re-populating so a second call with a different
    # exception kind doesn't leave stale response metadata attached.
    self.failure_response_status = nil
    self.failure_response_body = nil

    # Faraday errors carry the provider's HTTP status and response body —
    # the latter is where the actual provider-side error reason lives. Both
    # are nil when the failure happened before a response was received
    # (DNS/connection refused/timeout).
    if exception.is_a?(Faraday::Error)
      self.failure_response_status = exception.response_status
      body = exception.response_body
      self.failure_response_body = body.to_s.first(FAILURE_RESPONSE_BODY_MAX_CHARS) if body.present?
    end

    begin
      # A savepoint, so an open transaction can still take the second save.
      self.class.transaction(requires_new: true) { save! }
    rescue StandardError => e
      unsaved_columns = RESPONSE_PAYLOAD_COLUMNS & changed_attribute_names_to_save
      raise if unsaved_columns.empty? || !self.class.unsaveable_value_error?(e)

      # The error's message is left out because it can quote the response.
      Raif.logger.error("Raif::ModelCompletion ##{id}: dropped a response that could not be saved (#{e.class})")
      restore_attributes(unsaved_columns)
      save!
    end
  end

  # Columns copied onto the inference cost event. A post-terminal change to
  # any of them (e.g. batch results applying token counts after completed_at
  # was already set) re-syncs the event so it stays a faithful mirror.
  INFERENCE_COST_EVENT_SYNCED_COLUMNS = %w[
    source_type
    source_id
    llm_model_key
    model_api_name
    prompt_tokens
    completion_tokens
    total_tokens
    cache_read_input_tokens
    cache_creation_input_tokens
    prompt_token_cost
    output_token_cost
    total_cost
    retry_count
    raif_model_completion_batch_id
  ].freeze

private

  # nil clears the key rather than storing a null, so "unset" has exactly one
  # representation and an absent key is the only thing that means "defer to
  # Raif.config".
  def write_request_setting(key, value)
    self.request_settings = if value.nil?
      request_settings.except(key)
    else
      request_settings.merge(key => value)
    end

    value
  end

  def request_settings_keys_are_declared
    return if request_settings.blank?

    undeclared = request_settings.keys.map(&:to_s) - REQUEST_SETTING_KEYS
    return if undeclared.empty?

    errors.add(
      :request_settings,
      "contains undeclared #{"key".pluralize(undeclared.size)}: #{undeclared.sort.join(", ")}. " \
        "Add it to Raif::ModelCompletion::REQUEST_SETTING_KEYS if it is a real provider request setting."
    )
  end

  def request_settings_values_are_valid
    %w[open_ai_store_responses open_router_zdr long_decode].each do |key|
      value = request_settings[key]
      next if value.nil? || [true, false].include?(value)

      errors.add(:request_settings, "#{key} must be true or false (got #{value.inspect})")
    end

    collection = request_settings["open_router_data_collection"]
    unless collection.nil? || Raif::Configuration::OPEN_ROUTER_DATA_COLLECTION_VALUES.include?(collection.to_s)
      errors.add(
        :request_settings,
        "open_router_data_collection must be one of: " \
          "#{Raif::Configuration::OPEN_ROUTER_DATA_COLLECTION_VALUES.join(", ")} (got #{collection.inspect})"
      )
    end

    reasoning_effort = request_settings["reasoning_effort"]
    unless reasoning_effort.nil? || Raif::ReasoningEffort::LEVELS.map(&:to_s).include?(reasoning_effort)
      errors.add(
        :request_settings,
        "reasoning_effort must be one of: #{Raif::ReasoningEffort::LEVELS.join(", ")} (got #{reasoning_effort.inspect})"
      )
    end

    stop_sequences = request_settings["stop_sequences"]
    return if stop_sequences.nil? || self.class.valid_stop_sequences?(stop_sequences)

    errors.add(
      :request_settings,
      "stop_sequences must be an array of 1 to #{MAX_STOP_SEQUENCES} " \
        "non-blank strings (got #{stop_sequences.inspect})"
    )
  end

  # Streaming saves this row per-chunk mid-flight, so gate on the terminal
  # transition (or a post-terminal change to a copied column) to get exactly
  # one event per completion. Costs are final at the terminal save because
  # calculate_costs runs before_save and includes the batch discount and the
  # final retry_count.
  def inference_cost_event_sync_needed?
    return false unless Raif.config.inference_cost_events_enabled

    became_terminal = saved_change_to_completed_at? || saved_change_to_failed_at?
    terminal = completed_at.present? || failed_at.present?

    became_terminal || (terminal && INFERENCE_COST_EVENT_SYNCED_COLUMNS.any? { |column| saved_change_to_attribute?(column) })
  end

  # Runs after commit, so the completion's terminal save is already durable
  # and nothing here can roll it back or poison its transaction. Failures are
  # reported and (on the live path) the idempotent repair job is enqueued.
  # The archive job's per-record durability guard means an un-evented
  # terminal completion can never be culled, so undercounting is temporary
  # and loud, never silent data loss.
  #
  # enqueue_repair_on_failure: the backfill/repair path passes false, since
  # each of its failing records would otherwise enqueue another full repair
  # run and a persistent failure would multiply jobs without bound. Failures
  # there still report; recovery is the next scheduled repair/backfill run.
  # Returns true when the event was successfully created/updated, false when
  # the sync failed (the repair path uses this to avoid freshness-certifying
  # an event whose re-sync did not actually run).
  def sync_inference_cost_event(enqueue_repair_on_failure: true)
    @inference_cost_event_sync_pending = nil
    create_or_update_inference_cost_event!
    true
  rescue ActiveRecord::RecordNotUnique
    # A concurrent writer inserted the event first (unique index on
    # raif_model_completion_id). We're outside any enclosing transaction, so
    # it's safe to query again: reload and sync onto their row.
    begin
      association(:raif_inference_cost_event).reload
      create_or_update_inference_cost_event!
      true
    rescue StandardError => e
      report_inference_cost_event_sync_failure(e, enqueue_repair: enqueue_repair_on_failure)
      false
    end
  rescue StandardError => e
    report_inference_cost_event_sync_failure(e, enqueue_repair: enqueue_repair_on_failure)
    false
  end

  def create_or_update_inference_cost_event!
    event = find_or_build_inference_cost_event

    event.assign_attributes(
      raif_model_completion_id: destroyed? ? nil : id,
      original_model_completion_id: id,
      source_type: source_type,
      source_id: source_id,
      source_class_name: resolved_source_class_name,
      llm_model_key: llm_model_key,
      model_api_name: model_api_name,
      prompt_tokens: prompt_tokens,
      completion_tokens: completion_tokens,
      total_tokens: total_tokens,
      cache_read_input_tokens: cache_read_input_tokens,
      cache_creation_input_tokens: cache_creation_input_tokens,
      prompt_token_cost: prompt_token_cost,
      output_token_cost: output_token_cost,
      total_cost: total_cost,
      retry_count: retry_count,
      raif_model_completion_batch_id: raif_model_completion_batch_id,
      incurred_at: created_at,
      completion_completed_at: completed_at,
      completion_failed_at: failed_at
    )

    if (resolver = Raif.config.inference_cost_event_metadata)
      event.metadata = event.metadata.to_h.merge(resolver.call(model_completion: self) || {})
    end

    event.save!
  end

  # Checks durability via original_model_completion_id, NOT the has_one
  # association: dependent: :nullify registers its callback at the
  # association declaration, so by the time this runs an existing event's FK
  # may already be nulled and the association lookup would wrongly report the
  # event missing (and create a duplicate).
  def ensure_durable_inference_cost_event!
    return unless Raif.config.inference_cost_events_enabled
    return if completed_at.blank? && failed_at.blank?
    return if Raif::InferenceCostEvent.exists?(original_model_completion_id: id)

    create_or_update_inference_cost_event!
    @inference_cost_event_sync_pending = nil
  end

  # On a destroy commit the completion row is already gone: dependent:
  # :nullify has cleared any existing event's FK, so look the event up by
  # original_model_completion_id and leave it (or a newly built one)
  # detached rather than pointing the FK at a deleted row.
  def find_or_build_inference_cost_event
    if destroyed?
      Raif::InferenceCostEvent.find_by(original_model_completion_id: id) || Raif::InferenceCostEvent.new
    else
      raif_inference_cost_event || build_raif_inference_cost_event
    end
  end

  # The source may have been deleted, reference an STI class the host app has
  # since renamed or removed (SubclassNotFound), or have a source_type whose
  # class was removed entirely (NameError); never fail the sync for these
  # (that would leave the completion permanently un-evented and re-enqueue
  # the repair job forever). For a stale STI row the concrete class name
  # still sits in the row's inheritance column, so prefer that over
  # collapsing the event's grouping to the generic base class; fall back to
  # the stored source_type otherwise.
  def resolved_source_class_name
    klass = source&.class
    return source_type if klass.nil?
    # A row that came back AS its own base class is not authoritative: since
    # Raif::Task.find_sti_class resolves a subclass the host deleted to
    # Raif::Task rather than raising, a stale row is indistinguishable here
    # from a genuine base-class row. Ask the inheritance column, which still
    # names the concrete class either way. Every other row answers from the
    # class it instantiated as, with no extra query.
    return stored_source_sti_type || klass.name if instantiated_as_sti_base?(klass)

    klass.name
  rescue ActiveRecord::SubclassNotFound, NameError
    stored_source_sti_type || source_type
  end

  def instantiated_as_sti_base?(klass)
    klass.name == source_type && klass.column_names.include?(klass.inheritance_column.to_s)
  end

  # Reads the concrete class name straight off the source row's inheritance
  # column. pick never instantiates the record, so STI resolution cannot
  # raise. Safe for the NameError case too: safe_constantize returns nil and
  # we fall through to source_type.
  def stored_source_sti_type
    base_class = source_type&.safe_constantize
    return unless base_class.is_a?(Class) && base_class < ActiveRecord::Base && source_id.present?

    base_class.unscoped.where(id: source_id).pick(base_class.inheritance_column).presence
  rescue StandardError
    nil
  end

  def report_inference_cost_event_sync_failure(error, enqueue_repair:)
    Rails.error.report(error, handled: true, severity: :error)
    Raif::RepairInferenceCostEventsJob.perform_later if enqueue_repair
  rescue StandardError => e
    # Last resort (e.g. the queue backend is down): never let failure
    # handling itself raise out of the after_commit hook.
    Raif.logger.error("Raif::ModelCompletion##{id}: inference cost event sync failure handling failed: #{e.class}: #{e.message}")
  end

  # Per-token rates for this completion. A manifest entry can declare in
  # pricing[:followed_by] the rate that replaces a temporary one after its
  # valid_until date. Keying the choice on created_at (UTC) rather than the
  # save time keeps a completion's cost stable when it is saved again later,
  # such as a batch completion whose results arrive after the date. That holds
  # only while the entry declares the schedule: promoting followed_by to the
  # listed rate is a price edit, and like any price edit it re-costs a
  # completion that is saved again.
  def token_rates
    pricing = llm_config[:pricing] || {}
    valid_until = pricing[:valid_until]
    rates = pricing[:followed_by] if valid_until && (created_at || Time.current).utc.to_date > valid_until

    if rates
      {
        input: rates.fetch(:input_per_million) / 1_000_000.0,
        output: rates.fetch(:output_per_million) / 1_000_000.0,
        cache_read_per_million: rates[:cache_read_per_million]
      }
    else
      {
        input: llm_config[:input_token_cost],
        output: llm_config[:output_token_cost],
        cache_read_per_million: pricing[:cache_read_per_million]
      }
    end
  end

  def calculate_prompt_token_cost(total_attempts, rates)
    input_cost = rates[:input]
    llm_class = llm_config[:llm_class]
    cache_read_multiplier = llm_class&.cache_read_input_token_cost_multiplier
    cache_read_rate = rates[:cache_read_per_million]
    cache_creation_multiplier = llm_class&.cache_creation_input_token_cost_multiplier
    cached_reads = cache_read_input_tokens.to_i
    cached_writes = cache_creation_input_tokens.to_i

    if cached_reads > 0 && (cache_read_rate.present? || cache_read_multiplier.present?)
      cache_read_cost = cache_read_rate ? cache_read_rate / 1_000_000.0 : input_cost * cache_read_multiplier

      if llm_class.prompt_tokens_include_cached_tokens?
        # OpenAI / Google / OpenRouter: cached tokens are a subset of prompt_tokens
        non_cached = prompt_tokens - cached_reads
        cost = (non_cached * input_cost) + (cached_reads * cache_read_cost)
      else
        # Anthropic / Bedrock: cached tokens are separate from prompt_tokens
        cost = (prompt_tokens * input_cost) + (cached_reads * cache_read_cost)
      end
    else
      cost = prompt_tokens * input_cost
    end

    # Cache creation surcharge (Anthropic / Bedrock)
    if cached_writes > 0 && cache_creation_multiplier.present?
      cost += cached_writes * input_cost * cache_creation_multiplier
    end

    cost * total_attempts
  end

  # Falls back to the retired registry so completions made before a model's
  # retirement can still be costed.
  def llm_config
    unless defined?(@llm_config_key) && @llm_config_key == llm_model_key
      @llm_config_key = llm_model_key
      @llm_config = Raif.llm_config(llm_model_key, allow_retired: true)
    end

    @llm_config
  end

  # When this completion was resolved through a provider Batch API, apply the
  # provider's batch-tier multiplier (typically 0.5 for both Anthropic and
  # OpenAI today) to the per-token costs. Total recomputed from parts so it
  # tracks any rounding consistently.
  def apply_batch_inference_discount
    multiplier = llm_config[:llm_class]&.batch_inference_cost_multiplier
    return unless multiplier && multiplier != 1.0

    self.prompt_token_cost = ((prompt_token_cost || 0) * multiplier) if prompt_token_cost.present?
    self.output_token_cost = ((output_token_cost || 0) * multiplier) if output_token_cost.present?

    # Mirror calculate_costs's guard so a fresh batch completion (no tokens
    # recorded yet) doesn't get total_cost coerced from NULL to 0 -- otherwise
    # batch completions diverge from non-batch completions in the time
    # between persist and result-application.
    if prompt_token_cost.present? || output_token_cost.present?
      self.total_cost = (prompt_token_cost || 0) + (output_token_cost || 0)
    end
  end
end
