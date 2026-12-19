# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Streaming model completion save throttling" do
  let(:llm) { Raif.llm(:open_router_llama_3_1_8b_instruct) }
  let(:stream_clock) { [100.0] }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled) { true }
    allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(5)
    allow_any_instance_of(Raif::Llm::StreamingSaveState).to receive(:clock) { stream_clock[0] }
  end

  def content_events(chunks)
    chunks.map do |content|
      { "id" => "gen-stream", "choices" => [{ "index" => 0, "delta" => { "content" => content } }] }
    end
  end

  def open_router_events(chunks, finish_reason: "stop", usage: { "prompt_tokens" => 7, "completion_tokens" => 11, "total_tokens" => 18 })
    events = content_events(chunks)
    final = { "id" => "gen-stream", "choices" => [{ "index" => 0, "delta" => {}, "finish_reason" => finish_reason }] }
    final["usage"] = usage if usage
    events << final
  end

  def stub_open_router_stream(events, include_done: true, advance: nil, error_after: nil)
    stubs = Faraday::Adapter::Test::Stubs.new
    stubs.post("chat/completions") do |env|
      events.each do |event|
        sse = "data: #{event.to_json}\r\n\r\n"
        env.request.on_data.call(sse, sse.bytesize, env)
        advance&.call
      end
      if include_done && error_after.nil?
        sse = "data: [DONE]\r\n\r\n"
        env.request.on_data.call(sse, sse.bytesize, env)
      end
      raise RuntimeError, "stream dropped" if error_after == :after_events

      [200, { "Content-Type" => "text/event-stream" }, ""]
    end
    connection = Faraday.new do |builder|
      builder.adapter :test, stubs
      builder.request :json
      builder.response :json
      builder.response :raise_error
    end
    allow(llm).to receive(:connection).and_return(connection)
  end

  def run_interval_stream(interval, chunks:, step:)
    stream_clock[0] = 0.0
    allow(Raif.config).to receive(:streaming_update_save_interval).and_return(interval)
    stub_open_router_stream(
      open_router_events(chunks),
      advance: -> { stream_clock[0] += step }
    )
    count_model_completion_writes do
      llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
    end
  end

  describe "base streaming handler (OpenRouter)" do
    it "applies every chunk in memory but saves far fewer times than events" do
      chunks = Array.new(1_000) { |i| format("%010d", i) }
      full_text = chunks.join
      allow(Raif.config).to receive(:streaming_update_save_interval).and_return(60)
      stub_open_router_stream(open_router_events(chunks))
      deltas = []
      last_in_memory_raw_response = nil
      model_completion = nil

      writes = count_model_completion_writes do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }]) do |mc, delta, _event|
          deltas << delta
          last_in_memory_raw_response = mc.raw_response
        end
      end

      expect(writes).to be < 10
      expect(deltas.length).to eq(1_000)
      expect(deltas.join).to eq(full_text)
      expect(last_in_memory_raw_response).to eq(full_text)

      model_completion.reload
      expect(model_completion.raw_response).to eq(full_text)
      expect(model_completion.response_array).to eq([{
        "index" => 0,
        "message" => { "role" => "assistant", "content" => full_text },
        "finish_reason" => "stop"
      }])
      expect(model_completion.response_finish_reason).to eq("stop")
      expect(model_completion.prompt_tokens).to eq(7)
      expect(model_completion.completion_tokens).to eq(11)
      expect(model_completion.total_tokens).to eq(18)
      expect(model_completion).to be_completed
    end

    it "bounds saves by elapsed time and response growth rather than event count" do
      chunks_for = ->(count){ Array.new(count) { |i| format("%010d", i) } }

      writes_for_many_events = run_interval_stream(10, chunks: chunks_for.call(1_000), step: 0.1)
      writes_for_fewer_events = run_interval_stream(10, chunks: chunks_for.call(100), step: 1.0)
      writes_for_long_interval = run_interval_stream(100, chunks: chunks_for.call(1_000), step: 0.1)

      expect(writes_for_many_events).to be <= writes_for_fewer_events + 2
      expect(writes_for_many_events).to be < 40
      expect(writes_for_long_interval).to be < writes_for_many_events
      expect(writes_for_long_interval).to be < 10
    end

    it "keeps saves bounded when the time interval has elapsed on every event" do
      chunks = Array.new(1_000) { |i| format("%010d", i) }
      stream_clock[0] = 0.0
      allow(Raif.config).to receive(:streaming_update_save_interval).and_return(1)
      stub_open_router_stream(
        open_router_events(chunks),
        advance: -> { stream_clock[0] += 10.0 }
      )

      writes = count_model_completion_writes do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end

      expect(writes).to be < 30
      expect(writes).to be < 1_000 / 20
    end

    it "requires proportional growth since the last save alongside the time interval" do
      state = Raif::Llm::StreamingSaveState.new
      stream_clock[0] = 100.0
      allow(Raif.config).to receive(:streaming_update_save_interval).and_return(1)

      state.pending!
      expect(state.save_due?(1_000)).to be(true)
      state.saved!(1_000)

      stream_clock[0] = 100.5
      expect(state.save_due?(5_000)).to be(false)

      stream_clock[0] = 101.0
      expect(state.save_due?(1_499)).to be(false)
      expect(state.save_due?(1_500)).to be(true)
    end

    it "persists the final open_router streaming state on a blank/[DONE] event even below the chunk threshold" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_open_router_stream(content_events(["tail"]), include_done: true)
      deltas = []

      model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, delta, _event| deltas << delta }

      expect(deltas).to be_empty
      expect(model_completion.reload.raw_response).to eq("tail")
    end

    it "persists the final state when the stream ends without a terminal event" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_open_router_stream(content_events(["orphan"]), include_done: false)
      deltas = []

      model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, delta, _event| deltas << delta }

      expect(deltas).to be_empty
      expect(model_completion.reload.raw_response).to eq("orphan")
    end

    it "persists the final state on a streamed refusal" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_open_router_stream(open_router_events(["partial refusal"], finish_reason: "content_filter"), include_done: false)

      expect do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end.to raise_error(Raif::Errors::RefusalError)

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq("partial refusal")
      expect(model_completion.response_finish_reason).to eq("content_filter")
    end

    it "persists the last partial state when the stream raises" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_open_router_stream(content_events(["before error"]), include_done: false, error_after: :after_events)

      expect do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end.to raise_error(RuntimeError, "stream dropped")

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq("before error")
    end
  end

  describe "Bedrock streaming handler" do
    let(:bedrock_llm) { Raif.llm(:bedrock_claude_5_sonnet) }
    let(:bedrock_client) { instance_double(Aws::BedrockRuntime::Client) }

    before do
      allow(Raif.config).to receive(:bedrock_models_enabled).and_return(true)
      allow(bedrock_llm).to receive(:bedrock_client).and_return(bedrock_client)
    end

    def bedrock_events(chunks, finish_reason: "end_turn", usage: true)
      types = Aws::BedrockRuntime::Types
      events = [types::MessageStartEvent.new(role: "assistant", event_type: :message_start)]
      chunks.each do |text|
        events << types::ContentBlockDeltaEvent.new(
          content_block_index: 0,
          delta: types::ContentBlockDelta::Text.new(text: text),
          event_type: :content_block_delta
        )
      end
      if finish_reason
        events << types::MessageStopEvent.new(stop_reason: finish_reason, event_type: :message_stop)
      end
      if usage
        events << types::ConverseStreamMetadataEvent.new(
          usage: types::TokenUsage.new(input_tokens: 8, output_tokens: 12, total_tokens: 20),
          event_type: :metadata
        )
      end
      events
    end

    def stub_bedrock_stream(events, error_after: nil)
      allow(bedrock_client).to receive(:converse_stream) do |_params, &setup|
        handlers = {}
        stream = double("stream")
        allow(stream).to receive(:on_error_event)
        allow(stream).to receive(:on_event) { |&handler| handlers[:event] = handler }
        setup.call(stream)
        events.each { |event| handlers[:event].call(event) }
        raise RuntimeError, "stream dropped" if error_after == :after_events
      end
    end

    it "applies every chunk in memory but saves far fewer times than events" do
      chunks = Array.new(1_000) { |i| format("%010d", i) }
      full_text = chunks.join
      allow(Raif.config).to receive(:streaming_update_save_interval).and_return(60)
      stub_bedrock_stream(bedrock_events(chunks))
      deltas = []
      model_completion = nil

      writes = count_model_completion_writes do
        model_completion = bedrock_llm.chat(messages: [{ role: "user", content: "Hello" }]) do |_mc, delta, _event|
          deltas << delta
        end
      end

      expect(writes).to be < 10
      expect(deltas.length).to eq(1_000)
      expect(deltas.join).to eq(full_text)

      model_completion.reload
      expect(model_completion.raw_response).to eq(full_text)
      expect(model_completion.response_array).to eq([{ "text" => full_text }])
      expect(model_completion.response_finish_reason).to eq("end_turn")
      expect(model_completion.prompt_tokens).to eq(8)
      expect(model_completion.completion_tokens).to eq(12)
      expect(model_completion.total_tokens).to eq(20)
      expect(model_completion).to be_completed
    end

    it "persists the final state when the Bedrock stream ends without a finish reason" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_bedrock_stream(bedrock_events(["bedrock tail"], finish_reason: nil, usage: false))
      deltas = []

      model_completion = bedrock_llm.chat(messages: [{ role: "user", content: "Hello" }]) do |_mc, delta, _event|
        deltas << delta
      end

      expect(deltas).to be_empty
      expect(model_completion.reload.raw_response).to eq("bedrock tail")
    end

    it "persists the last partial state when the Bedrock stream raises" do
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(1_000)
      stub_bedrock_stream(bedrock_events(["partial bedrock"], finish_reason: nil, usage: false), error_after: :after_events)

      expect do
        bedrock_llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end.to raise_error(RuntimeError, "stream dropped")

      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq("partial bedrock")
    end
  end

  describe "update_model_completion persist keyword across providers" do
    let(:bedrock_response) do
      types = Aws::BedrockRuntime::Types
      types::ConverseResponse.new(
        output: types::ConverseOutput::Message.new(
          message: types::Message.new(
            role: "assistant",
            content: [types::ContentBlock::Text.new(text: "Hello")]
          )
        ),
        usage: types::TokenUsage.new(input_tokens: 3, output_tokens: 2, total_tokens: 5),
        stop_reason: "end_turn"
      )
    end

    let(:completions_response) do
      {
        "id" => "gen-1",
        "choices" => [{ "index" => 0, "message" => { "role" => "assistant", "content" => "Hello" }, "finish_reason" => "stop" }],
        "usage" => { "prompt_tokens" => 3, "completion_tokens" => 2, "total_tokens" => 5 }
      }
    end

    let(:responses_response) do
      {
        "id" => "resp_1",
        "status" => "completed",
        "output" => [{ "type" => "message", "content" => [{ "type" => "output_text", "text" => "Hello" }] }],
        "usage" => { "input_tokens" => 3, "output_tokens" => 2, "total_tokens" => 5 }
      }
    end

    it "assigns without writing when persist: false and saves immediately by default" do
      google_response = {
        "candidates" => [{ "content" => { "parts" => [{ "text" => "Hello" }] }, "finishReason" => "STOP" }],
        "usageMetadata" => { "promptTokenCount" => 3, "candidatesTokenCount" => 2, "totalTokenCount" => 5 }
      }
      anthropic_response = {
        "id" => "msg_1",
        "stop_reason" => "end_turn",
        "content" => [{ "type" => "text", "text" => "Hello" }],
        "usage" => { "input_tokens" => 3, "output_tokens" => 2 }
      }

      cases = [
        [Raif.llm(:anthropic_claude_5_5_opus), anthropic_response],
        [Raif.llm(:google_gemini_3_8_flash), google_response],
        [Raif.llm(:bedrock_claude_5_sonnet), bedrock_response],
        [Raif.llm(:open_router_llama_3_1_8b_instruct), completions_response],
        [Raif.llm(:x_ai_grok_4_3), completions_response],
        [Raif.llm(:open_ai_gpt_4o), completions_response],
        [Raif.llm(:open_ai_responses_gpt_4o), responses_response],
        [Raif.llm(:mistral_large_4), responses_response]
      ]

      cases.each do |provider_llm, response_json|
        model_completion = Raif::ModelCompletion.create!(
          llm_model_key: provider_llm.key.to_s,
          model_api_name: provider_llm.api_name,
          messages: []
        )

        writes = count_model_completion_writes do
          provider_llm.send(:update_model_completion, model_completion, response_json, persist: false)
        end
        expect(writes).to eq(0), "#{provider_llm.class} wrote with persist: false"
        expect(model_completion.raw_response).to eq("Hello"), "#{provider_llm.class} did not assign in memory"
        expect(model_completion.changed?).to be(true), "#{provider_llm.class} did not mark attributes dirty"
        expect(model_completion.reload.raw_response).to be_nil

        writes = count_model_completion_writes do
          provider_llm.send(:update_model_completion, model_completion, response_json)
        end
        expect(writes).to eq(1), "#{provider_llm.class} did not save by default"
        expect(model_completion.reload.raw_response).to eq("Hello")
      end
    end
  end
end
