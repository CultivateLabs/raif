# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Mistral, "batch inference" do
  let(:creator) { FB.build(:raif_test_user) }
  let(:base_url) { Raif.config.mistral_base_url }
  let(:llm) { Raif.llm(:mistral_large_4) }
  let(:batch) { FB.create(:raif_model_completion_batch_mistral) }
  let(:json_headers) { { "Content-Type" => "application/json" } }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
  end

  def job_body(status, **extra)
    {
      id: "job_abc",
      object: "batch",
      status: status,
      output_file: nil,
      error_file: nil,
      errors: [],
      total_requests: 2,
      completed_requests: 0,
      succeeded_requests: 0,
      failed_requests: 0
    }.merge(extra).to_json
  end

  def build_task(custom_id)
    Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: custom_id, creator: creator, llm_model_key: "mistral_large_4")
  end

  it "backs its batches with Raif::ModelCompletionBatches::Mistral" do
    expect(llm.batch_class).to eq(Raif::ModelCompletionBatches::Mistral)
  end

  describe "#submit_batch!" do
    before do
      build_task("task_a")
      build_task("task_b")
    end

    it "uploads the conversation requests as JSONL, then creates a job for /v1/conversations" do
      upload_stub = stub_request(:post, "#{base_url}/files")
        .to_return(status: 200, headers: json_headers, body: { id: "file-in", purpose: "batch" }.to_json)
      job_stub = stub_request(:post, "#{base_url}/batch/jobs")
        .with(body: { input_files: ["file-in"], endpoint: "/v1/conversations", model: "mistral-large-4-0" }.to_json)
        .to_return(status: 200, headers: json_headers, body: job_body("QUEUED"))

      llm.submit_batch!(batch)

      expect(upload_stub).to have_been_requested
      expect(job_stub).to have_been_requested

      batch.reload
      expect(batch.provider_batch_id).to eq("job_abc")
      expect(batch.status).to eq("in_progress")
      expect(batch.input_file_id).to eq("file-in")
      expect(batch.request_counts).to include("total" => 2)
      expect(batch.raif_model_completions.pluck(:started_at)).to all(be_present)

      upload = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.find do |signature|
        signature.uri.to_s.end_with?("/files") && signature.method == :post
      end
      expect(upload.body).to include('name="purpose"')
      jsonl = upload.body[/Content-Disposition: form-data; name="file".*?\r\n\r\n(.+?)\r\n--/m, 1]
      lines = jsonl.strip.lines.map { |line| JSON.parse(line) }

      expect(lines.map { |line| line["custom_id"] }).to match_array(%w[task_a task_b])
      expect(lines.first.keys).to match_array(%w[custom_id body])
      expect(lines.first["body"]).to include("inputs", "store" => false)
      expect(lines.first["body"]).not_to have_key("model")
      expect(lines.first["body"]).not_to have_key("stream")
    end

    it "names the model the batch recorded, not the one the key resolves to now" do
      batch.update!(model_api_name: "mistral-large-2512")
      stub_request(:post, "#{base_url}/files")
        .to_return(status: 200, headers: json_headers, body: { id: "file-in", purpose: "batch" }.to_json)
      job_stub = stub_request(:post, "#{base_url}/batch/jobs")
        .with(body: hash_including("model" => "mistral-large-2512"))
        .to_return(status: 200, headers: json_headers, body: job_body("QUEUED"))

      llm.submit_batch!(batch)

      expect(job_stub).to have_been_requested
    end
  end

  describe "#fetch_batch_status!" do
    before { batch.update!(provider_batch_id: "job_abc", status: "in_progress") }

    {
      "QUEUED" => "in_progress",
      "RUNNING" => "in_progress",
      "CANCELLATION_REQUESTED" => "in_progress",
      "SUCCESS" => "ended",
      "FAILED" => "failed",
      "TIMEOUT_EXCEEDED" => "expired",
      "CANCELLED" => "canceled"
    }.each do |provider_status, raif_status|
      it "maps #{provider_status} to #{raif_status}" do
        stub_request(:get, "#{base_url}/batch/jobs/job_abc")
          .to_return(status: 200, headers: json_headers, body: job_body(provider_status, output_file: "file-out"))

        expect(llm.fetch_batch_status!(batch)).to eq(raif_status)
        expect(batch.reload.status).to eq(raif_status)
        expect(batch.output_file_id).to eq("file-out")
      end
    end

    it "treats an unknown status as in progress and logs it" do
      allow(Raif.logger).to receive(:warn)
      stub_request(:get, "#{base_url}/batch/jobs/job_abc").to_return(status: 200, headers: json_headers, body: job_body("PAUSED"))

      expect(llm.fetch_batch_status!(batch)).to eq("in_progress")
      expect(Raif.logger).to have_received(:warn).with(a_string_matching(/unknown Mistral batch status "PAUSED"/))
    end

    it "does not overwrite a batch another process already finished" do
      batch.update!(status: "failed")
      stub_request(:get, "#{base_url}/batch/jobs/job_abc").to_return(status: 200, headers: json_headers, body: job_body("RUNNING"))

      expect(llm.fetch_batch_status!(batch)).to eq("failed")
      expect(batch.reload.status).to eq("failed")
    end
  end

  describe "#cancel_batch!" do
    it "refuses a batch that was never submitted or has finished" do
      expect { llm.cancel_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /no provider_batch_id/)

      batch.update!(provider_batch_id: "job_abc", status: "ended")
      expect { llm.cancel_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /already terminal/)
    end

    it "requests cancellation and records the transitional status" do
      batch.update!(provider_batch_id: "job_abc", status: "in_progress")
      cancel_stub = stub_request(:post, "#{base_url}/batch/jobs/job_abc/cancel")
        .to_return(status: 200, headers: json_headers, body: job_body("CANCELLATION_REQUESTED"))

      expect(llm.cancel_batch!(batch)).to eq("in_progress")
      expect(cancel_stub).to have_been_requested
    end
  end

  describe "#fetch_batch_results!" do
    let!(:task_success) { build_task("win") }
    let!(:task_http_error) { build_task("lose") }
    let!(:task_rejected) { build_task("rejected") }
    let!(:task_missing) { build_task("missing") }

    before do
      batch.update!(
        provider_batch_id: "job_abc",
        status: "ended",
        started_at: 1.minute.ago,
        provider_response: { "output_file_id" => "file-out", "error_file_id" => "file-err" }
      )

      output = [
        {
          id: "batch-1",
          custom_id: "win",
          response: {
            status_code: 200,
            body: {
              conversation_id: "conv_1",
              outputs: [{ type: "message.output", role: "assistant", content: "Why did the chicken cross the road?" }],
              usage: { prompt_tokens: 12, completion_tokens: 8, total_tokens: 20 }
            }
          },
          error: nil
        },
        { id: "batch-2", custom_id: "lose", response: { status_code: 400, body: { message: "Invalid model input" } }, error: nil },
        "this line is not JSON"
      ]
      errors = [{ id: "batch-3", custom_id: "rejected", response: nil, error: { message: "Request could not be parsed" } }]

      stub_request(:get, "#{base_url}/files/file-out/content")
        .to_return(status: 200, body: output.map { |line| line.is_a?(String) ? line : line.to_json }.join("\n"))
      stub_request(:get, "#{base_url}/files/file-err/content").to_return(status: 200, body: errors.map(&:to_json).join("\n"))
      allow(Raif.logger).to receive(:error)
    end

    it "completes successful entries and fails the rest, each with its reason" do
      llm.fetch_batch_results!(batch)

      success = task_success.raif_model_completion.reload
      expect(success).to be_completed
      expect(success.raw_response).to eq("Why did the chicken cross the road?")
      expect(success.prompt_tokens).to eq(12)
      expect(success.response_id).to eq("conv_1")

      http_error = task_http_error.raif_model_completion.reload
      expect(http_error).to be_failed
      expect(http_error.failure_error).to eq("Raif::Errors::BatchEntryRejectedError")
      expect(http_error.failure_reason).to eq("Invalid model input (code: 400)")

      rejected = task_rejected.raif_model_completion.reload
      expect(rejected).to be_failed
      expect(rejected.failure_error).to eq("Raif::Errors::BatchEntryRejectedError")
      expect(rejected.failure_reason).to start_with("Request could not be parsed")

      missing = task_missing.raif_model_completion.reload
      expect(missing).to be_failed
      expect(missing.failure_error).to eq("Raif::Errors::BatchEntryMissingError")

      expect(Raif.logger).to have_received(:error).with(a_string_matching(/skipping malformed JSONL/))
    end

    it "fails a successful entry whose response holds no answer, such as a search with no message" do
      body = {
        conversation_id: "conv_2",
        outputs: [{ type: "tool.execution", name: "web_search", arguments: "{}", info: {} }],
        usage: { prompt_tokens: 12, completion_tokens: 0, total_tokens: 12 }
      }
      stub_request(:get, "#{base_url}/files/file-out/content")
        .to_return(status: 200, body: { custom_id: "win", response: { status_code: 200, body: body }, error: nil }.to_json)

      llm.fetch_batch_results!(batch)

      expect(task_success.raif_model_completion.reload.failure_error).to eq("Raif::Errors::BlankResponseError")
    end

    it "fails an entry whose error body is a string, and still completes the rest" do
      error_body = { object: "Error", message: "API key spending limit reached.", code: 3313 }.to_json
      errors = [
        { id: "batch-2", custom_id: "lose", response: { status_code: 402, body: error_body } },
        { id: "batch-3", custom_id: "rejected", response: { status_code: 502, body: "Bad gateway" } }
      ]
      stub_request(:get, "#{base_url}/files/file-err/content").to_return(status: 200, body: errors.map(&:to_json).join("\n"))
      output = {
        custom_id: "win",
        response: { status_code: 200, body: { conversation_id: "conv_1", outputs: [{ type: "message.output", role: "assistant", content: "ok" }] } },
        error: nil
      }
      stub_request(:get, "#{base_url}/files/file-out/content").to_return(status: 200, body: output.to_json)

      llm.fetch_batch_results!(batch)

      expect(task_success.raif_model_completion.reload).to be_completed
      json_error = task_http_error.raif_model_completion.reload
      expect(json_error.failure_error).to eq("Raif::Errors::BatchEntryRejectedError")
      expect(json_error.failure_reason).to eq("API key spending limit reached. (code: 402)")
      expect(task_rejected.raif_model_completion.reload.failure_reason).to eq("Bad gateway (code: 502)")
    end

    it "keeps the text of a JSON error body that has no message or detail" do
      error_body = { error: { message: "Upstream unavailable" } }.to_json
      stub_request(:get, "#{base_url}/files/file-err/content")
        .to_return(status: 200, body: { custom_id: "rejected", response: { status_code: 503, body: error_body } }.to_json)

      llm.fetch_batch_results!(batch)

      expect(task_rejected.raif_model_completion.reload.failure_reason).to eq("#{error_body} (code: 503)")
    end

    it "applies the batch discount to completed entries" do
      llm.fetch_batch_results!(batch)

      completion = task_success.raif_model_completion.reload
      config = Raif.llm_config(:mistral_large_4)
      full_price = (config[:input_token_cost] * 12) + (config[:output_token_cost] * 8)
      expect(completion.total_cost.to_f).to be_within(0.000001).of(full_price.to_f * 0.5)
    end
  end

  describe "result preloading" do
    before do
      batch.update!(provider_batch_id: "job_abc", status: "ended", provider_response: { "output_file_id" => "file-out" })
    end

    it_behaves_like "a batch provider that preloads inference cost events" do
      let(:stub_successful_batch_results) do
        ->(custom_ids) do
          body = custom_ids.map do |custom_id|
            {
              custom_id: custom_id,
              response: {
                status_code: 200,
                body: {
                  conversation_id: "conv_#{custom_id}",
                  outputs: [{ type: "message.output", role: "assistant", content: "ok" }],
                  usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 }
                }
              },
              error: nil
            }.to_json
          end.join("\n")
          stub_request(:get, "#{base_url}/files/file-out/content").to_return(status: 200, body: body)
        end
      end
    end
  end
end
