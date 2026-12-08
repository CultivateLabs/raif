# frozen_string_literal: true

class Raif::Llms::OpenAiResponses < Raif::Llms::OpenAiBase
  include Raif::Concerns::Llms::OpenAiResponses::MessageFormatting
  include Raif::Concerns::Llms::OpenAiResponses::ToolFormatting
  include Raif::Concerns::Llms::OpenAiResponses::ResponseToolCalls

  def batch_endpoint_path
    "/v1/responses"
  end

private

  def api_path
    "responses"
  end

  def streaming_response_type
    Raif::StreamingResponses::OpenAiResponses
  end

  def update_model_completion(model_completion, response_json)
    return if response_json.nil?

    model_completion.update!(
      response_id: response_json["id"],
      response_finish_reason: extract_response_finish_reason(response_json),
      response_tool_calls: extract_response_tool_calls(response_json),
      raw_response: extract_raw_response(response_json),
      response_array: response_json["output"],
      citations: extract_citations(response_json),
      completion_tokens: response_json.dig("usage", "output_tokens"),
      prompt_tokens: response_json.dig("usage", "input_tokens"),
      total_tokens: response_json.dig("usage", "total_tokens"),
      cache_read_input_tokens: response_json.dig("usage", "input_tokens_details", "cached_tokens")
    )
  end

  # An incomplete response (e.g. it hit max_output_tokens mid-generation) reports a
  # top-level status of "incomplete" with the specific reason under incomplete_details.
  def extract_response_finish_reason(resp)
    if resp["status"] == "incomplete"
      resp.dig("incomplete_details", "reason") || "incomplete"
    else
      resp["status"]
    end
  end

  def extract_raw_response(resp)
    text_outputs = []

    output_messages = resp["output"]&.select{ |output_item| output_item["type"] == "message" }
    output_messages&.each do |output_message|
      output_message["content"].each do |content_item|
        text_outputs << content_item["text"] if content_item["type"] == "output_text"
      end
    end

    text_outputs.join("\n").presence
  end

  def extract_citations(resp)
    return [] if resp["output"].blank?

    citations = []

    # Look through output messages for citations in annotations
    output_messages = resp["output"].select{|output_item| output_item["type"] == "message" }
    output_messages.each do |output_message|
      next unless output_message["content"].present?

      output_message["content"].each do |content_item|
        next unless content_item["type"] == "output_text" && content_item["annotations"].present?

        content_item["annotations"].each do |annotation|
          next unless annotation["type"] == "url_citation"

          citations << {
            "url" => Raif::Utils::HtmlFragmentProcessor.strip_tracking_parameters(annotation["url"]),
            "title" => annotation["title"]
          }
        end
      end
    end

    citations.uniq{|citation| citation["url"] }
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

    temperature = request_temperature(model_completion)
    parameters[:temperature] = temperature unless temperature.nil?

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

    # If the LLM supports native tool use and there are available tools, add them to the parameters
    if supports_native_tool_use?
      tools = build_tools_parameter(model_completion)
      parameters[:tools] = tools unless tools.blank?

      # The response lists a search's pages only when asked. Without them, a page the text
      # cites without a url_citation annotation cannot be told apart from one cited from memory.
      if tools&.any? { |tool| tool[:type].to_s.start_with?("web_search") }
        parameters[:include] = ["web_search_call.action.sources"]
      end

      # With store: false, OpenAI keeps no reasoning between requests, so a tool-calling
      # loop loses the model's reasoning at every step unless the encrypted items are
      # requested here and replayed with their tool calls (see #format_tool_call_message).
      # Only NativeToolCallingAgent replays them, so other callers do not ask for them.
      if supports_encrypted_reasoning? && tools.present? && model_completion.source.is_a?(Raif::Agents::NativeToolCallingAgent)
        parameters[:include] = [*parameters[:include], "reasoning.encrypted_content"]
      end

      if model_completion.tool_choice == "required"
        parameters[:tool_choice] = build_required_tool_choice
        parameters[:parallel_tool_calls] = (model_completion.allow_parallel_tool_calls == true) unless tools.blank?
      elsif model_completion.tool_choice.present?
        tool_klass = model_completion.tool_choice.constantize
        parameters[:tool_choice] = build_forced_tool_choice(tool_klass.tool_name)
        parameters[:parallel_tool_calls] = false unless tools.blank?
      end
      # With no tool_choice (conversations, tasks, normal agent iterations) the parameter
      # is intentionally omitted so the request inherits the provider default (parallel
      # allowed), which the conversation and agent paths both handle.
    end

    # Add response format if needed. Default will be { "type": "text" }
    response_format = determine_response_format(model_completion)
    if response_format.present?
      parameters[:text] = { format: response_format }
      model_completion.response_format_parameter = response_format[:type]
    end

    parameters
  end

  def determine_response_format(model_completion)
    # Only configure response format for JSON outputs
    return unless model_completion.response_format_json?

    if model_completion.json_response_schema.present? && supports_structured_outputs?
      validate_json_schema!(model_completion.json_response_schema)

      {
        type: "json_schema",
        name: "json_response_schema",
        strict: true,
        schema: model_completion.json_response_schema
      }
    else
      # Default JSON mode for OpenAI models that don't support structured outputs or no schema is provided
      { type: "json_object" }
    end
  end

end
