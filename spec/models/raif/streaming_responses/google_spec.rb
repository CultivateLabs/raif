# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::StreamingResponses::Google, type: :model do
  subject(:streaming_response) { described_class.new }

  let(:llm) { Raif.llm(:google_gemini_3_8_flash) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
    allow(Raif.config).to receive(:google_api_key) { ENV["GOOGLE_AI_API_KEY"] }
  end

  def model_completion
    @model_completion ||= Raif::ModelCompletion.new(
      llm_model_key: "google_gemini_3_8_flash",
      model_api_name: "gemini-3.8-flash"
    )
  end

  def streamed_chunk(text:, finish_reason: nil)
    candidate = { "content" => { "parts" => [{ "text" => text }] } }
    candidate["finishReason"] = finish_reason if finish_reason
    {
      "candidates" => [candidate],
      "usageMetadata" => { "promptTokenCount" => 10, "candidatesTokenCount" => 5, "totalTokenCount" => 15 }
    }
  end

  it "carries the finish reason into the accumulated response so a truncated stream is flagged" do
    streaming_response.process_streaming_event(nil, streamed_chunk(text: "Hello", finish_reason: "MAX_TOKENS"))

    expect(streaming_response.current_response_json.dig("candidates", 0, "finishReason")).to eq("MAX_TOKENS")

    llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
    expect(model_completion.response_finish_reason).to eq("MAX_TOKENS")
    expect(model_completion).to be_truncated
  end

  it "carries a normal finish reason without flagging the stream as truncated" do
    streaming_response.process_streaming_event(nil, streamed_chunk(text: "Hello", finish_reason: "STOP"))

    llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
    expect(model_completion.response_finish_reason).to eq("STOP")
    expect(model_completion).not_to be_truncated
  end

  describe "part accumulation" do
    def function_call_part
      {
        "functionCall" => { "name" => "wikipedia_search", "args" => { "query" => "Prime Minister of Canada" }, "id" => "call_1" },
        "thoughtSignature" => "sig-abc"
      }
    end

    def chunk_with_parts(parts, finish_reason: nil)
      candidate = { "content" => { "parts" => parts } }
      candidate["finishReason"] = finish_reason if finish_reason
      { "candidates" => [candidate] }
    end

    def accumulated_parts
      streaming_response.current_response_json.dig("candidates", 0, "content", "parts")
    end

    it "appends consecutive text deltas into a single text part" do
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "Hel"))
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "lo", finish_reason: "STOP"))

      expect(accumulated_parts).to eq([{ "text" => "Hello" }])
    end

    # Mirrors the chunk sequence Gemini 3 models actually send for a tool call.
    it "keeps a function call when the finish chunk carries only an empty text part" do
      streaming_response.process_streaming_event(nil, chunk_with_parts([function_call_part]))
      streaming_response.process_streaming_event(nil, chunk_with_parts([{ "text" => "" }], finish_reason: "STOP"))

      expect(accumulated_parts).to eq([function_call_part])

      llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
      expect(model_completion.response_tool_calls.map { |call| call["name"] }).to eq(["wikipedia_search"])
      expect(model_completion.response_tool_calls.first["provider_metadata"]).to eq({ "thought_signature" => "sig-abc" })
    end

    it "keeps streamed text and a following function call as separate parts" do
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "Let me look that up."))
      streaming_response.process_streaming_event(nil, chunk_with_parts([function_call_part], finish_reason: "STOP"))

      expect(accumulated_parts).to eq([{ "text" => "Let me look that up." }, function_call_part])

      llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
      expect(model_completion.raw_response).to eq("Let me look that up.")
      expect(model_completion.response_tool_calls.map { |call| call["name"] }).to eq(["wikipedia_search"])
    end

    it "starts a new text part for text that follows a function call" do
      streaming_response.process_streaming_event(nil, chunk_with_parts([function_call_part]))
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "Searching now.", finish_reason: "STOP"))

      expect(accumulated_parts).to eq([function_call_part, { "text" => "Searching now." }])
    end
  end

  describe "grounding metadata" do
    # Modeled on a live Google Search grounded stream: text chunks carry no
    # groundingMetadata, and the final chunk carries all of it beside the finish
    # reason and an empty text part. Redirect tokens, the thought signature and
    # the response id are fake.
    def grounding_metadata
      {
        "searchEntryPoint" => { "renderedContent" => "<div>search suggestions</div>" },
        "groundingChunks" => [
          { "web" => { "uri" => "https://vertexaisearch.cloud.google.com/grounding-api-redirect/fake-token-1", "title" => "example.com" } },
          { "web" => { "uri" => "https://vertexaisearch.cloud.google.com/grounding-api-redirect/fake-token-2", "title" => "example.org" } }
        ],
        "groundingSupports" => [
          { "segment" => { "startIndex" => 0, "endIndex" => 22, "text" => "Chipmakers testified." }, "groundingChunkIndices" => [0, 1] }
        ],
        "webSearchQueries" => ["biggest tech news this week"]
      }
    end

    def grounded_text_chunk(text)
      {
        "candidates" => [{ "content" => { "parts" => [{ "text" => text }], "role" => "model" }, "index" => 0 }],
        "usageMetadata" => { "promptTokenCount" => 20, "candidatesTokenCount" => 8, "totalTokenCount" => 28 },
        "modelVersion" => "gemini-3.5-flash-lite",
        "responseId" => "fake-response-id"
      }
    end

    def grounded_final_chunk
      {
        "candidates" => [{
          "content" => { "parts" => [{ "text" => "", "thoughtSignature" => "fake-signature" }], "role" => "model" },
          "finishReason" => "STOP",
          "index" => 0,
          "groundingMetadata" => grounding_metadata
        }],
        "usageMetadata" => { "promptTokenCount" => 20, "candidatesTokenCount" => 8, "totalTokenCount" => 28 },
        "modelVersion" => "gemini-3.5-flash-lite",
        "responseId" => "fake-response-id"
      }
    end

    def accumulated_grounding_metadata
      streaming_response.current_response_json.dig("candidates", 0, "groundingMetadata")
    end

    it "records the same citations as a non-streamed response" do
      streaming_response.process_streaming_event(nil, grounded_text_chunk("Chipmakers "))
      streaming_response.process_streaming_event(nil, grounded_text_chunk("testified."))
      expect(accumulated_grounding_metadata).to be_nil

      streaming_response.process_streaming_event(nil, grounded_final_chunk)
      expect(accumulated_grounding_metadata).to eq(grounding_metadata)

      non_streamed_json = {
        "candidates" => [{
          "content" => { "parts" => [{ "text" => "Chipmakers testified." }], "role" => "model" },
          "finishReason" => "STOP",
          "groundingMetadata" => grounding_metadata
        }]
      }

      llm.send(:update_model_completion, model_completion, streaming_response.current_response_json)
      expect(model_completion.citations).to eq(llm.send(:extract_citations, non_streamed_json))
      expect(model_completion.citations.map { |citation| citation["title"] }).to eq(["example.com", "example.org"])
    end

    it "keeps recorded grounding metadata when a later chunk carries none" do
      streaming_response.process_streaming_event(nil, grounded_final_chunk)
      streaming_response.process_streaming_event(nil, grounded_text_chunk(""))

      expect(accumulated_grounding_metadata).to eq(grounding_metadata)
    end

    it "replaces earlier grounding metadata rather than appending to it" do
      partial = grounding_metadata.merge("groundingChunks" => grounding_metadata["groundingChunks"].first(1))
      first_chunk = grounded_text_chunk("Chipmakers ")
      first_chunk["candidates"][0]["groundingMetadata"] = partial

      streaming_response.process_streaming_event(nil, first_chunk)
      streaming_response.process_streaming_event(nil, grounded_final_chunk)

      expect(accumulated_grounding_metadata["groundingChunks"].size).to eq(2)
    end
  end

  describe "continuation tokens" do
    def token_chunk(text:, token:, candidates_tokens:, finish_reason: nil)
      candidate = { "content" => { "parts" => [{ "text" => text }] }, "continuationToken" => token }
      candidate["finishReason"] = finish_reason if finish_reason
      {
        "candidates" => [candidate],
        "usageMetadata" => { "promptTokenCount" => 10, "candidatesTokenCount" => candidates_tokens, "totalTokenCount" => 10 + candidates_tokens }
      }
    end

    it "has no checkpoint before the first token" do
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "Hello"))

      expect(streaming_response.checkpoint_usage).to be_nil
      expect(streaming_response.continuation_token).to be_nil
    end

    it "treats a chunk with a token and no finish reason as a checkpoint" do
      delta, finish_reason = streaming_response.process_streaming_event(nil, token_chunk(text: "abc", token: "CP_1", candidates_tokens: 32_771))
      streaming_response.process_streaming_event(nil, streamed_chunk(text: "def"))

      expect([delta, finish_reason]).to eq(["abc", nil])
      expect(streaming_response.continuation_token).to eq("CP_1")
      expect(streaming_response.checkpoint_usage).to include("candidatesTokenCount" => 32_771)
      expect(streaming_response.current_response_json.dig("candidates", 0, "content", "parts")).to eq([{ "text" => "abcdef" }])
      expect(streaming_response.current_response_json.dig("candidates", 0)).not_to have_key("continuationToken")
    end

    it "mirrors the hop-ending token into the response JSON" do
      streaming_response.process_streaming_event(nil, token_chunk(text: "abc", token: "CP_1", candidates_tokens: 32_771))
      streaming_response.process_streaming_event(
        nil,
        token_chunk(text: "", token: "HOP_1", candidates_tokens: 65_536, finish_reason: "CONTINUATION")
      )

      candidate = streaming_response.current_response_json.dig("candidates", 0)
      expect(candidate["finishReason"]).to eq("CONTINUATION")
      expect(candidate["continuationToken"]).to eq("HOP_1")
      expect(streaming_response.checkpoint_usage).to include("candidatesTokenCount" => 32_771)
    end
  end
end
