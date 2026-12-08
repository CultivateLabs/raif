# frozen_string_literal: true

# Mistral's own API, through its OpenAI-format Responses endpoint (POST /v1/responses).
# The endpoint is stateless: the conversation history goes in `input` on every request.
# Mistral's batch API does not accept /v1/responses, so this adapter has no batch support.
class Raif::Llms::Mistral < Raif::Llm
  include Raif::Concerns::Llms::OpenAiResponses::Protocol

  def self.supports_reasoning_effort?
    true
  end

  def perform_model_completion!(model_completion, &block)
    parameters = build_request_parameters(model_completion)
    response = connection.post("responses") do |req|
      req.body = parameters
      req.options.on_data = streaming_chunk_handler(model_completion, &block) if model_completion.stream_response?
    end

    unless model_completion.stream_response?
      update_model_completion(model_completion, response.body)
    end

    model_completion
  end

private

  def connection
    @connection ||= Faraday.new(url: Raif.config.mistral_base_url, request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.mistral_api_key}"
      f.request :json
      f.response :json
      f.response :raise_error
    end
  end

  def update_model_completion(model_completion, response_json)
    return if response_json.nil?

    model_completion.update!(responses_response_attributes(response_json))
  end

  # The system prompt is sent unchanged. OpenAiBase appends "Return your response as
  # JSON." because OpenAI's json_object mode requires the word JSON in the prompt;
  # Mistral does not document that requirement.
  def build_request_parameters(model_completion)
    parameters = {
      model: model_completion.model_api_name,
      input: model_completion.messages,
      # Mistral documents the endpoint as stateless, but its reference lists `store`
      # without a default, so Raif never asks it to keep a response.
      store: false
    }

    parameters[:temperature] = (model_completion.temperature || default_temperature).to_f if supports_temperature?
    parameters[:stream] = true if model_completion.stream_response?

    system_prompt = model_completion.system_prompt.to_s.strip
    parameters[:instructions] = system_prompt if system_prompt.present?

    max_tokens = model_completion.max_completion_tokens || default_max_completion_tokens
    parameters[:max_output_tokens] = max_tokens if max_tokens.present?

    apply_responses_tool_parameters!(parameters, model_completion)
    apply_responses_response_format!(parameters, model_completion)
    apply_responses_reasoning!(parameters, model_completion)
  end
end
