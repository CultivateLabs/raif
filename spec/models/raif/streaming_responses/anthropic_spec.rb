# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::StreamingResponses::Anthropic, type: :model do
  subject(:streaming_response) { described_class.new }

  let(:llm){ Raif.llm(:anthropic_claude_4_5_haiku) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
  end

  def model_completion
    @model_completion ||= Raif::ModelCompletion.new(
      llm_model_key: "anthropic_claude_4_5_haiku",
      model_api_name: "claude-haiku-4-5"
    )
  end

  def process_stream(stop_reason:)
    streaming_response.process_streaming_event("message_start", {
      "type" => "message_start",
      "message" => { "id" => "msg_123", "usage" => { "input_tokens" => 10 } }
    })
    streaming_response.process_streaming_event("content_block_start", {
      "type" => "content_block_start",
      "index" => 0,
      "content_block" => { "type" => "text", "text" => "" }
    })
    streaming_response.process_streaming_event("content_block_delta", {
      "type" => "content_block_delta",
      "index" => 0,
      "delta" => { "type" => "text_delta", "text" => "Hello" }
    })
    streaming_response.process_streaming_event("message_delta", {
      "type" => "message_delta",
      "delta" => { "stop_reason" => stop_reason },
      "usage" => { "output_tokens" => 5 }
    })
    streaming_response.process_streaming_event("message_stop", { "type" => "message_stop" })
  end

  it "preserves a max_tokens stop reason through message_stop so a truncated stream is flagged" do
    process_stream(stop_reason: "max_tokens")

    expect(streaming_response.current_response_json["stop_reason"]).to eq("max_tokens")

    llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
    expect(model_completion.response_finish_reason).to eq("max_tokens")
    expect(model_completion).to be_truncated
  end

  it "preserves a normal end_turn stop reason without flagging the stream as truncated" do
    process_stream(stop_reason: "end_turn")

    llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
    expect(model_completion.response_finish_reason).to eq("end_turn")
    expect(model_completion).not_to be_truncated
  end

  describe "citations" do
    def citation(name)
      {
        "type" => "web_search_result_location",
        "url" => "https://example.com/#{name}",
        "title" => name,
        "cited_text" => "Text from #{name}",
        "encrypted_index" => "index-#{name}"
      }
    end

    def start_text_block(index, content_block = { "type" => "text", "text" => "" })
      streaming_response.process_streaming_event("content_block_start", {
        "type" => "content_block_start", "index" => index, "content_block" => content_block
      })
    end

    def stream_delta(index, delta)
      streaming_response.process_streaming_event("content_block_delta", {
        "type" => "content_block_delta", "index" => index, "delta" => delta
      })
    end

    before do
      streaming_response.process_streaming_event("message_start", {
        "type" => "message_start",
        "message" => { "id" => "msg_123", "usage" => { "input_tokens" => 10 } }
      })
    end

    it "keeps every citation on the text block it was streamed for" do
      start_text_block(0)
      stream_delta(0, { "type" => "text_delta", "text" => "First" })
      stream_delta(0, { "type" => "citations_delta", "citation" => citation("a") })
      stream_delta(0, { "type" => "citations_delta", "citation" => citation("b") })
      start_text_block(1, { "type" => "text", "text" => "", "citations" => [] })
      stream_delta(1, { "type" => "citations_delta", "citation" => citation("c") })
      stream_delta(1, { "type" => "text_delta", "text" => "Second" })

      expect(streaming_response.current_response_json["content"]).to eq([
        { "type" => "text", "text" => "First", "citations" => [citation("a"), citation("b")] },
        { "type" => "text", "text" => "Second", "citations" => [citation("c")] }
      ])

      llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
      expect(model_completion.reload.citations).to eq([
        { "url" => "https://example.com/a", "title" => "a" },
        { "url" => "https://example.com/b", "title" => "b" },
        { "url" => "https://example.com/c", "title" => "c" }
      ])
    end

    it "saves no citation whose URL is not http or https" do
      start_text_block(0)
      stream_delta(0, { "type" => "citations_delta", "citation" => citation("a").merge("url" => "javascript:alert(1)") })
      stream_delta(0, { "type" => "citations_delta", "citation" => citation("b") })

      llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)

      expect(model_completion.citations).to eq([{ "url" => "https://example.com/b", "title" => "b" }])
    end

    it "adds no text to the stream for a citation" do
      start_text_block(0)

      delta, finish_reason = stream_delta(0, { "type" => "citations_delta", "citation" => citation("a") })

      expect(delta).to be_nil
      expect(finish_reason).to be_nil
    end
  end
end
