# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Google, "long decode" do
  let(:llm) { Raif.llm(:google_gemini_4_carbon) }
  let(:messages) { [{ role: "user", content: "Copy these lines" }] }
  let(:fixture_dir) { Raif::Engine.root.join("spec/fixtures/llm_responses/google/long_decode") }
  let(:hop1) { JSON.parse(File.read(fixture_dir.join("nonstreaming_hop1.json"))) }
  let(:hop2) { JSON.parse(File.read(fixture_dir.join("nonstreaming_hop2.json"))) }
  let(:hop1_text) { hop1.dig("candidates", 0, "content", "parts", 0, "text") }
  let(:hop2_text) { hop2.dig("candidates", 0, "content", "parts", 0, "text") }

  # Each request takes the next queued reply: a Hash is a 200 JSON body, an Integer an error status.
  let(:replies) { [] }
  let(:sent_bodies) { [] }
  # Each streamed request takes the next queued list of events, fed to on_data as
  # SSE; a list ending in :drop raises a connection failure after its events.
  let(:stream_replies) { [] }
  let(:stubs) do
    Faraday::Adapter::Test::Stubs.new do |stub|
      stub.post("models/gemini-4-carbon:generateContent") do |env|
        sent_bodies << JSON.parse(env.request_body)
        reply = replies.shift || raise("no reply queued for request #{sent_bodies.size}")
        headers = { "Content-Type" => "application/json" }
        reply.is_a?(Integer) ? [reply, headers, "{}"] : [200, headers, reply.to_json]
      end

      stub.post("models/gemini-4-carbon:streamGenerateContent?alt=sse") do |env|
        sent_bodies << JSON.parse(env.request_body)
        events = stream_replies.shift || raise("no stream queued for request #{sent_bodies.size}")
        events.each do |event|
          raise Faraday::ConnectionFailed, "stream dropped" if event == :drop
          raise event if event.is_a?(Class)

          chunk = "data: #{event.to_json}\r\n\r\n"
          env.request.on_data.call(chunk, chunk.bytesize, env)
        end
        [200, { "Content-Type" => "text/event-stream" }, ""]
      end
    end
  end

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
    allow(llm).to receive(:connection).and_return(
      Faraday.new do |builder|
        builder.adapter :test, stubs
        builder.request :json
        builder.response :json
        builder.response :raise_error
      end
    )
  end

  def response(parts:, finish:, token: nil, usage: { "promptTokenCount" => 10, "candidatesTokenCount" => 5, "totalTokenCount" => 15 }, chunks: nil)
    candidate = { "content" => { "role" => "model", "parts" => parts }, "finishReason" => finish, "index" => 0 }
    candidate["continuationToken"] = token if token
    candidate["groundingMetadata"] = { "groundingChunks" => chunks } if chunks
    { "candidates" => [candidate], "usageMetadata" => usage }
  end

  def thinking_only_hop(token: "TOKEN_HOP_1")
    response(parts: [], finish: "CONTINUATION", token: token,
      usage: { "promptTokenCount" => 10, "candidatesTokenCount" => 0, "thoughtsTokenCount" => 32_768, "totalTokenCount" => 32_778 })
  end

  def chat(**options)
    llm.chat(messages: messages, long_decode: true, max_completion_tokens: 40_000, **options)
  end

  describe "non-streaming" do
    it "continues across hops and joins the response" do
      replies.push(hop1, hop2)
      model_completion = chat

      expect(sent_bodies.size).to eq(2)
      expect(sent_bodies[1]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(sent_bodies[1].except("continuationToken")).to eq(sent_bodies[0])
      expect(sent_bodies.map { |body| body.dig("generationConfig", "maxOutputTokens") }).to eq([40_000, 40_000])
      expect(model_completion.raw_response).to eq(hop1_text + hop2_text)
      expect(model_completion.prompt_tokens).to eq(69_645 + 102_413)
      expect(model_completion.completion_tokens).to eq(32_768 + 3_835)
      expect(model_completion.total_tokens).to eq(102_413 + 106_248)
      expect(model_completion.response_finish_reason).to eq("STOP")
      expect(model_completion.request_settings).to eq({ "long_decode" => true })
      expect(model_completion.reload.long_decode_hops).to eq(2)
      expect(model_completion.max_completion_tokens).to eq(40_000)
      expect(model_completion).to be_completed
    end

    it "sends one request without long decode" do
      replies.push(hop1)
      model_completion = llm.chat(messages: messages, max_completion_tokens: 40_000)

      expect(sent_bodies.size).to eq(1)
      expect(sent_bodies[0].dig("generationConfig", "maxOutputTokens")).to eq(32_768)
      expect(sent_bodies[0]).not_to have_key("continuationToken")
      expect(model_completion.long_decode_hops).to be_nil
    end

    it "stops on MAX_TOKENS and reports truncation" do
      replies.push(hop1, response(parts: [{ "text" => " more" }], finish: "MAX_TOKENS"))
      model_completion = chat

      expect(sent_bodies.size).to eq(2)
      expect(model_completion).to be_truncated
      expect(model_completion.raw_response).to eq("#{hop1_text} more")
    end

    it "stops on CONTINUATION without a token" do
      replies.push(response(parts: [{ "text" => "partial" }], finish: "CONTINUATION"))
      model_completion = chat

      expect(sent_bodies.size).to eq(1)
      expect(model_completion).to be_truncated
      expect(model_completion.long_decode_hops).to eq(1)
    end

    it "continues after a thinking-only hop" do
      replies.push(thinking_only_hop, hop2)
      model_completion = chat

      expect(sent_bodies.size).to eq(2)
      expect(model_completion.raw_response).to eq(hop2_text.strip)
      expect(model_completion.completion_tokens).to eq(32_768 + 3_835)
    end

    it "collects a function call from a later hop" do
      call = { "functionCall" => { "name" => "fetch_url", "args" => { "url" => "https://example.com" } } }
      replies.push(hop1, response(parts: [call], finish: "STOP"))
      model_completion = chat(available_model_tools: [Raif::ModelTools::FetchUrl])

      expect(model_completion.response_tool_calls.map { |tool_call| tool_call["name"] }).to eq(["fetch_url"])
      expect(model_completion.raw_response).to eq(hop1_text)
    end

    it "merges citations across hops" do
      shared = { "web" => { "uri" => "https://example.com/shared", "title" => "Shared" } }
      first = { "web" => { "uri" => "https://example.com/first", "title" => "First" } }
      second = { "web" => { "uri" => "https://example.com/second", "title" => "Second" } }
      replies.push(
        response(parts: [{ "text" => "a" }], finish: "CONTINUATION", token: "T1", chunks: [shared, first]),
        response(parts: [{ "text" => "b" }], finish: "STOP", chunks: [shared, second])
      )
      model_completion = chat

      expect(model_completion.citations.map { |citation| citation["url"] })
        .to eq(%w[https://example.com/shared https://example.com/first https://example.com/second])
    end

    it "stops at depth 32" do
      Raif::Concerns::Llms::Google::LongDecodeState::MAX_DEPTH.times do |i|
        replies.push(response(parts: [{ "text" => "x" }], finish: "CONTINUATION", token: "T#{i}"))
      end
      allow(Raif.logger).to receive(:warn)
      model_completion = chat

      expect(sent_bodies.size).to eq(32)
      expect(model_completion).to be_truncated
      expect(model_completion.long_decode_hops).to eq(32)
      expect(Raif.logger).to have_received(:warn).with(/#{model_completion.id}/)
    end

    it "resumes a retry from the last kept hop" do
      replies.push(hop1, 500, hop2)
      model_completion = chat

      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[2]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(model_completion.raw_response).to eq(hop1_text + hop2_text)
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.long_decode_hops).to eq(2)
    end

    it "resumes a blank-response retry from the last kept hop and bills the discarded hop" do
      empty_stop = response(parts: [{ "text" => "" }], finish: "STOP",
        usage: { "promptTokenCount" => 100, "candidatesTokenCount" => 0, "totalTokenCount" => 100 })
      replies.push(thinking_only_hop, empty_stop, hop2)
      model_completion = chat

      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[2]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(model_completion.raw_response).to eq(hop2_text.strip)
      expect(model_completion.prompt_tokens).to eq(10 + 100 + 102_413)
      expect(model_completion.completion_tokens).to eq(32_768 + 0 + 3_835)
      expect(model_completion.long_decode_hops).to eq(2)
      expect(model_completion.retry_count).to eq(1)
    end

    it "completes without a retry when hop 1 has text and hop 2 is empty" do
      replies.push(hop1, response(parts: [{ "text" => "" }], finish: "STOP"))
      model_completion = chat

      expect(sent_bodies.size).to eq(2)
      expect(model_completion).to be_completed
      expect(model_completion.raw_response).to eq(hop1_text)
      expect(model_completion.retry_count).to eq(0)
    end

    it "records earlier hops when a later hop fails" do
      replies.push(hop1, 500, 500, 500)

      expect { chat }.to raise_error(Faraday::ServerError)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq(hop1_text)
      expect(model_completion.prompt_tokens).to eq(69_645)
      expect(model_completion.completion_tokens).to eq(32_768)
      expect(model_completion.long_decode_hops).to eq(1)
    end

    it "prices a later-hop retry without the multiplier" do
      replies.push(hop1, 500, hop2)
      model_completion = chat

      rates = model_completion.send(:token_rates)
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.prompt_token_cost).to be_within(1e-12).of(model_completion.prompt_tokens * rates[:input])
    end

    it "builds the request once and resends it unchanged on every hop and retry" do
      allow(llm).to receive(:build_request_parameters).and_call_original
      replies.push(hop1, 500, hop2)
      chat

      expect(llm).to have_received(:build_request_parameters).once
      expect(sent_bodies[1].except("continuationToken")).to eq(sent_bodies[0])
      expect(sent_bodies[2].except("continuationToken")).to eq(sent_bodies[0])
    end

    it "sends the same thinking level on every hop" do
      replies.push(hop1, hop2)
      chat(reasoning_effort: :high)

      expect(sent_bodies.map { |body| body.dig("generationConfig", "thinkingConfig") }).to eq([{ "thinkingLevel" => "HIGH" }] * 2)
    end

    it "fails on the first attempt when a later hop is refused" do
      replies.push(hop1, response(parts: [], finish: "SAFETY", usage: { "promptTokenCount" => 10, "totalTokenCount" => 10 }))

      expect { chat }.to raise_error(Raif::Errors::RefusalError)
      expect(sent_bodies.size).to eq(2)
    end

    it "retries a later hop that returns no candidate instead of completing the kept text" do
      replies.push(hop1, {}, hop2)
      model_completion = chat

      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[2]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.raw_response).to eq(hop1_text + hop2_text)
      expect(model_completion.response_finish_reason).to eq("STOP")
    end

    it "fails rather than completes when every retry of a later hop returns no candidate" do
      replies.push(hop1, {}, {}, {})

      expect { chat }.to raise_error(Raif::Errors::BlankResponseError)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq(hop1_text)
      expect(model_completion.response_finish_reason).to eq("CONTINUATION")
      expect(model_completion.long_decode_hops).to eq(1)
    end
  end

  describe "streaming" do
    def sse_events(name)
      File.read(fixture_dir.join(name)).split("\r\n\r\n").map { |event| JSON.parse(event.delete_prefix("data: ")) }
    end

    def text_of(events)
      events.sum("") { |event| event.dig("candidates", 0, "content", "parts").sum("") { |part| part["text"].to_s } }
    end

    let(:stream_hop1) { sse_events("streaming_hop1.sse") }
    let(:stream_hop2) { sse_events("streaming_hop2.sse") }
    let(:checkpoint_events) { stream_hop1.select { |e| e.dig("candidates", 0, "continuationToken") && !e.dig("candidates", 0, "finishReason") } }
    let(:deltas) { [] }

    def stream_chat
      llm.chat(messages: messages, long_decode: true, max_completion_tokens: 76_000) { |_mc, delta, _event| deltas << delta }
    end

    it "streams across hops as one stream" do
      stream_replies.push(stream_hop1, stream_hop2)
      model_completion = stream_chat

      expect(sent_bodies.size).to eq(2)
      expect(sent_bodies[0]).not_to have_key("continuationToken")
      expect(sent_bodies[1]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(deltas.join).to eq(text_of(stream_hop1) + text_of(stream_hop2))
      expect(model_completion.raw_response).to eq((text_of(stream_hop1) + text_of(stream_hop2)).strip)
      expect(model_completion.prompt_tokens).to eq(69_645 + 135_181)
      expect(model_completion.completion_tokens).to eq(65_536 + 3_835)
      expect(model_completion.response_finish_reason).to eq("STOP")
      expect(model_completion.long_decode_hops).to eq(2)
    end

    it "counts a later hop's mid-stream writes from the kept hops and persists the complete response" do
      clock = 0.0
      allow_any_instance_of(Raif::Llm::StreamingSaveState).to receive(:clock) { clock += 2.0 }
      text_event = ->(text) { { "candidates" => [{ "content" => { "role" => "model", "parts" => [{ "text" => text }] }, "index" => 0 }] } }
      # Hop 2 adds 500 characters to the 2,000 kept from hop 1, less than the
      # 50% growth a mid-stream write needs.
      hop1_text_chunks = Array.new(200) { "a" * 10 }
      hop2_text_chunks = Array.new(50) { "c" * 10 }
      hop1_events = hop1_text_chunks.map(&text_event) << response(parts: [], finish: "CONTINUATION", token: "TOKEN_SYNTH_1")
      hop2_events = hop2_text_chunks.map(&text_event) << response(parts: [], finish: "STOP")
      stream_replies.push(hop1_events, hop2_events)
      captured_deltas = []
      model_completion = nil
      full_text = hop1_text_chunks.join + hop2_text_chunks.join

      lengths = model_completion_raw_response_writes do
        model_completion = llm.chat(messages: messages, long_decode: true, max_completion_tokens: 76_000) do |_mc, delta, _event|
          captured_deltas << delta
        end
      end

      # Hop 1 grows from nothing; its end and the hop boundary that follows
      # send one UPDATE between them, because the boundary assigns the same
      # values. Hop 2 writes only at its end.
      expect(lengths.count(2_000)).to eq(1)
      expect(lengths.select { |length| length > 2_000 }).to eq([2_500])
      expect(lengths.sum).to be <= (4 * 2_000) + 2_500
      expect(captured_deltas.join).to eq(full_text)
      expect(model_completion.reload.raw_response).to eq(full_text)
      expect(model_completion.response_finish_reason).to eq("STOP")
      expect(model_completion.long_decode_hops).to eq(2)
      expect(model_completion.prompt_tokens).to be > 0
      expect(model_completion.completion_tokens).to be > 0
    end

    it "bills nothing for a stream dropped before its first checkpoint" do
      stream_replies.push(stream_hop1, [:drop], stream_hop2)
      model_completion = stream_chat

      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[2]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(model_completion.prompt_tokens).to eq(69_645 + 135_181)
      expect(model_completion.completion_tokens).to eq(65_536 + 3_835)
      expect(model_completion.retry_count).to eq(1)
    end

    it "bills a dropped stream through its last checkpoint" do
      after_checkpoint = checkpoint_events[1].deep_dup
      after_checkpoint["candidates"][0].delete("continuationToken")
      after_checkpoint["usageMetadata"]["candidatesTokenCount"] = 40_000
      dropped = stream_hop1.first(2) + checkpoint_events.first(2) + [after_checkpoint, :drop]
      stream_replies.push(dropped, stream_hop1, stream_hop2)
      model_completion = stream_chat

      checkpoint_2 = checkpoint_events[1]["usageMetadata"]
      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[1]).not_to have_key("continuationToken")
      expect(model_completion.prompt_tokens).to eq(checkpoint_2["promptTokenCount"] + 69_645 + 135_181)
      expect(model_completion.completion_tokens).to eq(checkpoint_2["candidatesTokenCount"] + 65_536 + 3_835)
      expect(model_completion.raw_response).to eq((text_of(stream_hop1) + text_of(stream_hop2)).strip)
    end

    it "saves the snapshot when drops exhaust the retries" do
      hop2_checkpoint = stream_hop2.first
      stream_replies.push(stream_hop1, [hop2_checkpoint, :drop], [hop2_checkpoint, :drop], [hop2_checkpoint, :drop])

      expect { stream_chat }.to raise_error(Faraday::ConnectionFailed)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq(text_of(stream_hop1).strip)
      expect(model_completion.long_decode_hops).to eq(1)
      expect(model_completion.prompt_tokens).to eq(69_645 + (3 * 135_181))
      expect(model_completion.completion_tokens).to eq(65_536 + (3 * 3_835))
    end

    it "rolls back to the kept hop when an exception outside StandardError ends a later hop" do
      stub_const("StreamAborted", Class.new(Exception))
      stream_replies.push(stream_hop1, [stream_hop2.first, StreamAborted])

      expect { stream_chat }.to raise_error(StreamAborted)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion.raw_response).to eq(text_of(stream_hop1).strip)
      expect(model_completion.long_decode_hops).to eq(1)
    end

    it "saves billed usage when hop 1 drops before a checkpoint on every attempt" do
      early = stream_hop1.first(2) + [:drop]
      stream_replies.push(early, early, early)

      expect { stream_chat }.to raise_error(Faraday::ConnectionFailed)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.request_settings).to eq({ "long_decode" => true })
      expect(model_completion.raw_response).to be_blank
      expect(model_completion.prompt_tokens.to_i).to eq(0)
      expect(model_completion.completion_tokens.to_i).to eq(0)
      expect(model_completion.prompt_token_cost).to be_nil
      expect(model_completion.output_token_cost).to be_nil
      expect(model_completion.total_cost).to be_nil
      expect(Raif::InferenceCostEvent.find_by(original_model_completion_id: model_completion.id)&.total_cost.to_f).to eq(0)
    end

    it "retries a continuation stream that closes without its final event" do
      partial = stream_hop2.first.deep_dup
      partial["candidates"][0].delete("continuationToken")
      stream_replies.push(stream_hop1, [partial], stream_hop2)
      model_completion = stream_chat

      expect(sent_bodies.size).to eq(3)
      expect(sent_bodies[2]["continuationToken"]).to eq("TOKEN_HOP_1")
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.raw_response).to eq((text_of(stream_hop1) + text_of(stream_hop2)).strip)
      expect(model_completion.prompt_tokens).to eq(69_645 + 135_181)
      expect(model_completion.completion_tokens).to eq(65_536 + 3_835)
    end

    it "merges citations from every streamed hop" do
      shared = { "web" => { "uri" => "https://example.com/shared", "title" => "Shared" } }
      first = { "web" => { "uri" => "https://example.com/first", "title" => "First" } }
      second = { "web" => { "uri" => "https://example.com/second", "title" => "Second" } }
      hop1 = stream_hop1.deep_dup
      hop2 = stream_hop2.deep_dup
      hop1.last["candidates"][0]["groundingMetadata"] = { "groundingChunks" => [shared, first] }
      hop2.last["candidates"][0]["groundingMetadata"] = { "groundingChunks" => [shared, second] }
      stream_replies.push(hop1, hop2)
      model_completion = stream_chat

      expect(sent_bodies.size).to eq(2)
      expect(model_completion.citations.map { |citation| citation["url"] })
        .to eq(%w[https://example.com/shared https://example.com/first https://example.com/second])
    end

    it "fails on the first attempt when the prompt is blocked" do
      blocked = { "promptFeedback" => { "blockReason" => "OTHER" }, "usageMetadata" => { "promptTokenCount" => 10, "totalTokenCount" => 10 } }
      stream_replies.push([blocked])

      expect { stream_chat }.to raise_error(Raif::Errors::RefusalError, /prompt blocked: OTHER/)

      model_completion = Raif::ModelCompletion.last
      expect(sent_bodies.size).to eq(1)
      expect(model_completion.retry_count).to eq(0)
      expect(model_completion.failure_error).to eq("Raif::Errors::RefusalError")
    end

    it "bills a finished hop in full when the streaming block raises on its final event" do
      # No checkpoint before the final event, and the final event carries text, so the block runs on it.
      hop2 = stream_hop2.deep_dup
      hop2.first["candidates"][0].delete("continuationToken")
      hop2.last["candidates"][0]["content"]["parts"][0]["text"] = "."
      stream_replies.push(stream_hop1, hop2)

      expect do
        llm.chat(messages: messages, long_decode: true, max_completion_tokens: 76_000) do |_mc, _delta, event|
          raise ArgumentError, "host callback failed" if event.dig("candidates", 0, "finishReason") == "STOP"
        end
      end.to raise_error(ArgumentError)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.prompt_tokens).to eq(69_645 + 135_181)
      expect(model_completion.completion_tokens).to eq(65_536 + 3_835)
    end
  end

  describe "through a task" do
    let(:creator) { FB.create(:raif_test_user) }
    let(:task_class) do
      Class.new(Raif::Task) do
        def self.name = "Raif::TestLongDecodeTruncationTask"

        llm_response_format :text
        llm_max_completion_tokens 40_000
        llm_long_decode true
        llm_fail_on_truncation true

        def build_prompt = "Write a long answer"
      end
    end

    before { allow(Raif).to receive(:llm).and_call_original }

    it "shows earlier hops while streaming" do
      allow(Raif).to receive(:llm).with(:google_gemini_4_carbon).and_return(llm)
      stream_replies.push(
        File.read(fixture_dir.join("streaming_hop1.sse")).split("\r\n\r\n").map { |e| JSON.parse(e.delete_prefix("data: ")) },
        File.read(fixture_dir.join("streaming_hop2.sse")).split("\r\n\r\n").map { |e| JSON.parse(e.delete_prefix("data: ")) }
      )
      seen_during_hop2 = nil

      task_class.run(creator: creator, llm_model_key: "google_gemini_4_carbon") do |model_completion, delta, _event|
        seen_during_hop2 ||= model_completion.source.reload.raw_response if delta.include?("5481")
      end

      expect(sent_bodies.size).to eq(2)
      expect(seen_during_hop2).to start_with("0001 harbor spruce ember pebble birch meadow")
      expect(seen_during_hop2).to include("5480 kestrel valley harbor spruce ember pebble\n5481")
    end

    it "fails on truncation after a continuation when the task asks" do
      allow(Raif).to receive(:llm).with(:google_gemini_4_carbon).and_return(llm)
      replies.push(hop1, response(parts: [{ "text" => " more" }], finish: "MAX_TOKENS"))

      task = task_class.run(creator: creator, llm_model_key: "google_gemini_4_carbon")

      expect(sent_bodies.size).to eq(2)
      expect(task).to be_failed
      expect(task.raif_model_completion).to be_truncated
    end

    it "keeps a failed task's response in step with its rolled-back completion when not streaming" do
      allow(Raif).to receive(:llm).with(:google_gemini_4_carbon).and_return(llm)
      replies.push(hop1, 500, 500, 500)

      task = task_class.run(creator: creator, llm_model_key: "google_gemini_4_carbon")

      expect(task).to be_failed
      expect(task.reload.raw_response).to eq(Raif::ModelCompletion.last.raw_response)
      expect(task.raw_response).to eq(hop1_text)
    end

    it "shows a failed re-run's rolled-back text, not an earlier run's response" do
      allow(Raif).to receive(:llm).with(:google_gemini_4_carbon).and_return(llm)
      replies.push(hop1, hop2)
      task = task_class.run(creator: creator, llm_model_key: "google_gemini_4_carbon")
      expect(task).to be_completed

      replies.push(response(parts: [{ "text" => "re-run text" }], finish: "CONTINUATION", token: "TOKEN_RERUN"), 500, 500, 500)

      expect { task.re_run }.to raise_error(Faraday::ServerError)
      expect(task.reload.raw_response).to eq("re-run text")
    end

    it "keeps a failed task's response in step with its rolled-back completion when streaming" do
      allow(Raif).to receive(:llm).with(:google_gemini_4_carbon).and_return(llm)
      events = ->(name) { File.read(fixture_dir.join(name)).split("\r\n\r\n").map { |e| JSON.parse(e.delete_prefix("data: ")) } }
      partial = events.call("streaming_hop2.sse").first.deep_dup
      partial["candidates"][0].delete("continuationToken")
      stream_replies.push(events.call("streaming_hop1.sse"), [partial, :drop], [partial, :drop], [partial, :drop])

      task = task_class.run(creator: creator, llm_model_key: "google_gemini_4_carbon") { |*| nil }

      expect(task).to be_failed
      expect(task.reload.raw_response).to eq(Raif::ModelCompletion.last.raw_response)
      expect(task.raw_response).not_to include(partial.dig("candidates", 0, "content", "parts", 0, "text"))
    end
  end
end
