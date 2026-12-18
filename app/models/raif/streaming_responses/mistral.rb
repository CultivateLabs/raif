# frozen_string_literal: true

# Rebuilds a Conversations response body ({conversation_id, outputs, usage}) from its
# stream events, so Raif::Llms::Mistral parses streamed and synchronous responses the
# same way. The body stays valid after every event: Raif::Llm#streaming_chunk_handler
# saves it mid-stream, and `usage` stays nil until conversation.response.done.
class Raif::StreamingResponses::Mistral

  def initialize
    @outputs = []
    @conversation_id = nil
    @usage = nil
    @finish_reason = nil
  end

  def process_streaming_event(_event_type, event)
    delta = nil

    case event["type"]
    when "conversation.response.started"
      @conversation_id = event["conversation_id"]
    when "message.output.delta"
      delta = append_message_delta(event)
    when "tool.execution.started"
      @outputs[event["output_index"]] = {
        "type" => "tool.execution",
        "id" => event["id"],
        "name" => event["name"],
        "arguments" => event["arguments"].to_s
      }
    when "tool.execution.delta"
      entry = @outputs[event["output_index"]]
      entry["arguments"] += event["arguments"].to_s if entry
    when "tool.execution.done"
      entry = @outputs[event["output_index"]] ||= { "type" => "tool.execution", "id" => event["id"], "name" => event["name"] }
      entry["info"] = event["info"]
    when "function.call.delta"
      entry = @outputs[event["output_index"]] ||= {
        "type" => "function.call",
        "id" => event["id"],
        "tool_call_id" => event["tool_call_id"],
        "name" => event["name"],
        "arguments" => ""
      }
      entry["arguments"] += event["arguments"].to_s
    when "conversation.response.done"
      @usage = event["usage"]
      @finish_reason = "stop"
    when "conversation.response.error", "error"
      raise Raif::Errors::StreamingError.new(
        message: event["message"].presence || event.to_s,
        type: event["type"],
        code: event["code"],
        event: event
      )
    end

    [delta, @finish_reason]
  end

  def current_response_json
    {
      "conversation_id" => @conversation_id,
      "outputs" => @outputs.compact.map { |entry| entry["content"].is_a?(Array) ? entry.merge("content" => entry["content"].compact) : entry },
      "usage" => @usage
    }
  end

private

  # Text arrives as a plain string; reasoning arrives as a `thinking` chunk. Only text
  # is yielded to the caller.
  def append_message_delta(event)
    entry = @outputs[event["output_index"]] ||= {
      "type" => "message.output",
      "id" => event["id"],
      "role" => event["role"],
      "content" => []
    }
    content_index = event["content_index"].to_i
    content = event["content"]

    if content.is_a?(String)
      chunk = entry["content"][content_index] ||= { "type" => "text", "text" => "" }
      chunk["text"] += content
      content
    elsif content.is_a?(Hash) && content["type"] == "text"
      chunk = entry["content"][content_index] ||= { "type" => "text", "text" => "" }
      chunk["text"] += content["text"].to_s
      content["text"]
    elsif content.is_a?(Hash) && content["type"] == "thinking"
      chunk = entry["content"][content_index] ||= { "type" => "thinking", "thinking" => [{ "type" => "text", "text" => "" }] }
      chunk["thinking"].first["text"] += Array(content["thinking"]).sum("") { |part| part["text"].to_s }
      nil
    end
  end

end
