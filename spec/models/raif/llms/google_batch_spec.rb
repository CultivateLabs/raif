# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Google, "batch inference" do
  let(:llm) { Raif.llm(:google_gemini_3_8_flash) }
  let(:creator) { FB.build(:raif_test_user) }
  let(:batch) do
    FB.create(
      :raif_model_completion_batch_google,
      llm_model_key: "google_gemini_3_8_flash",
      model_api_name: "gemini-3.8-flash"
    )
  end

  let(:base_url) { "https://generativelanguage.googleapis.com/v1beta" }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
  end

  describe ".supports_batch_inference?" do
    it "is true for the Google LLM class" do
      expect(Raif::Llms::Google.supports_batch_inference?).to be(true)
    end
  end

  describe "#batch_class" do
    it "returns Raif::ModelCompletionBatches::Google" do
      expect(llm.batch_class).to eq(Raif::ModelCompletionBatches::Google)
    end
  end

  describe "#create_batch" do
    it "creates a persisted batch on the right STI subclass with the LLM's key and api_name pre-populated" do
      batch = llm.create_batch(
        completion_handler_class_name: "MyHandler",
        metadata: { "campaign_id" => 42 }
      )

      expect(batch).to be_a(Raif::ModelCompletionBatches::Google)
      expect(batch).to be_persisted
      expect(batch.llm_model_key).to eq(llm.key.to_s)
      expect(batch.model_api_name).to eq(llm.api_name)
      expect(batch.completion_handler_class_name).to eq("MyHandler")
      expect(batch.metadata).to eq("campaign_id" => 42)
      expect(batch.status).to eq("pending")
    end
  end

  describe "#submit_batch!" do
    let!(:task1) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "task_1",
        creator: creator,
        llm_model_key: "google_gemini_3_8_flash"
      )
    end

    let!(:task2) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "task_2",
        creator: creator,
        llm_model_key: "google_gemini_3_8_flash"
      )
    end

    let(:create_endpoint) { "#{base_url}/models/gemini-3.8-flash:batchGenerateContent" }

    it "POSTs to :batchGenerateContent with one inlined request per child completion, each tagged with its batch_custom_id" do
      stub = stub_request(:post, create_endpoint)
        .with(headers: { "x-goog-api-key" => Raif.config.google_api_key })
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            name: "batches/op_abc123",
            metadata: { state: "JOB_STATE_PENDING", batchStats: { submittedRequestCount: 2 } },
            done: false
          }.to_json
        )

      llm.submit_batch!(batch)

      expect(stub).to have_been_requested

      sent_body = nil
      WebMock::RequestRegistry.instance.requested_signatures.hash.each_key do |sig|
        next unless sig.uri.to_s.include?(":batchGenerateContent") && sig.method == :post

        sent_body = JSON.parse(sig.body)
      end

      expect(sent_body).to be_present
      requests = sent_body.dig("batch", "input_config", "requests", "requests")
      expect(requests.length).to eq(2)
      expect(requests.map { |r| r.dig("metadata", "key") }).to contain_exactly("task_1", "task_2")

      first = requests.first
      expect(first["request"]).to include("contents")
      expect(first["request"]["contents"]).to be_an(Array)
      expect(first["request"]["system_instruction"]["parts"].first["text"]).to include("You are also good at telling jokes.")

      batch.reload
      expect(batch.provider_batch_id).to eq("op_abc123")
      expect(batch.operation_name).to eq("batches/op_abc123")
      expect(batch.status).to eq("in_progress")
      expect(batch.submitted_at).to be_present
      expect(batch.started_at).to be_present
      expect(batch.request_counts).to eq("submittedRequestCount" => 2)

      [task1, task2].each do |t|
        expect(t.raif_model_completion.reload.started_at).to be_present
      end
    end

    context "on a model that claims temperature" do
      let(:llm) { Raif.llm(:google_gemini_3_1_pro) }
      let(:batch) do
        FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_3_1_pro", model_api_name: llm.api_name)
      end
      let!(:task1) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_1", creator: creator, llm_model_key: "google_gemini_3_1_pro")
      end
      let!(:task2) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_2", creator: creator, llm_model_key: "google_gemini_3_1_pro")
      end

      it "leaves the temperature out for a completion that has none, and sends an explicit 0.0" do
        task1.raif_model_completion.update_column(:temperature, nil)
        task2.raif_model_completion.update_column(:temperature, 0.0)

        sent_body = nil
        stub_request(:post, "#{base_url}/models/#{llm.api_name}:batchGenerateContent").to_return do |request|
          sent_body = JSON.parse(request.body)
          {
            status: 200,
            headers: { "Content-Type" => "application/json" },
            body: { name: "batches/op_temp", metadata: { state: "JOB_STATE_PENDING" }, done: false }.to_json
          }
        end

        llm.submit_batch!(batch)

        temperatures = sent_body.dig("batch", "input_config", "requests", "requests").to_h do |r|
          [r.dig("metadata", "key"), r.dig("request", "generationConfig").fetch("temperature", :omitted)]
        end
        expect(temperatures).to eq("task_1" => :omitted, "task_2" => 0.0)
        expect(task1.raif_model_completion.reload.temperature).to be_nil
      end
    end

    context "on a model that does not claim temperature" do
      let(:llm) { Raif.llm(:google_gemini_4_hydrogen) }
      let(:batch) do
        FB.create(
          :raif_model_completion_batch_google,
          llm_model_key: "google_gemini_4_hydrogen",
          model_api_name: "gemini-4-hydrogen"
        )
      end
      let!(:task1) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_1", creator: creator, llm_model_key: "google_gemini_4_hydrogen")
      end
      let!(:task2) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_2", creator: creator, llm_model_key: "google_gemini_4_hydrogen")
      end

      it "neither sends nor saves a temperature, including on a completion saved with one before this was fixed" do
        expect(task1.raif_model_completion.reload.temperature).to be_nil
        task2.raif_model_completion.update_column(:temperature, 0.7)

        sent_body = nil
        stub_request(:post, "#{base_url}/models/gemini-4-hydrogen:batchGenerateContent").to_return do |request|
          sent_body = JSON.parse(request.body)
          {
            status: 200,
            headers: { "Content-Type" => "application/json" },
            body: { name: "batches/op_hydrogen", metadata: { state: "JOB_STATE_PENDING" }, done: false }.to_json
          }
        end

        llm.submit_batch!(batch)

        configs = sent_body.dig("batch", "input_config", "requests", "requests").map { |r| r.dig("request", "generationConfig") }
        expect(configs.length).to eq(2)
        configs.each do |config|
          expect(config).not_to have_key("temperature")
          expect(config["maxOutputTokens"]).to eq(32_768)
        end

        [task1, task2].each do |t|
          expect(t.raif_model_completion.reload.temperature).to be_nil
        end
      end
    end

    context "with reasoning effort" do
      let(:llm) { Raif.llm(:google_gemini_4_carbon) }
      let(:batch) do
        FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon", model_api_name: "gemini-4-carbon")
      end
      let!(:task1) { nil }
      let!(:task2) { nil }

      def submitted_thinking_configs
        sent_body = nil
        stub_request(:post, "#{base_url}/models/gemini-4-carbon:batchGenerateContent").to_return do |request|
          sent_body = JSON.parse(request.body)
          {
            status: 200,
            headers: { "Content-Type" => "application/json" },
            body: { name: "batches/op_carbon", metadata: { state: "JOB_STATE_PENDING" }, done: false }.to_json
          }
        end

        llm.submit_batch!(batch)
        sent_body.dig("batch", "input_config", "requests", "requests").map { |r| r.dig("request", "generationConfig", "thinkingConfig") }
      end

      def build_task(custom_id)
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: custom_id, creator: creator, llm_model_key: "google_gemini_4_carbon")
      end

      it "sends the host default resolved at prepare, and a refreshed level after refresh" do
        allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })
        kept = build_task("kept")
        refreshed = build_task("refreshed")

        allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :high })
        refreshed.refresh_pending_model_completion!(refreshed.raif_model_completion)

        expect(kept.raif_model_completion.reload.reasoning_effort).to eq(:low)
        expect(submitted_thinking_configs).to contain_exactly({ "thinkingLevel" => "LOW" }, { "thinkingLevel" => "HIGH" })
      end

      it "sends no thinkingConfig for a completion prepared without a level, even after a host default is added" do
        build_task("unset")
        allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })

        expect(submitted_thinking_configs).to eq([nil])
      end
    end

    it "tolerates a top-level state field (in case the API returns the un-wrapped shape)" do
      stub_request(:post, create_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_top_level",
          state: "JOB_STATE_PENDING",
          done: false
        }.to_json
      )

      llm.submit_batch!(batch)

      expect(batch.reload.provider_batch_id).to eq("op_top_level")
      expect(batch.status).to eq("in_progress")
    end

    it "falls back to status: submitted when the response has no recognizable state field" do
      stub_request(:post, create_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { name: "batches/op_no_state" }.to_json
      )

      llm.submit_batch!(batch)
      expect(batch.reload.status).to eq("submitted")
    end

    it "raises if a child completion has a blank batch_custom_id" do
      bad = batch.raif_model_completions.first
      bad.update_columns(batch_custom_id: nil)

      stub_request(:post, create_endpoint).to_return(status: 200, body: "{}")

      expect { llm.submit_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError)
    end

    it "raises (without making a network call) if the batch was already submitted" do
      batch.update!(status: "submitted", provider_batch_id: "op_already", submitted_at: 1.minute.ago)
      stub = stub_request(:post, create_endpoint)

      expect { llm.submit_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /not submittable/)
      expect(stub).not_to have_been_requested
    end

    it "raises (without making a network call) if the encoded body would exceed the 20MB inline limit" do
      stub = stub_request(:post, create_endpoint)

      stub_const("Raif::Concerns::Llms::Google::BatchInference::INLINE_BATCH_MAX_BYTES", 50)

      expect { llm.submit_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /inline batch limit/)
      expect(stub).not_to have_been_requested
    end
  end

  describe "#fetch_batch_status!" do
    let!(:running_batch) do
      FB.create(
        :raif_model_completion_batch_google,
        provider_batch_id: "op_def456",
        provider_response: { "operation_name" => "batches/op_def456" },
        status: "submitted",
        submitted_at: 1.minute.ago,
        started_at: 1.minute.ago
      )
    end

    let(:status_endpoint) { "#{base_url}/batches/op_def456" }

    it "maps JOB_STATE_RUNNING to in_progress and JOB_STATE_SUCCEEDED to ended, recording ended_at and caching the response payload" do
      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "JOB_STATE_RUNNING", batchStats: { processingRequestCount: 1 } },
          done: false
        }.to_json
      )

      expect(llm.fetch_batch_status!(running_batch)).to eq("in_progress")
      reloaded = running_batch.reload
      expect(reloaded.status).to eq("in_progress")
      expect(reloaded.ended_at).to be_nil
      expect(reloaded.request_counts).to eq("processingRequestCount" => 1)

      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "JOB_STATE_SUCCEEDED" },
          done: true,
          response: {
            inlinedResponses: {
              inlinedResponses: [
                { metadata: { key: "x" }, response: { candidates: [], usageMetadata: {} } }
              ]
            }
          }
        }.to_json
      )

      expect(llm.fetch_batch_status!(running_batch)).to eq("ended")
      reloaded = running_batch.reload
      expect(reloaded.status).to eq("ended")
      expect(reloaded.ended_at).to be_present
      expect(reloaded.latest_response_payload).to be_present
      expect(reloaded.latest_response_payload.dig("inlinedResponses", "inlinedResponses").length).to eq(1)
    end

    it "maps the BATCH_STATE_* prefix the same way (the live generativelanguage.googleapis.com endpoint uses BATCH_STATE_*, not JOB_STATE_*)" do
      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "BATCH_STATE_PENDING" },
          done: false
        }.to_json
      )

      # Build the LLM first: if its key is deprecated, the first build in a process warns once.
      llm
      expect(Raif.logger).not_to receive(:warn)
      expect(llm.fetch_batch_status!(running_batch)).to eq("in_progress")

      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "BATCH_STATE_SUCCEEDED" },
          done: true,
          response: { inlinedResponses: { inlinedResponses: [] } }
        }.to_json
      )

      expect(llm.fetch_batch_status!(running_batch)).to eq("ended")
    end

    it "logs a warning for an unknown state and treats it as in_progress" do
      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "JOB_STATE_PARTIALLY_BAKED" },
          done: false
        }.to_json
      )

      # The LLM key is deprecated, so Raif.llm can log its own warning first.
      allow(Raif.logger).to receive(:warn)
      expect(llm.fetch_batch_status!(running_batch)).to eq("in_progress")
      expect(Raif.logger).to have_received(:warn).with(a_string_matching(/unknown Gemini batch state "JOB_STATE_PARTIALLY_BAKED"/))
    end

    it "leaves an already-terminal batch alone even if the provider reports a non-terminal state (race guard)" do
      running_batch.update!(status: "failed", failed_at: Time.current, failure_reason: "max_age exceeded")

      stub_request(:get, status_endpoint).to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          name: "batches/op_def456",
          metadata: { state: "JOB_STATE_RUNNING" },
          done: false
        }.to_json
      )

      expect(llm.fetch_batch_status!(running_batch)).to eq("failed")
      expect(running_batch.reload.status).to eq("failed")
    end
  end

  describe "#cancel_batch!" do
    let!(:running_batch) do
      FB.create(
        :raif_model_completion_batch_google,
        provider_batch_id: "op_cancel",
        provider_response: { "operation_name" => "batches/op_cancel" },
        status: "in_progress",
        submitted_at: 1.minute.ago,
        started_at: 1.minute.ago
      )
    end

    it "POSTs to {operation_name}:cancel and marks the batch in_progress while waiting for the next poll to confirm" do
      stub = stub_request(:post, "#{base_url}/batches/op_cancel:cancel")
        .to_return(status: 200, headers: { "Content-Type" => "application/json" }, body: "{}")

      expect(llm.cancel_batch!(running_batch)).to eq("in_progress")
      expect(stub).to have_been_requested
      expect(running_batch.reload.status).to eq("in_progress")
    end

    it "raises if the batch has no provider_batch_id (not yet submitted)" do
      pending_batch = FB.create(:raif_model_completion_batch_google, status: "pending")
      expect { llm.cancel_batch!(pending_batch) }.to raise_error(Raif::Errors::InvalidBatchError, /no provider_batch_id/)
    end

    it "raises if the batch is already terminal" do
      running_batch.update!(status: "ended", ended_at: Time.current)
      expect { llm.cancel_batch!(running_batch) }.to raise_error(Raif::Errors::InvalidBatchError, /already terminal/)
    end
  end

  describe "#fetch_batch_results! / #apply_batch_result" do
    include ActiveSupport::Testing::TimeHelpers

    # Inside gemini-3.8-flash's introductory pricing window, so the cost example's expected rates stay fixed.
    around { |example| travel_to(Time.zone.local(2026, 11, 15, 12)) { example.run } }

    let!(:task_success) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "win",
        creator: creator,
        llm_model_key: "google_gemini_3_8_flash"
      )
    end

    let!(:task_failure) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "lose",
        creator: creator,
        llm_model_key: "google_gemini_3_8_flash"
      )
    end

    let(:cached_payload) do
      {
        "inlinedResponses" => {
          "inlinedResponses" => [
            {
              "metadata" => { "key" => "win" },
              "response" => {
                "candidates" => [
                  { "content" => { "parts" => [{ "text" => "Why did the chicken cross the road?" }] } }
                ],
                "usageMetadata" => {
                  "promptTokenCount" => 17,
                  "candidatesTokenCount" => 12,
                  "totalTokenCount" => 29
                }
              }
            },
            {
              "metadata" => { "key" => "lose" },
              "error" => { "code" => 400, "message" => "Sample failure for batch test" }
            }
          ]
        }
      }
    end

    before do
      batch.update!(
        provider_batch_id: "op_xyz",
        status: "ended",
        provider_response: batch.provider_response.merge(
          "operation_name" => "batches/op_xyz",
          "response" => cached_payload
        )
      )
    end

    it "walks inlinedResponses from the cached payload, populates the success completion, fails the error one, " \
      "applies the 50% discount, and recalculates batch costs" do
      llm.fetch_batch_results!(batch)

      win_mc = task_success.raif_model_completion.reload
      expect(win_mc.completed?).to be(true)
      expect(win_mc.raw_response).to eq("Why did the chicken cross the road?")
      expect(win_mc.prompt_tokens).to eq(17)
      expect(win_mc.completion_tokens).to eq(12)
      expect(win_mc.total_tokens).to eq(29)

      config = Raif.llm_config(:google_gemini_3_8_flash)
      expected_prompt_cost = (config[:input_token_cost] * 17) * 0.5
      expected_output_cost = (config[:output_token_cost] * 12) * 0.5
      expect(win_mc.prompt_token_cost.to_f).to be_within(1e-6).of(expected_prompt_cost.to_f)
      expect(win_mc.output_token_cost.to_f).to be_within(1e-6).of(expected_output_cost.to_f)
      # Each cost column is stored to 6 decimal places, and total_cost sums the stored values.
      expect(win_mc.total_cost).to eq(win_mc.prompt_token_cost + win_mc.output_token_cost)

      no_discount_total = (config[:input_token_cost] * 17) + (config[:output_token_cost] * 12)
      expect(win_mc.total_cost.to_f).to be < no_discount_total.to_f

      lose_mc = task_failure.raif_model_completion.reload
      expect(lose_mc.failed?).to be(true)
      expect(lose_mc.failure_error).to eq("Raif::Errors::BatchEntryRejectedError")
      expect(lose_mc.failure_reason).to eq("Sample failure for batch test (code: 400)")

      batch.reload
      expect(batch.total_cost.to_f).to be_within(1e-9).of(win_mc.total_cost.to_f)
    end

    it "fetches the operation directly when the cached response payload is missing" do
      batch.update!(provider_response: batch.provider_response.except("response"))

      stub_request(:get, "#{base_url}/batches/op_xyz")
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            name: "batches/op_xyz",
            metadata: { state: "JOB_STATE_SUCCEEDED" },
            done: true,
            response: cached_payload
          }.to_json
        )

      llm.fetch_batch_results!(batch)

      expect(task_success.raif_model_completion.reload.completed?).to be(true)
      expect(task_failure.raif_model_completion.reload.failed?).to be(true)
    end

    it "logs and skips an unmatched key without raising, then force-fails any unmatched children" do
      batch.update!(
        provider_response: batch.provider_response.merge(
          "response" => {
            "inlinedResponses" => {
              "inlinedResponses" => [
                {
                  "metadata" => { "key" => "ghost" },
                  "response" => { "candidates" => [], "usageMetadata" => {} }
                }
              ]
            }
          }
        )
      )

      allow(Raif.logger).to receive(:warn)
      expect { llm.fetch_batch_results!(batch) }.not_to raise_error
      expect(Raif.logger).to have_received(:warn).with(a_string_matching(/did not match/))

      [task_success, task_failure].each do |t|
        mc = t.raif_model_completion.reload
        expect(mc.failed?).to be(true)
        expect(mc.failure_error).to eq("Raif::Errors::BatchEntryMissingError")
        expect(mc.failure_reason).to include("not present in the batch results")
      end
    end

    it "fails any child completion that doesn't appear in the inline results" do
      partial_payload = {
        "inlinedResponses" => {
          "inlinedResponses" => [
            {
              "metadata" => { "key" => "win" },
              "response" => {
                "candidates" => [{ "content" => { "parts" => [{ "text" => "ok" }] } }],
                "usageMetadata" => { "promptTokenCount" => 1, "candidatesTokenCount" => 1, "totalTokenCount" => 2 }
              }
            }
          ]
        }
      }
      batch.update!(provider_response: batch.provider_response.merge("response" => partial_payload))

      llm.fetch_batch_results!(batch)

      lose_mc = task_failure.raif_model_completion.reload
      expect(lose_mc.failed?).to be(true)
      expect(lose_mc.failure_error).to eq("Raif::Errors::BatchEntryMissingError")
      expect(lose_mc.failure_reason).to include("not present in the batch results")
    end

    it "tolerates a flat (un-doubled) inlinedResponses array shape" do
      flat_payload = {
        "inlinedResponses" => [
          {
            "metadata" => { "key" => "win" },
            "response" => {
              "candidates" => [{ "content" => { "parts" => [{ "text" => "ok" }] } }],
              "usageMetadata" => { "promptTokenCount" => 1, "candidatesTokenCount" => 1, "totalTokenCount" => 2 }
            }
          },
          {
            "metadata" => { "key" => "lose" },
            "error" => { "code" => 500, "message" => "boom" }
          }
        ]
      }
      batch.update!(provider_response: batch.provider_response.merge("response" => flat_payload))

      llm.fetch_batch_results!(batch)

      expect(task_success.raif_model_completion.reload.completed?).to be(true)
      expect(task_failure.raif_model_completion.reload.failed?).to be(true)
    end

    # A batch entry cannot be retried, so it fails where #chat would raise.
    it "fails a blocked or aborted entry without raising and still applies the rest" do
      payload = {
        "inlinedResponses" => [
          {
            "metadata" => { "key" => "win" },
            "response" => { "promptFeedback" => { "blockReason" => "SAFETY" }, "usageMetadata" => { "promptTokenCount" => 5 } }
          },
          {
            "metadata" => { "key" => "lose" },
            "response" => {
              "candidates" => [{ "finishReason" => "TOO_MANY_TOOL_CALLS" }],
              "usageMetadata" => { "promptTokenCount" => 5 }
            }
          }
        ]
      }
      batch.update!(provider_response: batch.provider_response.merge("response" => payload))

      expect { llm.fetch_batch_results!(batch) }.not_to raise_error

      blocked_mc = task_success.raif_model_completion.reload
      expect(blocked_mc.failed?).to be(true)
      expect(blocked_mc.failure_error).to eq("Raif::Errors::RefusalError")
      expect(blocked_mc.response_finish_reason).to be_nil

      aborted_mc = task_failure.raif_model_completion.reload
      expect(aborted_mc.failed?).to be(true)
      expect(aborted_mc.failure_error).to eq("Raif::Errors::AbortedResponseError")
      expect(aborted_mc.response_finish_reason).to eq("TOO_MANY_TOOL_CALLS")
    end

    it_behaves_like "a batch provider that preloads inference cost events" do
      let(:stub_successful_batch_results) do
        ->(custom_ids) do
          entries = custom_ids.map do |custom_id|
            {
              "metadata" => { "key" => custom_id },
              "response" => {
                "candidates" => [{ "content" => { "parts" => [{ "text" => "ok" }] } }],
                "usageMetadata" => { "promptTokenCount" => 1, "candidatesTokenCount" => 1, "totalTokenCount" => 2 }
              }
            }
          end
          batch.update!(
            provider_response: batch.provider_response.merge(
              "response" => { "inlinedResponses" => { "inlinedResponses" => entries } }
            )
          )
        end
      end
    end
  end
  describe "batch_max_completion_tokens" do
    # Gemini 4 Carbon declares max_completion_tokens 65,536 and batch_max_completion_tokens 32,768 in the manifest.
    let(:capped_llm) { Raif.llm(:google_gemini_4_carbon) }

    def build(llm, batch: nil, max_completion_tokens: nil)
      llm.build_pending_model_completion(
        messages: [{ role: "user", content: "Hello" }],
        max_completion_tokens: max_completion_tokens,
        raif_model_completion_batch: batch,
        batch_custom_id: batch ? "entry_1" : nil
      )
    end

    it "clamps the default max_completion_tokens for a batch entry" do
      expect(build(capped_llm, batch: batch).max_completion_tokens).to eq(32_768)
    end

    it "clamps an explicit max_completion_tokens above the cap for a batch entry" do
      expect(build(capped_llm, batch: batch, max_completion_tokens: 65_536).max_completion_tokens).to eq(32_768)
    end

    it "keeps an explicit max_completion_tokens below the cap for a batch entry" do
      expect(build(capped_llm, batch: batch, max_completion_tokens: 1_000).max_completion_tokens).to eq(1_000)
    end

    it "does not clamp a synchronous completion" do
      expect(build(capped_llm).max_completion_tokens).to eq(65_536)
    end

    it "sends the clamped value as maxOutputTokens" do
      model_completion = build(capped_llm, batch: batch)
      parameters = capped_llm.send(:build_request_parameters, model_completion)
      expect(parameters[:generationConfig][:maxOutputTokens]).to eq(32_768)
    end

    it "clamps a completion built without a batch and attached before submission" do
      capped_batch = capped_llm.create_batch(creator: creator)
      over_cap = build(capped_llm, max_completion_tokens: 64_000)
      under_cap = build(capped_llm, max_completion_tokens: 1_000)
      over_cap.update!(raif_model_completion_batch: capped_batch, batch_custom_id: "over_cap")
      under_cap.update!(raif_model_completion_batch: capped_batch, batch_custom_id: "under_cap")

      sent_limits = nil
      stub_request(:post, "#{base_url}/models/gemini-4-carbon:batchGenerateContent")
        .with { |request|
          requests = JSON.parse(request.body).dig("batch", "input_config", "requests", "requests")
          sent_limits = requests.to_h { |entry| [entry.dig("metadata", "key"), entry.dig("request", "generationConfig", "maxOutputTokens")] }
        }
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: { name: "batches/op_capped", metadata: { state: "JOB_STATE_PENDING" }, done: false }.to_json
        )

      capped_llm.submit_batch!(capped_batch)

      expect(sent_limits).to eq("over_cap" => 32_768, "under_cap" => 1_000)
      expect(over_cap.reload.max_completion_tokens).to eq(32_768)
      expect(under_cap.reload.max_completion_tokens).to eq(1_000)
    end

    it "leaves the stored limit unchanged when the submission fails before it is sent" do
      capped_batch = capped_llm.create_batch(creator: creator)
      over_cap = build(capped_llm, max_completion_tokens: 64_000)
      over_cap.update!(raif_model_completion_batch: capped_batch, batch_custom_id: "over_cap")
      build(capped_llm).update_columns(raif_model_completion_batch_id: capped_batch.id)

      expect { capped_llm.submit_batch!(capped_batch) }.to raise_error(Raif::Errors::InvalidBatchError, /blank batch_custom_id/)
      expect(over_cap.reload.max_completion_tokens).to eq(64_000)
    end

    context "when the model declares no default max_completion_tokens" do
      before { allow(capped_llm).to receive(:default_max_completion_tokens).and_return(nil) }

      it "caps a batch entry built with no limit" do
        expect(build(capped_llm, batch: batch).max_completion_tokens).to eq(32_768)
      end

      it "caps a completion with no limit that is attached before submission" do
        capped_batch = capped_llm.create_batch(creator: creator)
        unlimited = build(capped_llm)
        unlimited.update!(raif_model_completion_batch: capped_batch, batch_custom_id: "unlimited")

        stub_request(:post, "#{base_url}/models/gemini-4-carbon:batchGenerateContent")
          .with { |request|
            entry = JSON.parse(request.body).dig("batch", "input_config", "requests", "requests", 0)
            entry.dig("request", "generationConfig", "maxOutputTokens") == 32_768
          }
          .to_return(
            status: 200,
            headers: { "Content-Type" => "application/json" },
            body: { name: "batches/op_unlimited", metadata: { state: "JOB_STATE_PENDING" }, done: false }.to_json
          )

        capped_llm.submit_batch!(capped_batch)

        expect(unlimited.reload.max_completion_tokens).to eq(32_768)
      end
    end
  end
end
