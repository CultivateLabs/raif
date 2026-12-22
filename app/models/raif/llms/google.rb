# frozen_string_literal: true

class Raif::Llms::Google < Raif::Llm
  API_BASE_URL = "https://generativelanguage.googleapis.com/v1beta"

  include Raif::Concerns::Llms::Google::MessageFormatting
  include Raif::Concerns::Llms::Google::ToolFormatting
  include Raif::Concerns::Llms::Google::ResponseToolCalls
  include Raif::Concerns::Llms::Google::BatchInference

  def self.cache_read_input_token_cost_multiplier
    0.1
  end

  def self.supports_reasoning_effort?
    true
  end

  def perform_model_completion!(model_completion, &block)
    model_completion.prompt_block_reason = nil
    return perform_long_decode!(model_completion, &block) if model_completion.long_decode?

    params = build_request_parameters(model_completion)
    endpoint = build_endpoint(model_completion)

    response = with_streaming_chunk_handler(model_completion, block) do |handler|
      connection.post(endpoint) do |req|
        req.body = params
        req.options.on_data = handler if handler
      end
    end

    unless model_completion.stream_response?
      update_model_completion(model_completion, response.body)
    end

    model_completion
  end

  def self.rejects_required_tool_choice_with_provider_managed_tools?
    true
  end

private

  # Safety and policy stops from https://aistudio.google.com/api-reference/generate-content (FinishReason).
  def refusal_finish_reasons
    %w[SAFETY PROHIBITED_CONTENT BLOCKLIST SPII ESCALATION PUP_LIMITED_DISABLED]
  end

  # TOO_MANY_TOOL_CALLS and MISSING_THOUGHT_SIGNATURE depend on the request, and RECITATION and
  # LANGUAGE on the prompt, so the same request would most likely stop the same way again.
  def non_retriable_finish_reasons
    %w[TOO_MANY_TOOL_CALLS MISSING_THOUGHT_SIGNATURE RECITATION LANGUAGE]
  end

  # A blocked prompt has no candidate, so its block reason is kept off response_finish_reason,
  # where values such as OTHER would read as a candidate finish reason.
  def ensure_model_completion_present!(model_completion)
    if model_completion.prompt_block_reason.present?
      raise Raif::Errors::RefusalError,
        "Model completion #{model_completion.id} was refused by the model " \
          "(prompt blocked: #{model_completion.prompt_block_reason})"
    end

    super
  end

  # promptFeedback.blockReason means the prompt was blocked before generation. A streamed
  # response always carries an accumulated candidate, so the test is that no candidate finished.
  def prompt_block_reason(response_json)
    block_reason = response_json&.dig("promptFeedback", "blockReason")
    block_reason if block_reason.present? && response_json.dig("candidates", 0, "finishReason").blank?
  end

  def connection
    @connection ||= Faraday.new(url: API_BASE_URL, request: Raif.default_request_options) do |f|
      f.headers["x-goog-api-key"] = Raif.config.google_api_key
      f.request :json
      f.response :json
      f.response :raise_error
    end
  end

  def build_endpoint(model_completion)
    if model_completion.stream_response?
      "models/#{model_completion.model_api_name}:streamGenerateContent?alt=sse"
    else
      "models/#{model_completion.model_api_name}:generateContent"
    end
  end

  def streaming_response_type
    Raif::StreamingResponses::Google
  end

  # A long decode completion's row holds every kept hop joined to the current
  # one, so each save (per hop, or per streamed chunk) goes through the merge.
  def update_model_completion(model_completion, response_json, persist: true)
    model_completion.prompt_block_reason = prompt_block_reason(response_json)

    state = model_completion.long_decode_state
    return persist_response_json(model_completion, response_json, persist: persist) unless state

    model_completion.long_decode_hops = state.kept_depth + 1
    persist_response_json(model_completion, state.merge(response_json), persist: persist)
  end

  # Resends the request with each CONTINUATION hop's token until a hop ends any
  # other way. On a retry the state is already on the completion, so the row
  # rolls back to the last kept hop and the loop resumes from its token.
  def perform_long_decode!(model_completion, &block)
    retrying = model_completion.long_decode_state.present?
    state = (model_completion.long_decode_state ||= Raif::Concerns::Llms::Google::LongDecodeState.new)
    restore_long_decode_snapshot!(model_completion, state) if retrying
    endpoint = build_endpoint(model_completion)

    # Google requires each continuation to repeat the original request, so the
    # body is built once and reused for every hop and retry.
    state.request_params ||= build_request_parameters(model_completion)

    loop do
      params = state.resume_token ? state.request_params.merge(continuationToken: state.resume_token) : state.request_params

      response = post_long_decode_hop(model_completion, state, endpoint, params, &block)
      hop_json = model_completion.stream_response? ? state.current_stream.current_response_json : response.body
      discard_unended_hop!(model_completion, state, hop_json) unless hop_ended?(hop_json)
      update_model_completion(model_completion, hop_json)

      case state.finish_hop!(hop_json)
      when :continue
        next
      when :guard
        Raif.logger.warn(
          "Raif::Llms::Google: model completion #{model_completion.id} still ended in CONTINUATION after " \
            "#{state.kept_depth} hops; stopping long decode"
        )
      end

      break
    end

    model_completion
  end

  # Rolls the row back to the last kept hop before a streamed hop's error
  # propagates, so a completion whose retries run out records kept content and
  # billed usage rather than the last chunk's partial text. A stream that closes
  # without its final event is retried as a dropped stream.
  def post_long_decode_hop(model_completion, state, endpoint, params, &block)
    response = with_streaming_chunk_handler(model_completion, block) do |handler|
      connection.post(endpoint) do |req|
        req.body = params
        req.options.on_data = handler if handler
      end
    end

    if model_completion.stream_response? && !hop_ended?(state.current_stream&.current_response_json)
      raise Faraday::ConnectionFailed, "Gemini long decode stream closed before its final event"
    end

    response
  rescue StandardError
    roll_back_dropped_hop!(model_completion, state)
    raise
  rescue Exception
    # Interrupt, a worker shutdown or an outer timeout: a failed rollback is
    # logged so the original exception still propagates.
    begin
      roll_back_dropped_hop!(model_completion, state)
    rescue StandardError => e
      Raif.logger.warn(
        "Raif::Llms::Google - could not roll back long decode hop for model completion #{model_completion.id}: " \
          "#{e.class}: #{e.message}"
      )
    end
    raise
  end

  def roll_back_dropped_hop!(model_completion, state)
    return unless model_completion.stream_response?

    state.record_discarded_usage!(dropped_stream_usage(state.current_stream))
    restore_long_decode_snapshot!(model_completion, state)
  end

  # A hop has ended when its candidate has a finish reason or Google blocked the prompt.
  def hop_ended?(hop_json)
    hop_json&.dig("candidates", 0, "finishReason").present? || prompt_block_reason(hop_json).present?
  end

  # A non-streaming reply with neither would otherwise be saved as the kept hops'
  # text with no finish reason, and complete. It is billed and retried instead.
  def discard_unended_hop!(model_completion, state, hop_json)
    state.record_discarded_usage!(hop_json&.dig("usageMetadata"))
    restore_long_decode_snapshot!(model_completion, state)
    raise Raif::Errors::BlankResponseError,
      "Model completion #{model_completion.id} received a Gemini long decode reply with no finish reason"
  end

  def stream_finished?(stream)
    stream&.current_response_json&.dig("candidates", 0, "finishReason").present?
  end

  # Google bills a dropped stream through its last checkpoint. A hop whose final
  # event arrived before the error is billed in full.
  def dropped_stream_usage(stream)
    stream_finished?(stream) ? stream.current_response_json["usageMetadata"] : stream&.checkpoint_usage
  end

  def build_streaming_response(model_completion)
    super.tap { |streaming_response| model_completion.long_decode_state&.current_stream = streaming_response }
  end

  # A long decode row already holds the kept hops when a hop's handler is built,
  # so the hop's mid-stream writes wait for growth past the whole row.
  def streaming_save_baseline_length(model_completion)
    model_completion.long_decode_state ? model_completion.raw_response.to_s.length : super
  end

  # restore_json already holds the kept hops and billed usage, so it is saved
  # as is rather than merged again.
  def restore_long_decode_snapshot!(model_completion, state)
    model_completion.long_decode_hops = state.kept_depth.positive? ? state.kept_depth : nil
    # calculate_costs sets a cost only when its token count is present, so clear
    # the costs of the discarded chunks for it to recompute from the snapshot.
    model_completion.assign_attributes(prompt_token_cost: nil, output_token_cost: nil, total_cost: nil)
    persist_response_json(model_completion, state.restore_json)
  end

  def persist_response_json(model_completion, response_json, persist: true)
    model_completion.raw_response = if model_completion.response_format_json?
      extract_json_response(response_json)
    else
      extract_text_response(response_json)
    end

    model_completion.response_finish_reason = response_json&.dig("candidates", 0, "finishReason")
    model_completion.response_array = response_json&.dig("candidates", 0, "content", "parts")
    model_completion.response_tool_calls = extract_response_tool_calls(response_json)
    model_completion.citations = extract_citations(response_json)
    model_completion.completion_tokens = derive_completion_tokens(response_json)
    model_completion.prompt_tokens = derive_prompt_tokens(response_json)
    model_completion.total_tokens = response_json&.dig("usageMetadata", "totalTokenCount") ||
      (model_completion.completion_tokens.to_i + model_completion.prompt_tokens.to_i)
    model_completion.cache_read_input_tokens = response_json&.dig("usageMetadata", "cachedContentTokenCount")
    model_completion.save! if persist
  end

  # Gemini reports usageMetadata.candidatesTokenCount as visible-output-only and
  # exposes thinking tokens separately under usageMetadata.thoughtsTokenCount
  # (totalTokenCount = prompt + candidates + thoughts). Roll them together so
  # Raif::ModelCompletion#calculate_costs charges thinking tokens at the
  # output rate, matching what Google bills.
  def derive_completion_tokens(response_json)
    visible = response_json&.dig("usageMetadata", "candidatesTokenCount")
    thoughts = response_json&.dig("usageMetadata", "thoughtsTokenCount")
    # A response that stops with no visible output can still report thinking tokens.
    return if visible.nil? && thoughts.nil?

    visible.to_i + thoughts.to_i
  end

  # Gemini bills tool-grounding prompts (e.g. Google Search via the provider-
  # managed WebSearch tool) at the input rate but reports them in their own
  # field -- usageMetadata.toolUsePromptTokenCount -- rather than rolling them
  # into promptTokenCount. Fold them into prompt_tokens so input-side cost
  # reflects what Gemini actually bills. cachedContentTokenCount remains a
  # subset of promptTokenCount and is unaffected.
  def derive_prompt_tokens(response_json)
    prompt = response_json&.dig("usageMetadata", "promptTokenCount")
    return if prompt.nil?

    tool_use = response_json.dig("usageMetadata", "toolUsePromptTokenCount").to_i
    prompt + tool_use
  end

  def build_request_parameters(model_completion)
    params = {
      contents: model_completion.messages
    }

    if model_completion.system_prompt.present?
      params[:system_instruction] = { parts: [{ text: model_completion.system_prompt }] }
    end

    params[:generationConfig] = build_generation_config(model_completion)

    if supports_native_tool_use?
      tools = build_tools_parameter(model_completion)
      params[:tools] = tools unless tools.blank?

      if model_completion.tool_choice == "required"
        if supports_faithful_required_tool_choice?(model_completion.available_model_tools)
          params[:toolConfig] = { functionCallingConfig: build_required_tool_choice }
        else
          log_required_tool_choice_fallback(model_completion)
        end
      elsif model_completion.tool_choice.present?
        tool_klass = model_completion.tool_choice.constantize
        params[:toolConfig] = { functionCallingConfig: build_forced_tool_choice(tool_klass.tool_name) }
      end
    end

    params
  end

  def build_generation_config(model_completion)
    config = {}

    if supports_temperature?
      temperature = model_completion.temperature || default_temperature
      config[:temperature] = temperature.to_f if temperature.present?
    end

    max_tokens = model_completion.max_completion_tokens || default_max_completion_tokens
    config[:maxOutputTokens] = max_tokens if max_tokens.present?
    config[:stopSequences] = model_completion.stop_sequences if model_completion.stop_sequences.present?
    config[:thinkingConfig] = { thinkingLevel: model_completion.reasoning_effort.to_s.upcase } if model_completion.reasoning_effort

    # Use native JSON schema support for structured output
    if model_completion.response_format_json? && model_completion.json_response_schema.present?
      config[:responseMimeType] = "application/json"
      config[:responseSchema] = sanitize_schema_for_google(model_completion.json_response_schema)
      model_completion.response_format_parameter = "json_schema"
    end

    config
  end

  def extract_text_response(resp)
    parts = resp&.dig("candidates", 0, "content", "parts")
    return if parts.blank?

    parts.select { |p| p.key?("text") }.map { |p| p["text"] }.join
  end

  def extract_json_response(resp)
    # Google AI supports native JSON schema output, so the response should be in the text field
    extract_text_response(resp)
  end

  def extract_citations(resp)
    # Google AI returns grounding metadata for search results
    grounding_metadata = resp&.dig("candidates", 0, "groundingMetadata")
    return [] if grounding_metadata.blank?

    citations = []

    # Extract from grounding chunks
    grounding_chunks = grounding_metadata["groundingChunks"] || []
    grounding_chunks.each do |chunk|
      web = chunk["web"]
      next unless web.present?

      citations << {
        "url" => Raif::Utils::HtmlFragmentProcessor.strip_tracking_parameters(web["uri"]),
        "title" => web["title"]
      }
    end

    citations.uniq { |citation| citation["url"] }
  end

end
