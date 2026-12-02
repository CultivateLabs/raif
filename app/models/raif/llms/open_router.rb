# frozen_string_literal: true

class Raif::Llms::OpenRouter < Raif::Llm
  include Raif::Concerns::Llms::OpenAiCompletions::MessageFormatting
  include Raif::Concerns::Llms::OpenAiCompletions::ToolFormatting
  include Raif::Concerns::Llms::OpenAiCompletions::ResponseToolCalls
  include Raif::Concerns::Llms::OpenAi::JsonSchemaValidation

  def perform_model_completion!(model_completion, &block)
    if supports_temperature?
      model_completion.temperature ||= default_temperature
    else
      Raif.logger.warn "Temperature is not supported for #{api_name}. Ignoring temperature parameter." if model_completion.temperature.present?
      model_completion.temperature = nil
    end

    parameters = build_request_parameters(model_completion)
    response = connection.post("chat/completions") do |req|
      req.body = parameters
      req.options.on_data = streaming_chunk_handler(model_completion, &block) if model_completion.stream_response?
    end

    unless model_completion.stream_response?
      update_model_completion(model_completion, response.body)
    end

    model_completion
  end

private

  # OpenRouter normalizes finish reasons, so Gemini's other stops (TOO_MANY_TOOL_CALLS etc.)
  # surface only in native_finish_reason, which Raif does not read.
  def refusal_finish_reasons
    ["content_filter"]
  end

  def connection
    @connection ||= Faraday.new(url: "https://openrouter.ai/api/v1", request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.open_router_api_key}"
      f.headers["HTTP-Referer"] = Raif.config.open_router_site_url if Raif.config.open_router_site_url.present?
      f.headers["X-Title"] = Raif.config.open_router_app_name if Raif.config.open_router_app_name.present?
      f.request :json
      f.response :json
      f.response :raise_error
    end
  end

  def streaming_response_type
    Raif::StreamingResponses::OpenAiCompletions
  end

  def update_model_completion(model_completion, response_json)
    return if response_json.nil?

    raw_response = if model_completion.response_format_json?
      extract_json_response(response_json)
    else
      extract_text_response(response_json)
    end

    model_completion.update!(
      response_id: response_json["id"],
      response_finish_reason: response_json.dig("choices", 0, "finish_reason"),
      response_tool_calls: extract_response_tool_calls(response_json),
      raw_response: raw_response,
      response_array: response_json["choices"],
      completion_tokens: response_json.dig("usage", "completion_tokens"),
      prompt_tokens: response_json.dig("usage", "prompt_tokens"),
      total_tokens: response_json.dig("usage", "total_tokens"),
      cache_read_input_tokens: response_json.dig("usage", "prompt_tokens_details", "cached_tokens")
    )
  end

  def build_request_parameters(model_completion)
    params = {
      model: model_completion.model_api_name,
      messages: model_completion.messages,
      # OpenRouter routes to an upstream inference provider, and some of them
      # store prompts non-transiently and train on them. The parameter defaults
      # to "allow", which filters nothing, leaving only the account-level
      # privacy setting on openrouter.ai - not visible from the host app's own
      # code. See https://openrouter.ai/docs/features/privacy-and-logging
      provider: { data_collection: model_completion.open_router_data_collection },
    }

    # data_collection covers training and non-transient storage, not retention.
    # zdr is the parameter that restricts routing to endpoints which do not
    # retain the prompt. Only sent when true: OpenRouter treats false and
    # absent alike, and OR's the per-request value with the account-wide and
    # guardrail settings, so sending false could never relax anything.
    params[:provider][:zdr] = true if model_completion.open_router_zdr

    # Models that deprecate temperature (Claude 5 generation) list it as
    # unsupported on their OpenRouter endpoints. Since schema'd JSON requests
    # send provider.require_parameters: true, including temperature for those
    # models matches zero endpoints and the request 404s.
    if supports_temperature?
      params[:temperature] = model_completion.temperature.to_f
    end

    params[:max_tokens] = model_completion.max_completion_tokens || default_max_completion_tokens

    # Add system message to the messages array if present
    if model_completion.system_prompt.present?
      params[:messages].unshift({ "role" => "system", "content" => model_completion.system_prompt })
    end

    if supports_native_tool_use?
      tools = build_tools_parameter(model_completion)
      params[:tools] = tools unless tools.blank?

      if model_completion.tool_choice == "required"
        params[:tool_choice] = build_required_tool_choice
        params[:parallel_tool_calls] = (model_completion.allow_parallel_tool_calls == true) unless tools.blank?
      elsif model_completion.tool_choice.present?
        tool_klass = model_completion.tool_choice.constantize
        params[:tool_choice] = build_forced_tool_choice(tool_klass.tool_name)
        params[:parallel_tool_calls] = false unless tools.blank?
      end
      # With no tool_choice (conversations, tasks, normal agent iterations) the parameter
      # is intentionally omitted so the request inherits the provider default (parallel
      # allowed), which the conversation and agent paths both handle.
    end

    if model_completion.stream_response?
      # Ask for usage stats in the last chunk
      params[:stream] = true
      params[:stream_options] = { include_usage: true }
    end

    if model_completion.json_response_schema.present?
      # Use OpenRouter's documented structured-output mechanism. With
      # `provider.require_parameters: true` OpenRouter routes only to providers
      # that honor `response_format`, so models that previously needed the
      # `json_response` function-tool workaround (Grok in particular) get the
      # schema enforced provider-side instead of relying on prompt compliance.
      # See https://openrouter.ai/docs/guides/features/structured-outputs and
      # https://openrouter.ai/docs/guides/routing/provider-selection.
      validate_json_schema!(model_completion.json_response_schema)
      params[:response_format] = {
        type: "json_schema",
        json_schema: {
          name: "json_response_schema",
          strict: true,
          schema: model_completion.json_response_schema,
        },
      }
      params[:provider] = params[:provider].merge(require_parameters: true)
      model_completion.response_format_parameter = "json_schema"
    elsif model_completion.response_format_json?
      # Fallback for `response_format: :json` callers without a schema.
      params[:response_format] = { type: "json_object" }
      model_completion.response_format_parameter = "json_object"
    end

    params
  end

  def extract_text_response(resp)
    resp&.dig("choices", 0, "message", "content")
  end

  def extract_json_response(resp)
    # JSON output is enforced provider-side via response_format (json_schema
    # or json_object), so the payload arrives as ordinary message content.
    # The synthetic json_response function-tool workaround is no longer sent,
    # so there is no tool call to unwrap.
    extract_text_response(resp)
  end
end
