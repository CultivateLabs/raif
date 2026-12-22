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

  # One sequence that tells the save rule apart from either of its conditions
  # alone: the clock reading before each text chunk, and the chunks. The
  # interval is 1 second and the growth ratio 0.5.
  #   t=0.0  20 chars  interval not yet passed: no write
  #   t=2.0  25 chars  interval passed, grown from 0: write (baseline 25)
  #   t=4.0  30 chars  interval passed, under 37.5: no write
  #   t=4.1  35 chars  interval passed, under 37.5: no write
  #   t=4.2  40 chars  interval passed, at least 37.5: write (baseline 40)
  #   t=4.3  80 chars  grown, interval not passed: no write
  #   finish 80 chars  terminal: write
  let(:gate_chunks) { ["x" * 20, "x" * 5, "x" * 5, "x" * 5, "x" * 5, "x" * 40] }
  let(:gate_times) { [0.0, 2.0, 4.0, 4.1, 4.2, 4.3] }
  let(:gate_writes) { [25, 40, 80] }

  def clock_advancer(times)
    upcoming = times.drop(1)
    stream_clock[0] = times.first
    -> { stream_clock[0] = upcoming.shift || stream_clock[0] }
  end

  def stub_save_policy(interval: 1.0, ratio: 0.5)
    allow(Raif.config).to receive(:streaming_update_save_interval).and_return(interval)
    allow(Raif.config).to receive(:streaming_update_save_growth_ratio).and_return(ratio)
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

    it "bounds saves by elapsed time rather than event count" do
      chunks_for = ->(count){ Array.new(count) { |i| format("%010d", i) } }

      writes_for_many_events = run_interval_stream(10, chunks: chunks_for.call(1_000), step: 0.1)
      writes_for_fewer_events = run_interval_stream(10, chunks: chunks_for.call(100), step: 1.0)
      writes_for_long_interval = run_interval_stream(100, chunks: chunks_for.call(1_000), step: 0.1)

      expect(writes_for_many_events).to be <= writes_for_fewer_events + 2
      expect(writes_for_many_events).to be < 40
      expect(writes_for_long_interval).to be < writes_for_many_events
      expect(writes_for_long_interval).to be < 10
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

    def stub_bedrock_stream(events, error_after: nil, advance: nil)
      allow(bedrock_client).to receive(:converse_stream) do |_params, &setup|
        handlers = {}
        stream = double("stream")
        allow(stream).to receive(:on_error_event)
        allow(stream).to receive(:on_event) { |&handler| handlers[:event] = handler }
        setup.call(stream)
        events.each do |event|
          handlers[:event].call(event)
          advance&.call if event.is_a?(Aws::BedrockRuntime::Types::ContentBlockDeltaEvent)
        end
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

    it "writes mid-stream only when the interval has passed and the text has grown, like the SSE handler" do
      stub_save_policy
      stub_bedrock_stream(bedrock_events(gate_chunks), advance: clock_advancer(gate_times))

      lengths = model_completion_raw_response_writes do
        bedrock_llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end

      expect(lengths).to eq(gate_writes)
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

  describe "growth-gated saves (SSE handler)" do
    def chat_returning_from_first_block_call
      llm.chat(messages: [{ role: "user", content: "Hello" }]) { |mc, _delta, _event| return mc }
    end

    it "writes mid-stream only when the interval has passed and the text has grown" do
      stub_save_policy
      stub_open_router_stream(open_router_events(gate_chunks), advance: clock_advancer(gate_times))

      lengths = model_completion_raw_response_writes do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end

      expect(lengths).to eq(gate_writes)
    end

    it "keeps the raw_response bytes written within 4 times the final length" do
      stub_save_policy
      allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(25)
      chunks = Array.new(1_065) { "y" * 25 } << "z"
      stream_clock[0] = 0.0
      stub_open_router_stream(open_router_events(chunks), advance: -> { stream_clock[0] += 2.0 })

      lengths = model_completion_raw_response_writes do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end

      final_length = chunks.sum(&:length)
      mid_stream = lengths[0...-1]
      expect(lengths.last).to eq(final_length)
      expect(mid_stream.size).to be <= (Math.log(final_length.to_f / mid_stream.first) / Math.log(1.5)).floor + 1
      expect(lengths.sum).to be <= (4 * final_length) + 25
    end

    it "writes once per elapsed interval, plus the final state, when the growth ratio is 0" do
      stub_save_policy(ratio: 0)
      chunks = Array.new(100) { "w" * 10 }
      stream_clock[0] = 0.0
      stub_open_router_stream(open_router_events(chunks), advance: -> { stream_clock[0] += 0.5 })

      lengths = model_completion_raw_response_writes do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end

      # Chunks arrive at t = 0, 0.5, ... 49.5; the interval passes at t = 1 through 49.
      expect(lengths.size).to eq(49 + 1)
      expect(lengths.last).to eq(1_000)
    end

    it "re-raises an exception outside StandardError when the final write also fails" do
      stub_const("StreamAborted", Class.new(Exception))
      stub_save_policy(interval: 60)
      stubs = Faraday::Adapter::Test::Stubs.new
      stubs.post("chat/completions") do |env|
        sse = "data: #{content_events(["partial"]).first.to_json}\r\n\r\n"
        env.request.on_data.call(sse, sse.bytesize, env)
        allow_any_instance_of(Raif::ModelCompletion).to receive(:update!).and_raise(ActiveRecord::ConnectionNotEstablished)
        raise StreamAborted
      end
      allow(llm).to receive(:connection).and_return(Faraday.new { |builder| builder.adapter :test, stubs })
      allow(Raif.logger).to receive(:warn)

      expect do
        llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
      end.to raise_error(StreamAborted)
      expect(Raif.logger).to have_received(:warn).with(/could not persist final streaming state/).once
    end

    it "retries a stream that sends only [DONE] instead of keeping the failed attempt's text" do
      allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
      send_sse = ->(env, payload) do
        sse = "data: #{payload}\r\n\r\n"
        env.request.on_data.call(sse, sse.bytesize, env)
      end
      attempts = [
        ->(env) do
          send_sse.call(env, content_events(["partial"]).first.to_json)
          raise Faraday::TimeoutError, "timed out"
        end,
        ->(env) { send_sse.call(env, "[DONE]") },
        ->(env) do
          open_router_events(["fresh"]).each { |event| send_sse.call(env, event.to_json) }
          send_sse.call(env, "[DONE]")
        end
      ]
      stubs = Faraday::Adapter::Test::Stubs.new
      stubs.post("chat/completions") do |env|
        attempts.shift.call(env)
        [200, { "Content-Type" => "text/event-stream" }, ""]
      end
      allow(llm).to receive(:connection).and_return(Faraday.new { |builder| builder.adapter :test, stubs })

      model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }

      expect(attempts).to be_empty
      expect(model_completion.reload.raw_response).to eq("fresh")
    end

    it "writes the last state when the caller's block returns early" do
      stub_save_policy(interval: 60)
      stub_open_router_stream(content_events(["first", "second"]), include_done: false)

      chat_returning_from_first_block_call

      model_completion = Raif::ModelCompletion.last
      expect(model_completion.raw_response).to eq("first")
      expect(model_completion).not_to be_completed
    end
  end

  describe Raif::Llm::StreamingSaveState do
    before { stub_save_policy }

    it "does not write a response that has not grown past an empty baseline" do
      state = described_class.new
      stream_clock[0] += 5

      expect(state.save_due?(0)).to be(false)
      expect(state.save_due?(1)).to be(true)
    end

    it "counts a retried stream's growth from zero, not from the failed attempt's text" do
      model_completion = Raif::ModelCompletion.new(raw_response: "x" * 1_000)
      state = llm.send(:build_streaming_save_state, model_completion)
      stream_clock[0] += 5

      expect(state.save_due?(10)).to be(true)
    end

    it "counts a long decode hop's growth from the kept hops on the row" do
      google_llm = Raif.llm(:google_gemini_4_carbon)
      model_completion = Raif::ModelCompletion.new(raw_response: "x" * 1_000)
      model_completion.long_decode_state = Raif::Concerns::Llms::Google::LongDecodeState.new
      state = google_llm.send(:build_streaming_save_state, model_completion)
      stream_clock[0] += 5

      expect(state.save_due?(1_499)).to be(false)
      expect(state.save_due?(1_500)).to be(true)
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

    let(:mistral_response) do
      {
        "conversation_id" => "conv_1",
        "outputs" => [{ "type" => "message.output", "role" => "assistant", "content" => "Hello" }],
        "usage" => { "prompt_tokens" => 3, "completion_tokens" => 2, "total_tokens" => 5 }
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
        [Raif.llm(:mistral_large_4), mistral_response]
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
