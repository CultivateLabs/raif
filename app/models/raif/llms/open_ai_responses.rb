# frozen_string_literal: true

class Raif::Llms::OpenAiResponses < Raif::Llms::OpenAiBase
  include Raif::Concerns::Llms::OpenAiResponses::Protocol

  def batch_endpoint_path
    "/v1/responses"
  end

private

  def api_path
    "responses"
  end

  def update_model_completion(model_completion, response_json)
    return if response_json.nil?

    model_completion.update!(responses_response_attributes(response_json))
  end

  def build_request_parameters(model_completion)
    parameters = {
      model: api_name,
      input: model_completion.messages,
      # The Responses API defaults `store` to true and then keeps the response
      # object for 30 days, readable in the OpenAI dashboard and retrievable by
      # id. Always sent explicitly, since the parameter's absence is not a
      # neutral position. false is not zero retention - OpenAI's abuse
      # monitoring logs are separate and outlive it.
      store: model_completion.open_ai_store_responses,
    }

    if supports_temperature?
      parameters[:temperature] = model_completion.temperature.to_f
    end

    parameters[:stream] = true if model_completion.stream_response?

    # Add instructions (system prompt) if present
    formatted_system_prompt = format_system_prompt(model_completion)
    if formatted_system_prompt.present?
      parameters[:instructions] = formatted_system_prompt
    end

    # Add max_output_tokens if specified
    if model_completion.max_completion_tokens.present?
      parameters[:max_output_tokens] = model_completion.max_completion_tokens
    end

    apply_responses_tool_parameters!(parameters, model_completion)
    apply_responses_response_format!(parameters, model_completion)
    apply_responses_reasoning!(parameters, model_completion)
  end

end
