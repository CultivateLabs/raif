# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::OpenAiBase, "batch inference" do
  let(:creator) { FB.build(:raif_test_user) }
  let(:base_url) { Raif.config.open_ai_base_url }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
  end

  describe ".supports_batch_inference?" do
    it "is true for both OpenAiResponses and OpenAiCompletions" do
      expect(Raif::Llms::OpenAiResponses.supports_batch_inference?).to be(true)
      expect(Raif::Llms::OpenAiCompletions.supports_batch_inference?).to be(true)
    end
  end

  describe "#batch_class" do
    it "returns Raif::ModelCompletionBatches::OpenAi for both subclasses" do
      expect(Raif.llm(:open_ai_responses_gpt_4o).batch_class).to eq(Raif::ModelCompletionBatches::OpenAi)
      expect(Raif.llm(:open_ai_gpt_4o).batch_class).to eq(Raif::ModelCompletionBatches::OpenAi)
    end
  end

  describe "#batch_endpoint_path" do
    it "is /v1/responses for OpenAiResponses" do
      expect(Raif.llm(:open_ai_responses_gpt_4o).batch_endpoint_path).to eq("/v1/responses")
    end

    it "is /v1/chat/completions for OpenAiCompletions" do
      expect(Raif.llm(:open_ai_gpt_4o).batch_endpoint_path).to eq("/v1/chat/completions")
    end
  end

  describe "#submit_batch! (Responses)" do
    let(:llm) { Raif.llm(:open_ai_responses_gpt_4o) }
    let(:batch) do
      FB.create(
        :raif_model_completion_batch_open_ai_responses,
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o"
      )
    end

    let!(:task1) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "task_a",
        creator: creator,
        llm_model_key: "open_ai_responses_gpt_4o"
      )
    end

    let!(:task2) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "task_b",
        creator: creator,
        llm_model_key: "open_ai_responses_gpt_4o"
      )
    end

    it "uploads JSONL via /v1/files then creates the batch with input_file_id and the right endpoint" do
      file_upload_stub = stub_request(:post, "#{base_url}/files").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "file-input-abc", object: "file", purpose: "batch" }.to_json
      )

      batch_create_stub = stub_request(:post, "#{base_url}/batches")
        .with(body: hash_including(
          "input_file_id" => "file-input-abc",
          "endpoint" => "/v1/responses",
          "completion_window" => "24h"
        ))
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            id: "batch_abc",
            status: "in_progress",
            request_counts: { total: 2, completed: 0, failed: 0 }
          }.to_json
        )

      llm.submit_batch!(batch)

      expect(file_upload_stub).to have_been_requested
      expect(batch_create_stub).to have_been_requested

      # Inspect the multipart body of the file upload to verify each JSONL
      # line has custom_id + url + body, and that body matches build_request_parameters.
      upload_signature = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.find do |sig|
        sig.uri.to_s.end_with?("/files") && sig.method == :post
      end
      expect(upload_signature).to be_present

      # The multipart body contains the JSONL content as one of its parts.
      multipart_body = upload_signature.body
      expect(multipart_body).to include('name="purpose"')
      expect(multipart_body).to include("batch")
      expect(multipart_body).to include('name="file"')
      expect(multipart_body).to include('filename="batch.jsonl"')

      jsonl_section = multipart_body[/Content-Disposition: form-data; name="file".*?\r\n\r\n(.+?)\r\n--/m, 1]
      expect(jsonl_section).to be_present

      lines = jsonl_section.strip.lines.map(&:strip).reject(&:blank?)
      expect(lines.size).to eq(2)
      parsed = lines.map { |l| JSON.parse(l) }
      expect(parsed.map { |p| p["custom_id"] }).to contain_exactly("task_a", "task_b")
      parsed.each do |entry|
        expect(entry["method"]).to eq("POST")
        expect(entry["url"]).to eq("/v1/responses")
        expect(entry["body"]["model"]).to eq("gpt-4o")
        expect(entry["body"]["input"]).to eq([
          { "role" => "user", "content" => [{ "type" => "input_text", "text" => "Tell me a joke" }] }
        ])
      end

      batch.reload
      expect(batch.provider_batch_id).to eq("batch_abc")
      expect(batch.status).to eq("in_progress")
      expect(batch.input_file_id).to eq("file-input-abc")
      expect(batch.endpoint).to eq("/v1/responses")
    end

    it "leaves the temperature out for a completion that has none, and sends an explicit 0.0" do
      task1.raif_model_completion.update_column(:temperature, nil)
      task2.raif_model_completion.update_column(:temperature, 0.0)

      stub_request(:post, "#{base_url}/files").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "file-input-temp", object: "file", purpose: "batch" }.to_json
      )
      stub_request(:post, "#{base_url}/batches").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "batch_temp", status: "validating", request_counts: {} }.to_json
      )

      llm.submit_batch!(batch)

      upload_signature = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.find do |sig|
        sig.uri.to_s.end_with?("/files") && sig.method == :post
      end
      jsonl = upload_signature.body[/Content-Disposition: form-data; name="file".*?\r\n\r\n(.+?)\r\n--/m, 1].to_s.strip
      temperatures = jsonl.lines.to_h { |line| JSON.parse(line).then { |entry| [entry["custom_id"], entry["body"].fetch("temperature", :omitted)] } }
      expect(temperatures).to eq("task_a" => :omitted, "task_b" => 0.0)
      expect(task1.raif_model_completion.reload.temperature).to be_nil
    end

    context "when the model does not accept a temperature" do
      let(:llm) { Raif.llm(:open_ai_responses_gpt_6_1_terra) }
      let(:batch) do
        FB.create(
          :raif_model_completion_batch_open_ai_responses,
          llm_model_key: "open_ai_responses_gpt_6_1_terra",
          model_api_name: llm.api_name
        )
      end
      let!(:task1) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_a", creator: creator, llm_model_key: "open_ai_responses_gpt_6_1_terra")
      end
      let!(:task2) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_b", creator: creator, llm_model_key: "open_ai_responses_gpt_6_1_terra")
      end

      it "neither sends nor saves a temperature, including on a completion saved with one before this was fixed" do
        expect(task1.raif_model_completion.reload.temperature).to be_nil
        task2.raif_model_completion.update_column(:temperature, 0.7)

        stub_request(:post, "#{base_url}/files").to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: { id: "file-input-temp", object: "file", purpose: "batch" }.to_json
        )
        stub_request(:post, "#{base_url}/batches").to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: { id: "batch_temp", status: "validating", request_counts: {} }.to_json
        )

        llm.submit_batch!(batch)

        upload_signature = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.find do |sig|
          sig.uri.to_s.end_with?("/files") && sig.method == :post
        end
        jsonl = upload_signature.body[/Content-Disposition: form-data; name="file".*?\r\n\r\n(.+?)\r\n--/m, 1].to_s.strip
        bodies = jsonl.lines.map { |line| JSON.parse(line)["body"] }
        expect(bodies.size).to eq(2)
        expect(bodies).to all(satisfy { |body| !body.key?("temperature") })
        [task1, task2].each do |t|
          expect(t.raif_model_completion.reload.temperature).to be_nil
        end
      end
    end

    it "raises (without uploading or POSTing) if the batch was already submitted" do
      batch.update!(status: "submitted", provider_batch_id: "batch_already_submitted", submitted_at: 1.minute.ago)
      file_stub = stub_request(:post, "#{base_url}/files")
      batch_stub = stub_request(:post, "#{base_url}/batches")

      expect { llm.submit_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /not submittable/)
      expect(file_stub).not_to have_been_requested
      expect(batch_stub).not_to have_been_requested
    end

    it "retries the /v1/files upload on a transient 520 and succeeds when it recovers" do
      file_upload_stub = stub_request(:post, "#{base_url}/files").to_return(
        { status: 520, body: "Cloudflare upstream unknown error" },
        {
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: { id: "file-input-abc", object: "file", purpose: "batch" }.to_json
        }
      )
      stub_request(:post, "#{base_url}/batches").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "batch_recovered", status: "in_progress", request_counts: { total: 2 } }.to_json
      )

      llm.submit_batch!(batch)

      expect(file_upload_stub).to have_been_requested.twice
      batch.reload
      expect(batch.provider_batch_id).to eq("batch_recovered")
      expect(batch.input_file_id).to eq("file-input-abc")
    end
  end

  describe "#submit_batch! with a saved reasoning effort the model does not accept" do
    let(:llm) { Raif.llm(:open_ai_gpt_6_sol) }
    let(:batch) do
      FB.create(:raif_model_completion_batch_open_ai_completions, llm_model_key: "open_ai_gpt_6_sol", model_api_name: llm.api_name)
    end
    let!(:task) do
      Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "task_a", creator: creator, llm_model_key: "open_ai_gpt_6_sol")
    end

    it "raises before uploading, naming the completion, its level and the accepted levels" do
      completion = task.raif_model_completion
      completion.update_column(:request_settings, completion.request_settings.merge("reasoning_effort" => "max"))
      file_stub = stub_request(:post, "#{base_url}/files")
      batch_stub = stub_request(:post, "#{base_url}/batches")

      expect { llm.submit_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError) { |error|
        expect(error.message).to include("open_ai_gpt_6_sol does not accept the reasoning effort saved on completion ##{completion.id} (:max)")
        expect(error.message).to include("it accepts: :none, :low, :medium, :high, :xhigh")
      }
      expect(file_stub).not_to have_been_requested
      expect(batch_stub).not_to have_been_requested
    end
  end


  describe "#fetch_batch_status!" do
    let(:llm) { Raif.llm(:open_ai_responses_gpt_4o) }
    let!(:batch) do
      FB.create(
        :raif_model_completion_batch_open_ai_responses,
        provider_batch_id: "batch_zzz",
        status: "submitted",
        submitted_at: 1.minute.ago
      )
    end

    it "maps in_progress -> in_progress and completed -> ended, recording output_file_id" do
      stub_request(:get, "#{base_url}/batches/batch_zzz").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          id: "batch_zzz",
          status: "in_progress",
          request_counts: { total: 1, completed: 0, failed: 0 }
        }.to_json
      )
      expect(llm.fetch_batch_status!(batch)).to eq("in_progress")
      expect(batch.reload.status).to eq("in_progress")

      stub_request(:get, "#{base_url}/batches/batch_zzz").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          id: "batch_zzz",
          status: "completed",
          request_counts: { total: 1, completed: 1, failed: 0 },
          output_file_id: "file-output-zzz",
          error_file_id: nil
        }.to_json
      )
      expect(llm.fetch_batch_status!(batch)).to eq("ended")
      reloaded = batch.reload
      expect(reloaded.status).to eq("ended")
      expect(reloaded.output_file_id).to eq("file-output-zzz")
      expect(reloaded.ended_at).to be_present
    end

    it "logs a warning for an unknown OpenAI batch status and treats it as in_progress" do
      stub_request(:get, "#{base_url}/batches/batch_zzz").to_return(
        status: 200,
        body: { id: "batch_zzz", status: "queued_in_some_new_state", request_counts: {} }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      # The LLM key is deprecated, so Raif.llm can log its own warning first.
      allow(Raif.logger).to receive(:warn)
      expect(llm.fetch_batch_status!(batch)).to eq("in_progress")
      expect(Raif.logger).to have_received(:warn).with(a_string_matching(/unknown OpenAI batch status "queued_in_some_new_state"/))
    end

    it "maps cancelled -> canceled" do
      stub_request(:get, "#{base_url}/batches/batch_zzz").to_return(
        status: 200,
        body: { id: "batch_zzz", status: "cancelled", request_counts: {} }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
      expect(llm.fetch_batch_status!(batch)).to eq("canceled")
    end

    it "maps expired -> expired" do
      other_batch = FB.create(
        :raif_model_completion_batch_open_ai_responses,
        provider_batch_id: "batch_expired",
        status: "submitted",
        submitted_at: 1.minute.ago
      )

      stub_request(:get, "#{base_url}/batches/batch_expired").to_return(
        status: 200,
        body: { id: "batch_expired", status: "expired", request_counts: {} }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
      expect(llm.fetch_batch_status!(other_batch)).to eq("expired")
    end
  end

  describe "#cancel_batch!" do
    let(:llm) { Raif.llm(:open_ai_responses_gpt_4o) }
    let!(:batch) do
      FB.create(
        :raif_model_completion_batch_open_ai_responses,
        provider_batch_id: "batch_cancel_target",
        status: "in_progress",
        submitted_at: 1.minute.ago
      )
    end

    it "POSTs to /v1/batches/:id/cancel and updates status from the response" do
      stub = stub_request(:post, "#{base_url}/batches/batch_cancel_target/cancel")
        .to_return(status: 200, headers: { "Content-Type" => "application/json" }, body: {
          id: "batch_cancel_target",
          status: "cancelling",
          request_counts: { total: 1, completed: 0, failed: 0 }
        }.to_json)

      expect(llm.cancel_batch!(batch)).to eq("in_progress")
      expect(stub).to have_been_requested
      expect(batch.reload.status).to eq("in_progress")
    end

    it "raises if the batch has no provider_batch_id (not yet submitted)" do
      pending_batch = FB.create(:raif_model_completion_batch_open_ai_responses, status: "pending")
      expect { llm.cancel_batch!(pending_batch) }.to raise_error(Raif::Errors::InvalidBatchError, /no provider_batch_id/)
    end

    it "raises if the batch is already terminal" do
      batch.update!(status: "ended", ended_at: Time.current)
      expect { llm.cancel_batch!(batch) }.to raise_error(Raif::Errors::InvalidBatchError, /already terminal/)
    end
  end

  describe "#fetch_batch_results! / #apply_batch_result (Responses)" do
    let(:llm) { Raif.llm(:open_ai_responses_gpt_4o) }
    let(:batch) do
      FB.create(
        :raif_model_completion_batch_open_ai_responses,
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        provider_batch_id: "batch_results_test",
        status: "ended",
        started_at: 1.minute.ago,
        provider_response: {
          "input_file_id" => "file-in",
          "output_file_id" => "file-out",
          "endpoint" => "/v1/responses"
        }
      )
    end

    let!(:task_success) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "ok_id",
        creator: creator,
        llm_model_key: "open_ai_responses_gpt_4o"
      )
    end

    let!(:task_failure) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "bad_id",
        creator: creator,
        llm_model_key: "open_ai_responses_gpt_4o"
      )
    end

    let(:output_jsonl) do
      [
        {
          id: "batch_req_1",
          custom_id: "ok_id",
          response: {
            status_code: 200,
            request_id: "req_a",
            body: {
              id: "resp_abc",
              output: [{
                type: "message",
                content: [{ type: "output_text", text: "A successful joke." }]
              }],
              usage: { input_tokens: 11, output_tokens: 7, total_tokens: 18 }
            }
          },
          error: nil
        },
        {
          id: "batch_req_2",
          custom_id: "bad_id",
          response: {
            status_code: 400,
            request_id: "req_b",
            body: { error: { message: "Sample 400 from batch test" } }
          },
          error: nil
        }
      ].map(&:to_json).join("\n")
    end

    it "downloads the output file, applies the discount on success, marks failure entries failed" do
      stub_request(:get, "#{base_url}/files/file-out/content").to_return(status: 200, body: output_jsonl)

      llm.fetch_batch_results!(batch)

      ok = task_success.raif_model_completion.reload
      expect(ok.completed?).to be(true)
      expect(ok.raw_response).to eq("A successful joke.")
      expect(ok.prompt_tokens).to eq(11)
      expect(ok.completion_tokens).to eq(7)

      llm_config = Raif.llm_config(:open_ai_responses_gpt_4o)
      no_discount_total = (llm_config[:input_token_cost] * 11) + (llm_config[:output_token_cost] * 7)
      expect(ok.total_cost.to_f).to be < no_discount_total.to_f

      bad = task_failure.raif_model_completion.reload
      expect(bad.failed?).to be(true)
      expect(bad.failure_error).to eq("Raif::Errors::BatchEntryRejectedError")
      expect(bad.failure_reason).to include("Sample 400")
    end

    context "when an entry's response cannot be saved" do
      let!(:task_after) do
        Raif::TestTask.build_for_batch(
          batch: batch,
          batch_custom_id: "after_id",
          creator: creator,
          llm_model_key: "open_ai_responses_gpt_4o"
        )
      end

      def entry(custom_id, text, annotations: [])
        {
          custom_id: custom_id,
          response: { status_code: 200, body: {
            id: "resp_#{custom_id}",
            status: "completed",
            output: [{ type: "message", content: [{ type: "output_text", text: text, annotations: annotations }] }],
            usage: { input_tokens: 11, output_tokens: 7, total_tokens: 18 }
          } }
        }
      end

      def finalize_with(bad_entry)
        body = [entry("ok_id", "First joke."), bad_entry, entry("after_id", "Last joke.")].map(&:to_json).join("\n")
        stub_request(:get, "#{base_url}/files/file-out/content").to_return(status: 200, body: body)
        batch.finalize!
      end

      def expect_only_the_bad_entry_failed
        expect(batch.reload.results_fetched_at).to be_present
        expect(task_success.raif_model_completion.reload).to have_attributes(completed?: true, raw_response: "First joke.")
        expect(task_after.raif_model_completion.reload).to have_attributes(completed?: true, raw_response: "Last joke.")

        bad = task_failure.raif_model_completion.reload
        expect(bad).to have_attributes(failed?: true, completed?: false, raw_response: nil, response_array: [], completion_tokens: 7)
        expect(bad.total_cost).to be > 0
        expect(bad.raif_inference_cost_event).to have_attributes(completion_tokens: 7)
      end

      it "fails that entry and saves the ones before and after it" do
        finalize_with(entry("bad_id", unsaveable_text))

        expect_only_the_bad_entry_failed
      end

      # Unlike a null byte in a text column, which the adapter rejects before the
      # query, this one fails in the database and aborts the open transaction.
      it "does so when PostgreSQL rejects a null byte in a JSON column" do
        skip "PostgreSQL only" if mysql?

        finalize_with(entry("bad_id", "A joke.", annotations: [{ type: "url_citation", title: "a\u0000b", url: "https://example.com" }]))

        expect_only_the_bad_entry_failed
      end

      it "raises any other database error, so the results are fetched again" do
        allow_any_instance_of(Raif::ModelCompletion).to receive(:update!).and_raise(ActiveRecord::Deadlocked, "deadlock")

        expect { finalize_with(entry("bad_id", "A joke.")) }.to raise_error(ActiveRecord::Deadlocked)
        expect(batch.reload.results_fetched_at).to be_nil
        expect(task_failure.raif_model_completion.reload).not_to be_failed
      end
    end

    it "fails any child completion that doesn't appear in the output_file or error_file" do
      stub_request(:get, "#{base_url}/files/file-out/content").to_return(
        status: 200,
        body: { id: "x", custom_id: "ok_id", response: { status_code: 200, body: { output: [], usage: {} } } }.to_json
      )

      llm.fetch_batch_results!(batch)

      missing = task_failure.raif_model_completion.reload
      expect(missing.failed?).to be(true)
      expect(missing.failure_error).to eq("Raif::Errors::BatchEntryMissingError")
    end

    it "logs and skips an unknown custom_id without raising" do
      stub_request(:get, "#{base_url}/files/file-out/content").to_return(
        status: 200,
        body: [
          { id: "x", custom_id: "ghost", response: { status_code: 200, body: { output: [], usage: {} } } }.to_json,
          { id: "y", custom_id: "ok_id", response: { status_code: 200, body: { output: [], usage: {} } } }.to_json
        ].join("\n")
      )

      allow(Raif.logger).to receive(:warn)
      expect { llm.fetch_batch_results!(batch) }.not_to raise_error
      expect(Raif.logger).to have_received(:warn).with(a_string_matching(/did not match/))
    end

    it "skips a malformed JSONL line, logs the error, and still applies later well-formed lines" do
      bad_jsonl = [
        {
          id: "batch_req_1",
          custom_id: "ok_id",
          response: {
            status_code: 200,
            body: {
              id: "resp_abc",
              output: [{ type: "message", content: [{ type: "output_text", text: "ok" }] }],
              usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 }
            }
          }
        }.to_json,
        "{not valid json",
        {
          id: "batch_req_2",
          custom_id: "bad_id",
          response: { status_code: 400, body: { error: { message: "synthetic" } } }
        }.to_json
      ].join("\n")

      stub_request(:get, "#{base_url}/files/file-out/content").to_return(status: 200, body: bad_jsonl)
      allow(Raif.logger).to receive(:error)

      expect { llm.fetch_batch_results!(batch) }.not_to raise_error

      expect(task_success.raif_model_completion.reload.completed?).to be(true)
      expect(task_failure.raif_model_completion.reload.failed?).to be(true)
      expect(Raif.logger).to have_received(:error).with(a_string_matching(/skipping malformed JSONL/))
    end

    it_behaves_like "a batch provider that preloads inference cost events" do
      let(:stub_successful_batch_results) do
        ->(custom_ids) do
          body = custom_ids.map do |custom_id|
            {
              id: "batch_req_#{custom_id}",
              custom_id: custom_id,
              response: {
                status_code: 200,
                request_id: "req_#{custom_id}",
                body: {
                  id: "resp_#{custom_id}",
                  output: [{ type: "message", content: [{ type: "output_text", text: "ok" }] }],
                  usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 }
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

  describe "reasoning effort in the JSONL body" do
    def jsonl_body(llm_key, api_name, factory)
      llm = Raif.llm(llm_key)
      batch = FB.create(factory, llm_model_key: llm_key.to_s, model_api_name: api_name)
      task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "effort_a", creator: creator, llm_model_key: llm_key.to_s)
      completion = task.raif_model_completion
      completion.reasoning_effort = "high"
      JSON.parse(llm.send(:build_batch_jsonl, [completion]).lines.first)["body"]
    end

    it "sends reasoning_effort for a Chat Completions LLM" do
      body = jsonl_body(:open_ai_gpt_4o, "gpt-4o", :raif_model_completion_batch_open_ai_completions)

      expect(body["reasoning_effort"]).to eq("high")
    end

    it "sends reasoning.effort for a Responses LLM" do
      body = jsonl_body(:open_ai_responses_gpt_4o, "gpt-4o", :raif_model_completion_batch_open_ai_responses)

      expect(body["reasoning"]).to eq({ "effort" => "high" })
    end
  end

  describe "JSONL body shape (Completions)" do
    let(:llm) { Raif.llm(:open_ai_gpt_4o) }
    let(:batch) do
      FB.create(
        :raif_model_completion_batch_open_ai_completions,
        llm_model_key: "open_ai_gpt_4o",
        model_api_name: "gpt-4o"
      )
    end

    let!(:task) do
      Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "comp_a",
        creator: creator,
        llm_model_key: "open_ai_gpt_4o"
      )
    end

    it "uses /v1/chat/completions as the per-line url and embeds chat_completions request shape" do
      stub_request(:post, "#{base_url}/files").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "file-comp-in" }.to_json
      )
      stub_request(:post, "#{base_url}/batches")
        .with(body: hash_including("endpoint" => "/v1/chat/completions"))
        .to_return(status: 200,
          body: { id: "batch_comp_abc", status: "in_progress" }.to_json,
          headers: { "Content-Type" => "application/json" })

      llm.submit_batch!(batch)

      upload_signature = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.find do |sig|
        sig.uri.to_s.end_with?("/files") && sig.method == :post
      end
      jsonl = upload_signature.body[/Content-Disposition: form-data; name="file".*?\r\n\r\n(.+?)\r\n--/m, 1].to_s.strip

      parsed = JSON.parse(jsonl.lines.first.strip)
      expect(parsed["url"]).to eq("/v1/chat/completions")
      # chat/completions uses messages, not input
      expect(parsed["body"]["messages"]).to be_an(Array)
      expect(parsed["body"]).not_to have_key("input")
    end
  end
end
