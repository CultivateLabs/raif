# frozen_string_literal: true

module Raif
  class Llm
    include ActiveModel::Model
    include Raif::Concerns::Llms::MessageFormatting

    attr_accessor :key,
      :api_name,
      :display_name,
      :default_temperature,
      :default_max_completion_tokens,
      :batch_max_completion_tokens,
      :non_streaming_max_completion_tokens,
      :supports_native_tool_use,
      :provider_settings,
      :input_token_cost,
      :output_token_cost,
      :supported_provider_managed_tools,
      :deprecated,
      :retirement_date,
      :replacement_key,
      :migration_note

    # capabilities is the manifest's claim for this endpoint, not the behavioral switch:
    # supports_structured_outputs? and streaming_supported? consult provider settings and
    # Raif.config.streaming_unsupported_model_keys, so read those to decide behavior.
    attr_reader :lifecycle, :pricing, :capabilities

    validates :key, presence: true
    validates :api_name, presence: true
    validate :reasoning_effort_levels_are_sendable

    VALID_RESPONSE_FORMATS = [:text, :json, :html].freeze

    # [model key, temperature] pairs already warned about by #warn_unsent_temperature.
    UNSENT_TEMPERATURE_WARNINGS = Concurrent::Set.new

    # Model keys already warned about by #warn_unsupported_long_decode.
    UNSUPPORTED_LONG_DECODE_WARNINGS = Concurrent::Set.new

    alias_method :supports_native_tool_use?, :supports_native_tool_use

    def initialize(
      key:,
      api_name:,
      display_name: nil,
      model_provider_settings: {},
      supported_provider_managed_tools: [],
      supports_native_tool_use: true,
      temperature: nil,
      max_completion_tokens: nil,
      batch_max_completion_tokens: nil,
      non_streaming_max_completion_tokens: nil,
      input_token_cost: nil,
      output_token_cost: nil,
      deprecated: false,
      retirement_date: nil,
      replacement_key: nil,
      migration_note: nil,
      lifecycle: {},
      pricing: {},
      capabilities: {}
    )
      @key = key
      @api_name = api_name
      @display_name = display_name
      @provider_settings = model_provider_settings
      @supports_native_tool_use = supports_native_tool_use
      @default_temperature = temperature || 0.7
      @default_max_completion_tokens = max_completion_tokens
      @batch_max_completion_tokens = batch_max_completion_tokens
      @non_streaming_max_completion_tokens = non_streaming_max_completion_tokens
      @input_token_cost = input_token_cost
      @output_token_cost = output_token_cost
      @supported_provider_managed_tools = supported_provider_managed_tools.map(&:to_s)
      @deprecated = deprecated
      @retirement_date = retirement_date
      @replacement_key = replacement_key
      @migration_note = migration_note
      @lifecycle = lifecycle
      @pricing = pricing
      @capabilities = capabilities
    end

    # True on adapters that map a Raif::ReasoningEffort level onto their request. A model
    # may declare reasoning_effort_levels only on such an adapter; otherwise a completion
    # would record a level the request never carried.
    def self.supports_reasoning_effort?
      false
    end

    # True on adapters whose API refuses tool_choice "required" when a provider-managed
    # tool is in the request. Such a request sends no tool_choice instead, and only an
    # agent checks that the reply calls a tool.
    def self.rejects_required_tool_choice_with_provider_managed_tools?
      false
    end

    def reasoning_effort_levels
      @reasoning_effort_levels ||= Array(capabilities&.dig(:reasoning_effort_levels)).map { |level| level.to_s.downcase.to_sym }
    end

    def accepts_reasoning_effort?(level)
      level.present? && reasoning_effort_levels.include?(level.to_s.downcase.to_sym)
    end

    def deprecated?
      !!deprecated
    end

    # Manifest lifecycle conveniences. status is :active or :deprecated for
    # the models Raif registers as usable, :retired for an instance built from
    # Raif.retired_llm_registry (Raif.llm with allow_retired: true), and nil for
    # a model a host app registered itself. The flat deprecated/retirement_date/
    # replacement_key/migration_note keyword arguments are what deprecated?
    # and the warnings read; lifecycle is the manifest record and can be
    # empty for a host-registered model.
    def lifecycle_status
      lifecycle[:status]
    end

    def added_on
      lifecycle[:added_on]
    end

    def deprecated_on
      lifecycle[:deprecated_on]
    end

    def deprecation_message
      "Raif model :#{key} is deprecated" +
        self.class.deprecation_details(retirement_date: retirement_date, replacement_key: replacement_key, migration_note: migration_note)
    end

    # Completes a "... is deprecated" sentence. Shared with the default_llm_model_key
    # warning in Raif::Configuration#validate!, which has only the registry config, so
    # both warnings carry the same retirement, replacement, and migration details.
    def self.deprecation_details(retirement_date:, replacement_key:, migration_note:)
      details = +""
      details << " and will be removed after #{retirement_date}" if retirement_date
      details << "."
      details << " Use :#{replacement_key} instead." if replacement_key
      details << " #{migration_note}" if migration_note.present?
      details
    end

    # The clause for a model that is already retired: " was retired on <date>. Use :<replacement> instead."
    def self.retirement_details(retirement_date:, replacement_key:, migration_note: nil)
      details = retirement_date ? +" was retired on #{retirement_date}." : +" has been retired."
      details << " Use :#{replacement_key} instead." if replacement_key
      details << " #{migration_note}" if migration_note.present?
      details
    end

    def name
      I18n.t("raif.model_names.#{key}", default: display_name || key.to_s.humanize)
    end

    # Whether streaming is supported for the given Raif model key. A model key
    # is considered unsupported if it matches any entry in
    # Raif.config.streaming_unsupported_model_keys (each entry may be a
    # String, Symbol, or Regexp). Used by #chat to transparently fall back to
    # the non-streaming path for models with known-broken streaming endpoints.
    def self.streaming_supported_for_key?(model_key)
      entries = Array(Raif.config.streaming_unsupported_model_keys)
      key_str = model_key.to_s
      entries.none? do |entry|
        case entry
        when Regexp then entry.match?(key_str)
        else entry.to_s == key_str
        end
      end
    end

    def streaming_supported?
      self.class.streaming_supported_for_key?(key)
    end

    def chat(message: nil, messages: nil, response_format: :text, available_model_tools: [], source: nil, system_prompt: nil, temperature: nil,
      max_completion_tokens: nil, stop_sequences: nil, tool_choice: nil, allow_parallel_tool_calls: false,
      anthropic_prompt_caching_enabled: false, bedrock_prompt_caching_enabled: false, open_ai_store_responses: nil,
      open_router_data_collection: nil, open_router_zdr: nil, reasoning_effort: nil, long_decode: false, &block)
      unless response_format.is_a?(Symbol)
        raise ArgumentError,
          "Raif::Llm#chat - Invalid response format: #{response_format}. Must be a symbol (you passed #{response_format.class}) and be one of: #{VALID_RESPONSE_FORMATS.join(", ")}" # rubocop:disable Layout/LineLength
      end

      unless VALID_RESPONSE_FORMATS.include?(response_format)
        raise ArgumentError, "Raif::Llm#chat - Invalid response format: #{response_format}. Must be one of: #{VALID_RESPONSE_FORMATS.join(", ")}"
      end

      unless message.present? || messages.present?
        raise ArgumentError, "Raif::Llm#chat - You must provide either a message: or messages: argument"
      end

      if message.present? && messages.present?
        raise ArgumentError, "Raif::Llm#chat - You must provide either a message: or messages: argument, not both"
      end

      # Normalize :required / "required" to the symbol form for validation
      tool_choice = :required if tool_choice.to_s == "required"

      # The adapters' build_*_tool_choice methods validate support again for callers that
      # bypass chat; checking here keeps the failure ahead of the ModelCompletion record
      # and the authorizer call.
      if tool_choice == :required
        if available_model_tools.blank?
          raise ArgumentError,
            "Raif::Llm#chat - tool_choice: :required requires at least one available model tool"
        end

        validate_tool_choice_support!(:required)
      elsif tool_choice.present?
        unless available_model_tools.map(&:to_s).include?(tool_choice.to_s)
          raise ArgumentError,
            "Raif::Llm#chat - Invalid tool choice: #{tool_choice} is not included in the available model tools: #{available_model_tools.join(", ")}"
        end

        validate_tool_choice_support!(:forced)
      end

      # Before the llm_api_requests_enabled guard, like the tool-choice checks, so an
      # unsupported level fails the same way whether or not requests are enabled.
      reasoning_effort = resolve_reasoning_effort!(reasoning_effort)

      # Runs before the ModelCompletion is created or any provider call is made,
      # and before the llm_api_requests_enabled guard so authorization applies
      # even when API requests are disabled. Vetoes by raising. Any raised
      # exception is tagged with Raif::Errors::ModelCompletionAuthorizationError
      # so wrapped flows (Raif::Task.run, Raif::Conversation) re-raise it to the
      # caller instead of swallowing it as an ordinary model failure.
      if Raif.config.model_completion_authorizer
        begin
          Raif.config.model_completion_authorizer.call(llm: self, source: source)
        rescue StandardError => e
          e.extend(Raif::Errors::ModelCompletionAuthorizationError) unless e.is_a?(Raif::Errors::ModelCompletionAuthorizationError)
          raise
        end
      end

      unless Raif.config.llm_api_requests_enabled
        Raif.logger.warn("LLM API requests are disabled. Skipping request to #{api_name}.")
        return
      end

      messages = [{ "role" => "user", "content" => message }] if message.present?

      max_completion_tokens ||= default_max_completion_tokens

      stream_response = block_given? && streaming_supported?
      if block_given? && !stream_response
        Raif.logger.info(
          "Raif::Llm#chat: streaming requested but disabled for model key #{key.inspect} " \
            "via Raif.config.streaming_unsupported_model_keys; falling back to non-streaming."
        )
      end

      warn_unsupported_long_decode if long_decode && !supports_long_decode?
      long_decode = long_decode && supports_long_decode?

      # Some models stop a non-streaming response short of the limit they allow when streamed
      # (Gemini 4 Carbon: 32,768 vs 65,536), so the completion records the limit
      # that actually applies, unless long decode continues the response across hops.
      if !stream_response && non_streaming_max_completion_tokens && !long_decode
        max_completion_tokens = [max_completion_tokens, non_streaming_max_completion_tokens].compact.min
      end

      model_completion = build_pending_model_completion(
        messages: messages,
        response_format: response_format,
        available_model_tools: available_model_tools,
        source: source,
        system_prompt: system_prompt,
        temperature: temperature,
        max_completion_tokens: max_completion_tokens,
        stop_sequences: stop_sequences,
        tool_choice: tool_choice,
        stream_response: stream_response,
        allow_parallel_tool_calls: allow_parallel_tool_calls,
        anthropic_prompt_caching_enabled: anthropic_prompt_caching_enabled,
        bedrock_prompt_caching_enabled: bedrock_prompt_caching_enabled,
        open_ai_store_responses: open_ai_store_responses,
        open_router_data_collection: open_router_data_collection,
        open_router_zdr: open_router_zdr,
        reasoning_effort: reasoning_effort,
        long_decode: long_decode
      )

      # The source was redacted after this call began: the row holds a blank payload, and the
      # request must not send the erased input.
      if model_completion.payload_redacted?
        raise Raif::Errors::RedactedSourceError, "Model completion #{model_completion.id} has a redacted source"
      end

      model_completion.started!

      retry_with_backoff(model_completion) do
        perform_model_completion!(model_completion, &block)
        ensure_model_completion_present!(model_completion)
      end

      model_completion.completed!
      model_completion
    rescue Raif::Errors::StreamingError => e
      Rails.logger.error("Raif streaming error -- code: #{e.code} -- type: #{e.type} -- message: #{e.message} -- event: #{e.event}")
      model_completion&.record_failure!(e) unless model_completion&.failed?
      raise e
    rescue Faraday::Error => e
      Raif.logger.error("LLM API request failed (status: #{e.response_status}): #{e.message}")
      Raif.logger.error(e.response_body)
      model_completion&.record_failure!(e) unless model_completion&.failed?
      raise e
    rescue StandardError => e
      model_completion&.record_failure!(e) unless model_completion&.failed?
      raise e
    end

    def perform_model_completion!(model_completion, &block)
      raise NotImplementedError, "#{self.class.name} must implement #perform_model_completion!"
    end

    # Builds and persists a Raif::ModelCompletion without performing the request.
    # Used by #chat (which then calls perform_model_completion!) and by callers
    # that want to defer execution -- e.g. submitting through a provider Batch API
    # via Raif::Task.build_for_batch / Raif::Task#prepare_for_batch!.
    #
    # @return [Raif::ModelCompletion] persisted, with started_at: nil
    def build_pending_model_completion(allow_parallel_tool_calls: false, anthropic_prompt_caching_enabled: false,
      bedrock_prompt_caching_enabled: false, **attributes)
      tools = attributes[:available_model_tools]
      if tools.present? && !supports_native_tool_use?
        Raif.logger.warn("Raif::Llm - #{key} does not support native tool use, so these tools are not sent: #{tools.join(", ")}")
      end

      warn_unsent_temperature(attributes[:temperature])

      model_completion = Raif::ModelCompletion.create!(pending_model_completion_attributes(**attributes))
      model_completion.allow_parallel_tool_calls = allow_parallel_tool_calls
      model_completion.anthropic_prompt_caching_enabled = anthropic_prompt_caching_enabled
      model_completion.bedrock_prompt_caching_enabled = bedrock_prompt_caching_enabled
      model_completion
    end

    # The persisted Raif::ModelCompletion columns #build_pending_model_completion
    # derives from its arguments, with messages formatted for this provider.
    # Raif::Task#refresh_pending_model_completion! rewrites a pending completion
    # from the same hash, so the two cannot drift apart.
    #
    # @return [Hash]
    def pending_model_completion_attributes(messages:, response_format: :text, available_model_tools: [], source: nil,
      system_prompt: nil, temperature: nil, max_completion_tokens: nil, stop_sequences: nil, tool_choice: nil,
      stream_response: false, open_ai_store_responses: nil, open_router_data_collection: nil, open_router_zdr: nil,
      raif_model_completion_batch: nil, batch_custom_id: nil, reasoning_effort: nil, long_decode: false)
      reasoning_effort = resolve_reasoning_effort!(reasoning_effort)
      temperature = supports_temperature? ? (temperature || default_temperature) : nil
      max_completion_tokens ||= default_max_completion_tokens
      # Some Batch APIs accept fewer output tokens than the synchronous endpoint for the
      # same model (Gemini 4 Carbon: 32,768 vs 65,536), so batch entries are clamped here
      # and the persisted completion records the value actually sent. A completion built
      # without a batch and attached later is clamped at submission instead, in
      # SupportsBatchInference#submittable_batch_completions.
      if raif_model_completion_batch && batch_max_completion_tokens
        max_completion_tokens = [max_completion_tokens, batch_max_completion_tokens].compact.min
      end

      {
        messages: format_messages(messages),
        system_prompt: system_prompt,
        response_format: response_format,
        source: source,
        llm_model_key: key.to_s,
        model_api_name: api_name,
        temperature: temperature,
        max_completion_tokens: max_completion_tokens,
        available_model_tools: available_model_tools,
        tool_choice: tool_choice&.to_s,
        stream_response: stream_response,
        request_settings: {
          "open_ai_store_responses" => open_ai_store_responses,
          "open_router_data_collection" => open_router_data_collection&.to_s.presence,
          "open_router_zdr" => open_router_zdr,
          "reasoning_effort" => reasoning_effort&.to_s,
          "stop_sequences" => stop_sequences.presence,
          "long_decode" => (true if long_decode)
        }.compact,
        raif_model_completion_batch: raif_model_completion_batch,
        batch_custom_id: batch_custom_id
      }
    end

    def self.valid_response_formats
      VALID_RESPONSE_FORMATS
    end

    # Override in subclasses to indicate whether prompt_tokens reported by the
    # provider already include cached tokens as a subset (OpenAI, Google,
    # OpenRouter) or whether cached tokens are reported separately and are
    # additive to prompt_tokens (Anthropic, Bedrock).
    def self.prompt_tokens_include_cached_tokens?
      true
    end

    # Multiplier applied to the base input_token_cost to derive the per-token
    # cost for cache reads.  Return nil when the provider has no cache pricing.
    def self.cache_read_input_token_cost_multiplier
      nil
    end

    # Multiplier applied to the base input_token_cost to derive the per-token
    # cost for cache creation writes.  Return nil when there is no write surcharge.
    def self.cache_creation_input_token_cost_multiplier
      nil
    end

    # Whether this provider supports submitting model completions via a Batch API.
    # Override in subclasses by including Raif::Concerns::Llms::SupportsBatchInference,
    # which sets this to true.
    # True for adapters that may only serve Raif::Evals::LlmJudge tasks. See
    # Raif.available_llm_keys(eval_judges: false).
    def self.eval_judge_only?
      false
    end

    def self.supports_batch_inference?
      false
    end

    # Whether *this model* can be submitted through its provider's Batch API.
    # Batch support is not uniformly provider-wide: xAI can serve a model on the
    # synchronous endpoint but reject it at batch-file validation, so the
    # registry entry needs to be able to opt a single model out of a provider
    # that otherwise supports batching. Defaults to the provider's capability.
    def supports_batch_inference?
      return provider_settings[:supports_batch_inference] if provider_settings.key?(:supports_batch_inference)

      self.class.supports_batch_inference?
    end

    # Multiplier applied to per-token costs when a model completion was resolved
    # through this provider's Batch API. Defaults to 0.5 (50% discount), which is
    # what both Anthropic and OpenAI charge for batch requests today.
    def self.batch_inference_cost_multiplier
      0.5
    end

    def supports_provider_managed_tool?(tool_klass)
      supported_provider_managed_tools&.include?(tool_klass.to_s)
    end

    # Build the tool_choice parameter to force a specific tool to be called.
    # Each provider implements this to return the correct format.
    # @param tool_name [String] The name of the tool to force
    # @return [Hash] The tool_choice parameter for the provider's API
    def build_forced_tool_choice(tool_name)
      raise NotImplementedError, "#{self.class.name} must implement #build_forced_tool_choice"
    end

    # Build the tool_choice parameter to require the model to call any tool (but not a specific one).
    # Each provider implements this to return the correct format.
    # @return [Hash, String] The tool_choice parameter for the provider's API
    def build_required_tool_choice
      raise NotImplementedError, "#{self.class.name} must implement #build_required_tool_choice"
    end

    def supports_forced_tool_choice?
      supports_native_tool_use? && provider_settings.fetch(:supports_forced_tool_choice, true)
    end

    def supports_required_tool_choice?
      supports_native_tool_use? && provider_settings.fetch(:supports_required_tool_choice, true)
    end

    # Provider settings come from the manifest (model_provider_settings) or a host's
    # register_llm call. Without a setting a model is assumed to accept a temperature
    # and native structured outputs. Adapters override these when the answer depends
    # on more than settings (Anthropic and Bedrock default structured outputs to false).
    def supports_temperature?
      provider_settings.fetch(:supports_temperature, true)
    end

    def supports_structured_outputs?
      provider_settings.fetch(:supports_structured_outputs, true)
    end

    def supports_encrypted_reasoning?
      provider_settings.fetch(:supports_encrypted_reasoning, false)
    end

    def supports_long_decode?
      provider_settings.fetch(:supports_long_decode, false)
    end

    def supports_strict_structured_outputs?
      provider_settings.fetch(:supports_strict_structured_outputs, false)
    end

    def log_required_tool_choice_fallback(model_completion)
      Raif.logger.warn(
        "#{self.class.name.demodulize} cannot faithfully enforce tool_choice: :required when provider-managed tools are present. " \
          "Sending no tool_choice for #{model_completion.model_api_name} " \
          "(tools: #{model_completion.available_model_tools_map.keys.join(", ")})"
      )
    end

    def validate_tool_choice_support!(choice)
      supported = choice == :required ? supports_required_tool_choice? : supports_forced_tool_choice?
      return if supported

      raise Raif::Errors::UnsupportedFeatureError, "#{name} does not support #{choice} tool choice."
    end

    # Whether the provider can faithfully enforce tool_choice: :required for
    # the given tool set. Override in subclasses when a provider can only
    # enforce required tool use for some tool types.
    def supports_faithful_required_tool_choice?(available_model_tools)
      return false unless supports_required_tool_choice? && available_model_tools.present?
      return true unless self.class.rejects_required_tool_choice_with_provider_managed_tools?

      Array(available_model_tools).none? do |tool|
        tool_class = tool.is_a?(String) ? tool.constantize : tool
        tool_class.provider_managed?
      end
    end

    # Whether this model can handle being asked to make multiple tool calls in a
    # single response. Override (per provider or per model key) to return false for
    # models that reject the parallel-tool-call request parameter or that produce
    # worse results when allowed to batch. Agents consult this before enabling
    # parallel tool calls; when false they fall back to one tool call per step.
    def supports_parallel_tool_calls?
      true
    end

    def validate_provider_managed_tool_support!(tool)
      unless supports_provider_managed_tool?(tool)
        raise Raif::Errors::UnsupportedFeatureError,
          "Invalid provider-managed tool: #{tool.name} for #{key}"
      end
    end

  private

    def resolve_reasoning_effort!(reasoning_effort)
      level = Raif::ReasoningEffort.normalize(reasoning_effort) ||
        Raif::ReasoningEffort.lookup(Raif.config.llm_reasoning_effort_defaults, key)
      return if level.nil?
      return level if accepts_reasoning_effort?(level)

      accepted = reasoning_effort_levels.any? ? reasoning_effort_levels.join(", ") : "none declared"
      raise ArgumentError, "#{key} does not accept reasoning effort #{level.inspect}. Accepted levels: #{accepted}"
    end

    def reasoning_effort_levels_are_sendable
      unknown = reasoning_effort_levels - Raif::ReasoningEffort::LEVELS
      if unknown.any?
        errors.add(:base, "#{key} declares unknown reasoning effort levels: #{unknown.join(", ")}. " \
          "Must be among: #{Raif::ReasoningEffort::LEVELS.join(", ")}")
      end

      if reasoning_effort_levels.any? && !self.class.supports_reasoning_effort?
        errors.add(:base, "#{key} declares reasoning_effort_levels, but #{self.class.name} does not send a reasoning effort")
      end
    end

    def retriable_exceptions
      Raif.config.llm_request_retriable_exceptions
    end

    def retry_with_backoff(model_completion, &block)
      Raif::Utils::TransientRetry.call(
        label: "Raif::Llm##{api_name} perform_model_completion",
        # Without this the provider overrides below are dead: TransientRetry would fall back to
        # the config list, which only names the Faraday errors, and a Bedrock throttle - the
        # provider's 429 - would fail the request on the first try.
        retriable_exceptions: retriable_exceptions,
        on_retry: ->(error, attempt, max_retries, delay) {
          log_blank_response_retry(error, model_completion, attempt, max_retries, delay)
          model_completion.increment!(:retry_count)
        },
        &block
      )
    end

    def log_blank_response_retry(error, model_completion, attempt, max_retries, delay)
      return unless error.is_a?(Raif::Errors::BlankResponseError)

      has_reasoning = model_completion.response_array&.any? do |block|
        block.is_a?(Hash) ? block.key?("reasoning_content") : block.respond_to?(:reasoning_content)
      end
      Raif.logger.warn(
        "Blank response retry #{attempt}/#{max_retries} for #{api_name} " \
          "(ModelCompletion##{model_completion.id}, source: #{model_completion.source_type}##{model_completion.source_id}, " \
          "completion_tokens: #{model_completion.completion_tokens}, reasoning_content_present: #{has_reasoning}). " \
          "Waiting #{delay} seconds..."
      )
    end

    def streaming_response_type
      raise NotImplementedError, "#{self.class.name} must implement #streaming_response_type"
    end

    def ensure_model_completion_present!(model_completion)
      # The source was redacted while the request ran, so the response was stored blank on purpose.
      return if model_completion.payload_redacted?

      # Checked before the blank-response check because a refusal often arrives with no content,
      # and BlankResponseError is retriable. A refusal that arrives after partial output raises
      # too: the partial output is not an answer.
      if refusal_finish_reasons.include?(model_completion.response_finish_reason.to_s)
        raise Raif::Errors::RefusalError,
          "Model completion #{model_completion.id} was refused by the model " \
            "(finish reason: #{model_completion.response_finish_reason})"
      end

      # Before the early return below for the same reason as refusals: partial output is not an answer.
      if non_retriable_finish_reasons.include?(model_completion.response_finish_reason.to_s)
        raise Raif::Errors::AbortedResponseError,
          "Model completion #{model_completion.id} was stopped by the provider " \
            "(finish reason: #{model_completion.response_finish_reason})"
      end

      # response_array/raw provider data may still be present for debugging even when
      # the normalized response has no text or tool calls. A generated image (e.g. an
      # OpenAI image_generation_call) is output on its own, even with no text.
      return if model_completion.raw_response.present? ||
        model_completion.response_tool_calls.present? ||
        model_completion.provider_managed_image_output?

      # Not retriable, unlike BlankResponseError: a model that spends the whole output
      # limit before producing any output (typically on reasoning) does the same on a
      # retry at the same limit, and each retry is billed for the full limit.
      if model_completion.truncated?
        raise Raif::Errors::TruncatedResponseError,
          "Model completion #{model_completion.id} reached its output limit before producing a response " \
            "(finish reason: #{model_completion.response_finish_reason})"
      end

      raise Raif::Errors::BlankResponseError,
        "Model completion #{model_completion.id} returned no text response and no tool calls " \
          "(finish reason: #{model_completion.response_finish_reason.presence || "none"})"
    end

    # Provider finish reasons that mean the model declined the prompt. Override per provider.
    def refusal_finish_reasons
      []
    end

    # Provider finish reasons that raise AbortedResponseError. Override per provider.
    def non_retriable_finish_reasons
      []
    end

    # Raif::Task passes its llm_temperature on every call (0.7 by default, 0.0 for
    # Raif::Evals::LlmJudge), so this skips the default and warns once per process
    # for each model and temperature rather than on every request.
    def warn_unsent_temperature(temperature)
      return if supports_temperature? || temperature.blank? || temperature.to_f == default_temperature.to_f
      return unless UNSENT_TEMPERATURE_WARNINGS.add?([key.to_s, temperature.to_f])

      Raif.logger.warn("Raif::Llm - #{key} does not accept a temperature, so the requested temperature (#{temperature}) is not sent")
    end

    # A task with llm_long_decode passes it on every call, so this warns once per
    # process for each model rather than on every request.
    def warn_unsupported_long_decode
      return unless UNSUPPORTED_LONG_DECODE_WARNINGS.add?(key.to_s)

      Raif.logger.warn("Raif::Llm - #{key} does not support long decode, so the response ends after one hop")
    end

    # One parser per streamed request. Raif::Llms::Google also hands it to the
    # long decode state, which reads its checkpoint usage when a stream drops.
    def build_streaming_response(_model_completion)
      streaming_response_type.new
    end

    def streaming_chunk_handler(model_completion, &block)
      return unless model_completion.stream_response?

      streaming_response = build_streaming_response(model_completion)
      event_parser = EventStreamParser::Parser.new
      accumulated_delta = ""
      save_state = build_streaming_save_state(model_completion)
      llm = self

      handler = proc do |chunk, _size, _env|
        event_parser.feed(chunk) do |event_type, data, _id, _reconnect_time|
          if data.blank? || data == "[DONE]"
            persist_streaming_completion(model_completion, streaming_response.current_response_json, save_state, terminal: true)
            next
          end

          save_state.pending!
          event_data = JSON.parse(data)
          delta, finish_reason = streaming_response.process_streaming_event(event_type, event_data)

          accumulated_delta += delta if delta.present?

          if accumulated_delta.length >= Raif.config.streaming_update_chunk_size_threshold || finish_reason.present?
            persist_streaming_completion(
              model_completion,
              streaming_response.current_response_json,
              save_state,
              terminal: finish_reason.present?
            )

            if accumulated_delta.present?
              block.call(model_completion, accumulated_delta, event_data)
              accumulated_delta = ""
            end
          end
        end
      end

      handler.define_singleton_method(:finish) do
        llm.send(
          :persist_streaming_completion,
          model_completion,
          streaming_response.current_response_json,
          save_state,
          terminal: true
        )
      end
      handler
    end

    # A terminal event applies this attempt's response even when nothing arrived
    # since the last write: a retry reuses the record, and a stream that sends
    # only [DONE] must replace the failed attempt's text. A write that changes
    # nothing sends no UPDATE.
    def persist_streaming_completion(model_completion, response_json, save_state, terminal: false)
      return unless terminal || save_state.pending?

      if terminal
        update_model_completion(model_completion, response_json)
      else
        update_model_completion(model_completion, response_json, persist: false)
        return unless save_state.save_due?(model_completion.raw_response.to_s.length)

        model_completion.save!
      end

      save_state.saved!(model_completion.raw_response.to_s.length)
    end

    def build_streaming_save_state(model_completion)
      StreamingSaveState.new(baseline_length: streaming_save_baseline_length(model_completion))
    end

    # The raw_response length a handler counts growth from. 0, because a retry
    # reuses the record with the failed attempt's text still on it.
    def streaming_save_baseline_length(_model_completion)
      0
    end

    # Writes the handler's last state when the stream ends, fails or is left
    # early. After a request error, including one outside StandardError such as
    # Interrupt or a timeout, a failed final write is logged so the request
    # error still propagates.
    def with_streaming_chunk_handler(model_completion, streaming_block)
      handler = streaming_chunk_handler(model_completion, &streaming_block)
      return yield(handler) unless handler

      failed = false
      begin
        yield handler
      rescue Exception
        failed = true
        raise
      ensure
        failed ? finish_streaming_after_error(model_completion, handler) : handler.finish
      end
    end

    def finish_streaming_after_error(model_completion, handler)
      handler.finish
    rescue StandardError => e
      Raif.logger.warn(
        "Raif::Llm - could not persist final streaming state for model completion #{model_completion.id}: " \
          "#{e.class}: #{e.message}"
      )
    end

    # Each mid-stream write rewrites the whole response so far. Requiring growth
    # by a ratio, not just elapsed time, keeps the total written linear in the
    # response length. The clock starts at creation, so the first write waits too.
    class StreamingSaveState
      def initialize(baseline_length: 0)
        @pending = false
        @last_saved_at = clock
        @saved_length = baseline_length
      end

      def pending!
        @pending = true
      end

      def pending?
        @pending
      end

      def save_due?(current_length)
        return false if clock - @last_saved_at < Raif.config.streaming_update_save_interval

        ratio = Raif.config.streaming_update_save_growth_ratio
        return true if ratio.zero?

        current_length > @saved_length && current_length >= @saved_length * (1 + ratio)
      end

      def saved!(length)
        @pending = false
        @last_saved_at = clock
        @saved_length = length
      end

    private

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end

  end
end
