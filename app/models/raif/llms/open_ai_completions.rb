# frozen_string_literal: true

class Raif::Llms::OpenAiCompletions < Raif::Llms::OpenAiBase
  include Raif::Concerns::Llms::OpenAiCompletions::Protocol

  def self.supports_reasoning_effort?
    true
  end

  def batch_endpoint_path
    "/v1/chat/completions"
  end

private

  def api_path
    "chat/completions"
  end

  def build_request_parameters(model_completion)
    parameters = {
      model: api_name,
      messages: chat_completions_messages(model_completion, system_prompt: format_system_prompt(model_completion))
    }
    temperature = request_temperature(model_completion)
    parameters[:temperature] = temperature unless temperature.nil?

    apply_chat_completions_tool_parameters!(parameters, model_completion)
    apply_chat_completions_streaming_parameters!(parameters, model_completion)
    apply_chat_completions_response_format!(parameters, model_completion)
    apply_chat_completions_reasoning!(parameters, model_completion)
  end
end
