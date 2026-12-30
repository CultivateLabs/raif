# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::StreamingResponses::Mistral do
  let(:parser) { described_class.new }

  def feed(*events)
    events.map { |event| parser.process_streaming_event(event["type"], event) }
  end

  it "yields only text, keeps thinking in the body, and finishes on conversation.response.done" do
    results = feed(
      { "type" => "conversation.response.started", "conversation_id" => "conv_1" },
      { "type" => "message.output.delta", "output_index" => 0, "id" => "msg_1", "role" => "assistant", "content_index" => 0,
        "content" => { "type" => "thinking", "thinking" => [{ "type" => "text", "text" => "Let me " }] } },
      { "type" => "message.output.delta", "output_index" => 0, "id" => "msg_1", "role" => "assistant", "content_index" => 0,
        "content" => { "type" => "thinking", "thinking" => [{ "type" => "text", "text" => "think." }] } },
      { "type" => "message.output.delta", "output_index" => 0, "id" => "msg_1", "role" => "assistant", "content_index" => 1, "content" => "Hello" },
      { "type" => "message.output.delta", "output_index" => 0, "id" => "msg_1", "role" => "assistant", "content_index" => 1, "content" => " there" }
    )

    expect(results.map(&:first)).to eq([nil, nil, nil, "Hello", " there"])
    expect(results.map(&:last)).to all(be_nil)

    body = parser.current_response_json
    expect(body["conversation_id"]).to eq("conv_1")
    expect(body["usage"]).to be_nil
    expect(body["outputs"]).to eq([
      { "type" => "message.output", "id" => "msg_1", "role" => "assistant", "content" => [
        { "type" => "thinking", "thinking" => [{ "type" => "text", "text" => "Let me think." }] },
        { "type" => "text", "text" => "Hello there" }
      ] }
    ])

    _delta, finish_reason = feed({ "type" => "conversation.response.done", "usage" => { "prompt_tokens" => 5 } }).last
    expect(finish_reason).to eq("stop")
    expect(parser.current_response_json["usage"]).to eq({ "prompt_tokens" => 5 })
  end

  it "assembles web search executions with their results" do
    feed(
      { "type" => "tool.execution.started", "output_index" => 1, "id" => "tool_exec_1", "name" => "web_search", "arguments" => "{\"query" },
      { "type" => "tool.execution.delta", "output_index" => 1, "id" => "tool_exec_1", "name" => "web_search", "arguments" => "\": \"ecb\"}" },
      { "type" => "tool.execution.done", "output_index" => 1, "id" => "tool_exec_1", "name" => "web_search", "info" => "{\"result\":\"{}\"}" }
    )

    expect(parser.current_response_json["outputs"]).to eq([
      {
        "type" => "tool.execution",
        "id" => "tool_exec_1",
        "name" => "web_search",
        "arguments" => "{\"query\": \"ecb\"}",
        "info" => "{\"result\":\"{}\"}"
      }
    ])
  end

  it "assembles a function call from its argument deltas" do
    call = { "type" => "function.call.delta", "output_index" => 1, "id" => "fc_1", "tool_call_id" => "abc", "name" => "get_weather" }
    feed(call.merge("arguments" => "{\""), call.merge("arguments" => "city\": \"Lyon\"}"))

    expect(parser.current_response_json["outputs"]).to eq([
      { "type" => "function.call", "id" => "fc_1", "tool_call_id" => "abc", "name" => "get_weather", "arguments" => "{\"city\": \"Lyon\"}" }
    ])
  end

  it "raises on an error event" do
    expect do
      feed({ "type" => "conversation.response.error", "message" => "Upstream failure", "code" => 3000 })
    end.to raise_error(Raif::Errors::StreamingError, /Upstream failure/)
  end
end
