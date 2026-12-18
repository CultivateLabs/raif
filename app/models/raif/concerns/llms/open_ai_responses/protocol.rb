# frozen_string_literal: true

# The parts of the OpenAI Responses protocol that every adapter speaking it must
# build identically: tool parameters, response format, reasoning effort, and the
# mapping from a response body onto a Raif::ModelCompletion. Adapters compose these
# from their own build_request_parameters, which keeps the provider-specific base
# parameters (model, store, instructions, temperature, max_output_tokens) visible in
# the adapter while the shared pieces cannot drift between OpenAiResponses and Mistral.
# Raif::Concerns::Llms::OpenAiCompletions::Protocol does the same for Chat Completions.
module Raif::Concerns::Llms::OpenAiResponses::Protocol
  extend ActiveSupport::Concern

  include Raif::Concerns::Llms::OpenAiResponses::MessageFormatting
  include Raif::Concerns::Llms::OpenAiResponses::ToolFormatting
  include Raif::Concerns::Llms::OpenAiResponses::ResponseToolCalls
  include Raif::Concerns::Llms::OpenAi::JsonSchemaValidation

private

  def streaming_response_type
    Raif::StreamingResponses::OpenAiResponses
  end

  def update_model_completion(model_completion, response_json, persist: true)
    return if response_json.nil?

    attributes = responses_response_attributes(response_json)
    persist ? model_completion.update!(attributes) : model_completion.assign_attributes(attributes)
  end

  def responses_response_attributes(response_json)
    {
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
    }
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

  # The manifest gates both `include` values: web search sources need a web_search
  # tool, which reaches the request only when the model declares it in
  # provider_managed_tools, and encrypted reasoning needs the encrypted_reasoning
  # capability. An adapter whose models declare neither sends no `include`.
  def apply_responses_tool_parameters!(parameters, model_completion)
    return parameters unless supports_native_tool_use?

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

    parameters
  end

  # With no format, the Responses API defaults to { "type": "text" }.
  def apply_responses_response_format!(parameters, model_completion)
    response_format = determine_response_format(model_completion)
    if response_format.present?
      parameters[:text] = { format: response_format }
      model_completion.response_format_parameter = response_format[:type]
    end

    parameters
  end

  # A level reaches a completion only when its model declares it
  # (Raif::Llm#resolve_reasoning_effort!), and only adapters whose
  # supports_reasoning_effort? is true may declare levels, so adapters that do not
  # send reasoning effort never get here with a level.
  def apply_responses_reasoning!(parameters, model_completion)
    parameters[:reasoning] = { effort: model_completion.reasoning_effort.to_s } if model_completion.reasoning_effort.present?
    parameters
  end

  def determine_response_format(model_completion)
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
      { type: "json_object" }
    end
  end
end
