# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Batch submission", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:headers) { { "Content-Type" => "application/json" } }
  let(:create_url) { %r{/(batches|batch/jobs|[^/]+:batchGenerateContent)\z} }
  let(:cost_events) { Raif::InferenceCostEvent.where(raif_model_completion_batch_id: batch.id) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
    allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
    stub_request(:post, %r{/files\z}).to_return(headers: headers, body: { id: "file_input" }.to_json)
  end

  def stub_completion(provider)
    chat = { choices: [{ message: { role: "assistant", content: "ok" } }], usage: { prompt_tokens: 2, completion_tokens: 3 } }
    message = { content: [{ type: "text", text: "ok" }], usage: { input_tokens: 2, output_tokens: 3 } }

    status = case provider
    when :anthropic
      url = "https://api.anthropic.com/v1/messages/batches/accepted/results"
      result = { type: "succeeded", message: message }
      stub_request(:get, url).to_return(body: { custom_id: "one", result: result }.to_json)
      { processing_status: "ended", results_url: url }
    when :google
      response = {
        candidates: [{ content: { role: "model", parts: [{ text: "ok" }] }, finishReason: "STOP" }],
        usageMetadata: { promptTokenCount: 2, candidatesTokenCount: 3, totalTokenCount: 5 }
      }
      { state: "JOB_STATE_SUCCEEDED", response: { inlinedResponses: [{ metadata: { key: "one" }, response: response }] } }
    when :x_ai
      result = { batch_request_id: "one", batch_result: { response: { chat_get_completion: chat } } }
      stub_request(:get, %r{/batches/accepted/results\z}).to_return(headers: headers, body: { results: [result] }.to_json)
      { state: { num_requests: 1, num_pending: 0, num_success: 1 } }
    when :mistral
      body = { outputs: [{ type: "message.output", role: "assistant", content: "ok" }], usage: { prompt_tokens: 2, completion_tokens: 3 } }
      line = { custom_id: "one", response: { status_code: 200, body: body } }
      stub_request(:get, %r{/files/file_output/content\z}).to_return(body: line.to_json)
      { status: "SUCCESS", output_file: "file_output" }
    else
      output = [{ type: "message", content: [{ type: "output_text", text: "ok" }] }]
      body = provider == :open_ai_responses ? { output: output, usage: message[:usage] } : chat
      line = { custom_id: "one", response: { status_code: 200, body: body } }
      stub_request(:get, %r{/files/file_output/content\z}).to_return(body: line.to_json)
      { status: "completed", output_file_id: "file_output" }
    end

    stub_request(:get, %r{/(batches|batch/jobs)/accepted\z}).to_return(
      { status: 503 },
      { headers: headers, body: status.to_json }
    )
  end

  def interrupt_on_acceptance(batch)
    allow(batch).to receive(:update!).and_wrap_original do |original, attributes|
      original.call(attributes).tap do
        ActiveRecord.after_all_transactions_commit { raise Interrupt } if attributes[:provider_batch_id]
      end
    end
  end

  it "preserves results for recovery if a stale expiry races terminal status" do
    batch = FB.create(
      :raif_model_completion_batch_open_ai_responses,
      provider_batch_id: "accepted", status: "in_progress", submitted_at: 30.hours.ago, next_poll_at: 30.minutes.ago
    )
    task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    stale = batch.class.find(batch.id)
    allow(stale).to receive(:llm).and_return(instance_double(Raif::Llms::OpenAiResponses, cancel_batch!: nil))
    stub_completion(:open_ai_responses)
    batch.fetch_status!
    expect(batch).to be_successful

    stale.expire!(reason: "Stale expiry")

    expect(batch.reload.results_fetched_at).to be_nil
    perform_enqueued_jobs { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }
    expect(task.raif_model_completion.reload).to be_completed
    expect(Raif::InferenceCostEvent.where(raif_model_completion_batch_id: batch.id).count).to eq(1)
  end

  it "preserves a manual poll schedule for direct adapter calls" do
    batch = FB.create(:raif_model_completion_batch_anthropic)
    Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    stub_request(:post, create_url).to_return(headers: headers, body: { id: "accepted", processing_status: "in_progress" }.to_json)

    expect { batch.llm.submit_batch!(batch) }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
    expect(batch.reload.next_poll_at).to be_nil
    expect { batch.enqueue_first_poll! }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(batch.id)
  end

  it "leaves a committed poll deadline when the queue is unavailable" do
    batch = FB.create(:raif_model_completion_batch_anthropic)
    Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    create = stub_request(:post, create_url).to_return(headers: headers, body: { id: "accepted", processing_status: "in_progress" }.to_json)
    allow(Raif::PollModelCompletionBatchJob).to receive(:set).and_raise("queue unavailable")

    expect { batch.submit! }.to raise_error("queue unavailable")
    expect(batch.reload.provider_batch_id).to eq("accepted")
    expect(batch.next_poll_at).to be_present
    travel 7.minutes do
      expect { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(batch.id)
    end
    expect(create).to have_been_requested.once
  end

  it "recovers an interrupted terminal create and stops after finalization" do
    batch = FB.create(:raif_model_completion_batch_open_ai_responses)
    task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    create = stub_request(:post, create_url).to_return(
      headers: headers, body: { id: "accepted", status: "completed", output_file_id: "file_output" }.to_json
    )
    poll = stub_completion(:open_ai_responses)
    interrupt_on_acceptance(batch)

    expect { batch.submit! }.to raise_error(Interrupt)
    expect(batch.reload).to be_terminal
    expect(batch.next_poll_at).to be_within(1.second).of(Time.current)
    expect(batch.results_fetched_at).to be_nil

    travel 7.minutes do
      perform_enqueued_jobs { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }
      expect(task.raif_model_completion.reload).to be_completed
      expect { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
    end
    expect(create).to have_been_requested.once
    expect(poll).not_to have_been_requested
  end

  it "persists a poll time when a worker stops while confirming acceptance by hand" do
    batch = FB.create(:raif_model_completion_batch_anthropic, status: "submission_unknown", provider_response: { "submission_key" => "key" })
    interrupt_on_acceptance(batch)

    expect do
      batch.confirm_submission!(submission_key: "key", provider_batch_id: "accepted")
    end.to raise_error(Interrupt)

    expect(batch.reload.next_poll_at).to be_within(1.second).of(1.minute.from_now)
    travel 7.minutes do
      expect { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(batch.id)
    end
  end

  [Interrupt.new, SignalException.new("TERM")].each do |shutdown|
    it "lets a redelivered job submit after #{shutdown.class} stops the file upload" do
      batch = FB.create(:raif_model_completion_batch_open_ai_responses)
      Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
      upload = stub_request(:post, %r{/files\z}).to_raise(shutdown).then.to_return(headers: headers, body: { id: "file_input" }.to_json)
      create = stub_request(:post, create_url).to_return(headers: headers, body: { id: "accepted", status: "validating" }.to_json)

      expect { batch.submit! }.to raise_error(shutdown.class)
      expect(batch.reload.status).to eq("pending")
      expect(create).not_to have_been_requested

      batch.class.find(batch.id).submit!
      expect(batch.reload.provider_batch_id).to eq("accepted")
      expect(upload).to have_been_requested.twice
      expect(create).to have_been_requested.once
    end
  end

  it "reports the provider id when a batch is accepted after Raif gave up on it" do
    batch = FB.create(:raif_model_completion_batch_anthropic)
    Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    allow(Rails.error).to receive(:report)
    stub_request(:post, create_url).to_return do
      travel(2.hours) { Raif::ExpireStuckModelCompletionBatchesJob.perform_now }
      { headers: headers, body: { id: "accepted", processing_status: "in_progress" }.to_json }
    end

    expect { batch.submit! }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
    expect(batch.reload).to have_attributes(status: "failed", provider_batch_id: nil)
    expect(Rails.error).to have_received(:report).with(
      an_object_having_attributes(message: /accepted by the provider as accepted after its submission was settled \(status=failed\)/),
      hash_including(context: hash_including(batch_id: batch.id, provider_batch_id: "accepted"))
    )
  end

  it "never polls a confirmation rolled back by the caller" do
    batch = FB.create(:raif_model_completion_batch_anthropic, status: "submission_unknown", provider_response: { "submission_key" => "key" })
    batch.class.transaction(requires_new: true) do
      batch.confirm_submission!(submission_key: "key", provider_batch_id: "accepted")
      raise ActiveRecord::Rollback
    end
    expect(batch.reload).to be_submission_unresolved
    expect(batch.next_poll_at).to be_nil
    expect(enqueued_jobs).to be_empty
  end

  it "keeps manual confirmation without polling out of the sweep" do
    batch = FB.create(:raif_model_completion_batch_anthropic, status: "submission_unknown", provider_response: { "submission_key" => "key" })
    batch.confirm_submission!(submission_key: "key", provider_batch_id: "accepted", enqueue_poll: false)
    expect(batch.reload.next_poll_at).to be_nil
  end

  it "uses a terminal create response to finalize once without resubmitting" do
    batch = FB.create(:raif_model_completion_batch_open_ai_responses)
    task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
    create = stub_request(:post, create_url).to_return(
      headers: headers, body: { id: "accepted", status: "completed", output_file_id: "file_output" }.to_json
    )
    poll = stub_completion(:open_ai_responses)

    expect { batch.submit! }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).once
    Raif::PollModelCompletionBatchJob.perform_now(batch.id)
    expect(task.raif_model_completion.reload).to be_completed
    expect(create).to have_been_requested.once
    expect(poll).not_to have_been_requested
  end

  context "with independent database connections" do
    self.use_transactional_tests = false

    let(:batch) { FB.create(:raif_model_completion_batch_anthropic) }

    after do
      Raif::ModelCompletion.where(raif_model_completion_batch: batch).delete_all
      batch.destroy!
    end

    it "commits the claim before sending and lets a second worker join without waiting for the response" do
      batch.llm.build_pending_model_completion(
        messages: [{ "role" => "user", "content" => "Hello" }], raif_model_completion_batch: batch, batch_custom_id: "one"
      )
      stale = batch.class.find(batch.id)
      create = stub_request(:post, create_url).to_return do
        expect(ActiveRecord::Base.connection).not_to be_transaction_open
        joined = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection { stale.submit! }
        end
        expect(joined.join(5)).to be_present
        expect(joined.value.status).to eq("submitting")
        expect(joined.value.submission_key).to eq(batch.submission_key)
        { headers: headers, body: { id: "accepted", processing_status: "in_progress" }.to_json }
      end

      expect { batch.submit! }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).once
      expect(batch.reload.provider_batch_id).to eq("accepted")
      expect(create).to have_been_requested.once
    end
  end

  {
    anthropic: { id: "accepted", processing_status: "in_progress" },
    google: { name: "batches/accepted", state: "JOB_STATE_PENDING" },
    open_ai_responses: { id: "accepted", status: "validating" },
    open_ai_completions: { id: "accepted", status: "validating" },
    x_ai: { batch_id: "accepted" },
    mistral: { id: "accepted", status: "QUEUED" }
  }.each do |provider, accepted|
    context "with #{provider}" do
      let(:batch) { FB.create(:"raif_model_completion_batch_#{provider}") }
      let!(:task) do
        Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "one", creator: FB.build(:raif_test_user))
      end

      it "recovers after committing acceptance before the worker can enqueue the first poll" do
        create = stub_request(:post, create_url).to_return(headers: headers, body: accepted.to_json)
        poll = stub_completion(provider)
        interrupt_on_acceptance(batch)

        expect { batch.submit! }.to raise_error(Interrupt)
        expect(batch.reload.provider_batch_id).to eq("accepted")
        expect(batch.next_poll_at).to be_within(1.second).of(1.minute.from_now)
        expect(enqueued_jobs).to be_empty

        travel 7.minutes do
          perform_enqueued_jobs { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }
          expect(task.raif_model_completion.reload).to be_completed
          expect(cost_events.reload.count).to eq(1)
        end
        expect(create).to have_been_requested.once
        expect(poll).to have_been_requested.twice
      end

      it "leaves polling disabled for a caller managing its own polls" do
        stub_request(:post, create_url).to_return(headers: headers, body: accepted.to_json)
        expect { batch.submit!(enqueue_poll: false) }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
        expect(batch.reload.next_poll_at).to be_nil
        travel 7.minutes do
          expect { Raif::ResumeStalledModelCompletionBatchPollsJob.perform_now }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
        end
      end

      it "does not issue a second create after a lost response" do
        create = stub_request(:post, create_url).to_raise(Net::ReadTimeout).then.to_return(headers: headers, body: accepted.to_json)
        batch.submit!
        expect(create).to have_been_requested.once
        expect(batch.reload.status).to eq("submission_unknown")
        expect(batch.provider_batch_id).to be_nil
      end

      it "treats a connection reset as a lost response" do
        create = stub_request(:post, create_url).to_raise(Errno::ECONNRESET)
        batch.submit!
        expect(create).to have_been_requested.once
        expect(batch.reload.status).to eq("submission_unknown")
      end

      [Errno::ECONNREFUSED, SocketError, Net::OpenTimeout].each do |error_class|
        it "returns the batch to pending when #{error_class} stops the connection from opening" do
          create = stub_request(:post, create_url).to_raise(error_class).then.to_return(headers: headers, body: accepted.to_json)
          expect { batch.submit! }.to raise_error(Faraday::ConnectionFailed)
          expect(batch.reload.status).to eq("pending")
          expect(batch.submission_key).to be_nil

          batch.submit!
          expect(batch.reload.provider_batch_id).to eq("accepted")
          expect(create).to have_been_requested.twice
        end
      end

      it "checks the database before a stale submit or failure after acceptance" do
        stale = batch.class.find(batch.id)
        stale_failure = batch.class.find(batch.id)
        create = stub_request(:post, create_url).to_return(headers: headers, body: accepted.to_json)
        batch.submit!
        expect { stale_failure.force_fail!(reason: "Stale worker") }.to raise_error(Raif::Errors::InvalidBatchError, /accepted as/)
        expect(batch.reload).not_to be_terminal
        expect { stale.submit! }.to raise_error(Raif::Errors::InvalidBatchError)
        expect(create).to have_been_requested.once
      end

      it "refuses to send while the claim would still be inside a transaction" do
        create = stub_request(:post, create_url).to_return(headers: headers, body: accepted.to_json)
        batch.class.transaction(requires_new: true) do
          expect { batch.submit! }.to raise_error(Raif::Errors::InvalidBatchError, /transaction/)
        end
        expect(create).not_to have_been_requested
        expect(batch.reload.status).to eq("pending")
      end

      it "joins the in-flight submission, recovers a lost response and charges one completion after retried polling" do
        stale = batch.class.find(batch.id)
        accepted_keys = []
        create = stub_request(:post, create_url).to_return do
          persisted = batch.class.find(batch.id)
          expect(persisted.status).to eq("submitting")
          expect(persisted.submission_key).to be_present
          expect(batch.class.current_transaction).not_to be_open
          accepted_keys << persisted.submission_key
          expect(stale.submit!).to be_submission_unresolved
          raise Faraday::TimeoutError
        end

        expect { batch.submit! }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
        expect(batch.reload.status).to eq("submission_unknown")
        expect(batch.llm.submit_batch!(stale)).to be_submission_unresolved
        expect(accepted_keys).to eq([batch.submission_key])
        expect(create).to have_been_requested.once
        expect(batch.submitted_at).to be_nil
        expect(batch.next_poll_at).to be_nil
        expect(task.raif_model_completion.reload.started_at).to be_nil
        expect(cost_events).to be_empty

        expect do
          batch.confirm_submission!(submission_key: batch.submission_key, provider_batch_id: "accepted")
        end.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(batch.id)
        expect(batch.reload.provider_batch_id).to eq("accepted")
        expect(task.raif_model_completion.reload.started_at).to be_present
        poll = stub_completion(provider)
        2.times { Raif::PollModelCompletionBatchJob.perform_now(batch.id) }
        expect(poll).to have_been_requested.twice
        expect(task.raif_model_completion.reload).to be_completed
        expect(cost_events.reload.count).to eq(1)
        expect(create).to have_been_requested.once
      end

      it "retains the work across worker death, stale failure, expiry and stray polling" do
        stale = batch.class.find(batch.id)
        create = stub_request(:post, create_url).to_raise(Interrupt)
        expect { batch.submit! }.to raise_error(Interrupt)
        expect(Raif::ModelCompletionBatch.submission_unresolved).to include(batch)
        expect(batch.reload.status).to eq("submitting")
        expect { batch.assert_submittable! }.to raise_error(Raif::Errors::InvalidBatchError)
        expect(batch.submitted_at).to be_nil
        expect(batch.next_poll_at).to be_nil
        expect { stale.force_fail!(reason: "No response") }.to raise_error(Raif::Errors::InvalidBatchError, /confirm_nonacceptance!/)
        batch.expire!(reason: "Timed out")
        Raif::PollModelCompletionBatchJob.perform_now(batch.id)
        expect(batch.reload.submit!).to be_submission_unresolved
        expect(batch.results_fetched_at).to be_nil
        expect(task.raif_model_completion.reload).not_to be_failed
        expect(create).to have_been_requested.once
      end

      it "keeps the provider id for reconciliation when recording acceptance fails" do
        create = stub_request(:post, create_url).to_return(headers: headers, body: accepted.to_json)
        allow(batch).to receive(:update!).and_wrap_original do |original, attributes|
          raise ActiveRecord::StatementInvalid, "local write failed" if attributes[:provider_batch_id]

          original.call(attributes)
        end

        expect { batch.submit! }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
        expect(batch.reload.status).to eq("submission_unknown")
        expect(batch.provider_response["reported_batch_id"]).to eq("accepted")
        expect(batch.provider_batch_id).to be_nil
        expect(batch.submit!).to be_submission_unresolved
        expect(create).to have_been_requested.once
      end

      it "does not poll or fetch results for a submission without an answer" do
        stub_request(:post, create_url).to_raise(Faraday::ConnectionFailed)
        batch.submit!
        expect(batch.reload).to be_submission_unresolved
        expect { batch.fetch_status! }.to raise_error(Raif::Errors::InvalidBatchError)
        expect { batch.fetch_results! }.to raise_error(Raif::Errors::InvalidBatchError)
        expect(task.raif_model_completion.reload).not_to be_failed
        expect(cost_events).to be_empty
      end

      it "allows another attempt after a definite rejection" do
        create = stub_request(:post, create_url).to_return(
          { status: 429, headers: headers, body: "{}" },
          { headers: headers, body: accepted.to_json }
        )
        expect { batch.submit! }.to raise_error(Faraday::TooManyRequestsError)
        expect(batch.reload.status).to eq("pending")
        expect(create).to have_been_requested.once
        batch.submit!
        expect(batch.reload.provider_batch_id).to eq("accepted")
        expect(create).to have_been_requested.twice
      end

      it "requires confirmation for a server error and fences off the previous attempt" do
        create = stub_request(:post, create_url).to_return({ status: 503 }, { headers: headers, body: "{}" })
        batch.submit!
        previous = batch.reload.submission_key
        expect(previous).to be_present
        expect(batch).to be_submission_unresolved
        expect(create).to have_been_requested.once
        batch.confirm_nonacceptance!(submission_key: previous)
        expect(batch.reload.status).to eq("pending")
        batch.submit!
        expect(batch.reload.submission_key).not_to eq(previous)
        expect(batch.status).to eq("submission_unknown")
        expect { batch.confirm_nonacceptance!(submission_key: previous) }.to raise_error(Raif::Errors::InvalidBatchError)
        expect do
          batch.confirm_submission!(submission_key: previous, provider_batch_id: "stale")
        end.to raise_error(Raif::Errors::InvalidBatchError)
        expect(batch.reload.provider_batch_id).to be_nil
        expect(create).to have_been_requested.twice
      end
    end
  end
end
