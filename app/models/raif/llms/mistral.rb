# frozen_string_literal: true

# Mistral's Conversations API (POST /v1/conversations), sent with store: false so
# Mistral keeps nothing: the whole history goes in `inputs` on every request.
class Raif::Llms::Mistral < Raif::Llm
  include Raif::Concerns::Llms::Mistral::MessageFormatting
  include Raif::Concerns::Llms::Mistral::ToolFormatting
  include Raif::Concerns::Llms::Mistral::ResponseParsing
  include Raif::Concerns::Llms::OpenAi::JsonSchemaValidation
  include Raif::Concerns::Llms::Mistral::BatchInference

  def self.supports_reasoning_effort?
    true
  end

  # Conversations accepts only tool_choice auto, none and required, for every model.
  def supports_forced_tool_choice?
    false
  end

  # Mistral rejects tool_choice "required" when a built-in connector such as
  # web_search is among the tools.
  def supports_faithful_required_tool_choice?(available_model_tools)
    super && Array(available_model_tools).none? do |tool|
      tool_class = tool.is_a?(String) ? tool.constantize : tool
      tool_class.provider_managed?
    end
  end

  def perform_model_completion!(model_completion, &block)
    parameters = build_request_parameters(model_completion)
    response = connection.post("conversations") do |req|
      req.body = parameters
      req.options.on_data = streaming_chunk_handler(model_completion, &block) if model_completion.stream_response?
    end

    unless model_completion.stream_response?
      update_model_completion(model_completion, response.body)
    end

    model_completion
  end

private

  def streaming_response_type
    Raif::StreamingResponses::Mistral
  end

  def connection
    @connection ||= Faraday.new(url: Raif.config.mistral_base_url, request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.mistral_api_key}"
      f.request :json
      f.response :json
      f.response :raise_error
    end
  end

  # The system prompt goes to `instructions` with only its surrounding whitespace
  # stripped. OpenAiBase appends "Return your response as JSON." because OpenAI's
  # json_object mode requires the word JSON in the prompt; Mistral does not
  # document that requirement.
  def build_request_parameters(model_completion)
    parameters = {
      model: model_completion.model_api_name,
      inputs: model_completion.messages,
      store: false
    }

    system_prompt = model_completion.system_prompt.to_s.strip
    parameters[:instructions] = system_prompt if system_prompt.present?

    if supports_native_tool_use?
      tools = build_tools_parameter(model_completion)
      parameters[:tools] = tools if tools.present?
    end

    completion_args = build_completion_args(model_completion)
    parameters[:completion_args] = completion_args if completion_args.present?

    parameters[:stream] = true if model_completion.stream_response?
    parameters
  end

  def build_completion_args(model_completion)
    args = {}
    args[:temperature] = (model_completion.temperature || default_temperature).to_f if supports_temperature?

    max_tokens = model_completion.max_completion_tokens || default_max_completion_tokens
    args[:max_tokens] = max_tokens if max_tokens.present?

    response_format = determine_response_format(model_completion)
    if response_format.present?
      args[:response_format] = response_format
      model_completion.response_format_parameter = response_format[:type]
    end

    tool_choice = build_tool_choice(model_completion)
    args[:tool_choice] = tool_choice if tool_choice.present?

    args[:reasoning_effort] = model_completion.reasoning_effort.to_s if model_completion.reasoning_effort.present?
    args
  end

  def determine_response_format(model_completion)
    return unless model_completion.response_format_json?

    if model_completion.json_response_schema.present? && supports_structured_outputs?
      validate_json_schema!(model_completion.json_response_schema)

      {
        type: "json_schema",
        json_schema: {
          name: "json_response_schema",
          strict: true,
          schema: model_completion.json_response_schema
        }
      }
    else
      { type: "json_object" }
    end
  end

  # A forced tool raises in build_forced_tool_choice, because supports_forced_tool_choice? is false.
  def build_tool_choice(model_completion)
    return if model_completion.tool_choice.blank?
    return build_forced_tool_choice(model_completion.tool_choice.constantize.tool_name) unless model_completion.tool_choice == "required"
    return build_required_tool_choice if supports_faithful_required_tool_choice?(model_completion.available_model_tools)

    Raif.logger.warn(
      "Mistral rejects tool_choice: :required when provider-managed tools are present. " \
        "Sending no tool_choice for #{model_completion.model_api_name} " \
        "(tools: #{model_completion.available_model_tools_map.keys.join(", ")})"
    )
    nil
  end
end
