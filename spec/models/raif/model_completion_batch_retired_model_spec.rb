# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ModelCompletionBatch, "when its model is retired" do
  let(:creator) { FB.build(:raif_test_user) }
  let(:anthropic_key) { "anthropic_claude_4_5_haiku" }
  let(:anthropic_url) { "https://api.anthropic.com/v1/messages/batches" }
  let(:open_ai_url) { Raif.config.open_ai_base_url }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
  end

  def anthropic_batch_with_tasks(**attrs)
    batch = FB.create(:raif_model_completion_batch_anthropic, llm_model_key: anthropic_key, model_api_name: "claude-haiku-4-5")
    tasks = %w[win lose].map do |custom_id|
      Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: custom_id, creator: creator, llm_model_key: anthropic_key)
    end
    batch.update!(attrs) if attrs.any?
    [batch, tasks]
  end

  def anthropic_results_jsonl
    [
      {
        custom_id: "win",
        result: {
          type: "succeeded",
          message: {
            id: "msg_aaa", type: "message", role: "assistant",
            content: [{ type: "text", text: "A retired model's answer." }],
            usage: { input_tokens: 17, output_tokens: 12, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 }
          }
        }
      },
      { custom_id: "lose", result: { type: "errored", error: { type: "invalid_request_error", message: "Rejected" } } }
    ].map(&:to_json).join("\n")
  end

  def expect_costed_from_retired_pricing(completion, config, input_tokens:, output_tokens:)
    expected_prompt = config[:input_token_cost] * input_tokens * 0.5
    expected_output = config[:output_token_cost] * output_tokens * 0.5
    expect(completion.prompt_token_cost.to_f).to be_within(1e-6).of(expected_prompt)
    expect(completion.output_token_cost.to_f).to be_within(1e-6).of(expected_output)
  end

  describe "collecting a batch submitted before the retirement" do
    it "polls an Anthropic batch to ended, fetches its results and costs them from the retired pricing" do
      batch, (win_task, lose_task) = anthropic_batch_with_tasks(
        provider_batch_id: "msgbatch_retired", status: "submitted", submitted_at: 1.minute.ago, started_at: 1.minute.ago
      )
      config = retire_llm_key(anthropic_key)

      stub_request(:get, "#{anthropic_url}/msgbatch_retired").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          id: "msgbatch_retired",
          processing_status: "ended",
          request_counts: { processing: 0, succeeded: 1, errored: 1, canceled: 0, expired: 0 },
          results_url: "#{anthropic_url}/msgbatch_retired/results"
        }.to_json
      )
      stub_request(:get, "#{anthropic_url}/msgbatch_retired/results").to_return(status: 200, body: anthropic_results_jsonl)

      Raif::PollModelCompletionBatchJob.perform_now(batch.id)

      expect(batch.reload.status).to eq("ended")
      expect(batch.results_fetched_at).to be_present
      win = win_task.raif_model_completion.reload
      expect(win).to be_completed
      expect(win.raw_response).to eq("A retired model's answer.")
      expect_costed_from_retired_pricing(win, config, input_tokens: 17, output_tokens: 12)
      expect(lose_task.raif_model_completion.reload).to be_failed
    end

    it "fetches the results of a batch left ended without fetched results" do
      batch, (win_task, _lose_task) = anthropic_batch_with_tasks(
        provider_batch_id: "msgbatch_stranded", status: "ended", submitted_at: 1.hour.ago, started_at: 1.hour.ago,
        ended_at: 30.minutes.ago
      )
      batch.update!(provider_response: batch.provider_response.merge("results_url" => "#{anthropic_url}/msgbatch_stranded/results"))
      retire_llm_key(anthropic_key)
      stub_request(:get, "#{anthropic_url}/msgbatch_stranded/results").to_return(status: 200, body: anthropic_results_jsonl)

      Raif::PollModelCompletionBatchJob.perform_now(batch.id)

      expect(batch.reload.results_fetched_at).to be_present
      expect(win_task.raif_model_completion.reload).to be_completed
    end

    it "polls an OpenAI Responses batch to ended and fetches its results" do
      key = "open_ai_responses_gpt_4o"
      batch = FB.create(:raif_model_completion_batch_open_ai_responses, llm_model_key: key, model_api_name: "gpt-4o")
      task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "ok_id", creator: creator, llm_model_key: key)
      batch.update!(
        provider_batch_id: "batch_retired", status: "submitted", submitted_at: 1.minute.ago, started_at: 1.minute.ago,
        provider_response: { "input_file_id" => "file-in", "endpoint" => "/v1/responses" }
      )
      config = retire_llm_key(key)

      stub_request(:get, "#{open_ai_url}/batches/batch_retired").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: {
          id: "batch_retired", status: "completed", output_file_id: "file-out",
          request_counts: { total: 1, completed: 1, failed: 0 }
        }.to_json
      )
      output = {
        id: "batch_req_1",
        custom_id: "ok_id",
        response: {
          status_code: 200,
          body: {
            id: "resp_abc",
            output: [{ type: "message", content: [{ type: "output_text", text: "Still collected." }] }],
            usage: { input_tokens: 11, output_tokens: 7, total_tokens: 18 }
          }
        },
        error: nil
      }.to_json
      stub_request(:get, "#{open_ai_url}/files/file-out/content").to_return(status: 200, body: output)

      Raif::PollModelCompletionBatchJob.perform_now(batch.id)

      expect(batch.reload.results_fetched_at).to be_present
      completion = task.raif_model_completion.reload
      expect(completion).to be_completed
      expect(completion.raw_response).to eq("Still collected.")
      expect_costed_from_retired_pricing(completion, config, input_tokens: 11, output_tokens: 7)
    end
  end

  describe "expiring a batch past its max age" do
    it "cancels at the provider and fails every non-terminal child, even an invalid one" do
      batch, tasks = anthropic_batch_with_tasks(
        provider_batch_id: "msgbatch_expire", status: "in_progress", submitted_at: 2.days.ago, started_at: 2.days.ago
      )
      invalid = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "invalid", creator: creator, llm_model_key: anthropic_key)
      pending_mc, started_mc = tasks.map(&:raif_model_completion)
      started_mc.update_columns(started_at: 1.day.ago)
      invalid_mc = invalid.raif_model_completion
      invalid_mc.update_columns(long_decode_hops: 0)
      expect(invalid_mc.reload).not_to be_valid
      retire_llm_key(anthropic_key)

      cancel = stub_request(:post, "#{anthropic_url}/msgbatch_expire/cancel").to_return(
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "msgbatch_expire", processing_status: "canceling", request_counts: {} }.to_json
      )

      batch.expire!(reason: "Batch exceeded max age")

      expect(cancel).to have_been_requested
      expect(batch.reload.status).to eq("failed")
      [pending_mc, started_mc, invalid_mc].each do |mc|
        mc.reload
        expect(mc).to be_failed
        expect(mc.failure_error).to eq("Raif::ModelCompletionBatch ##{batch.id} failed")
        expect(mc.failure_reason).to eq("Batch exceeded max age")
      end
      expect(pending_mc.started_at).to be_within(1.second).of(batch.started_at)
      expect(started_mc.started_at).to be_within(1.second).of(1.day.ago)
    end
  end

  describe "submitting after the retirement" do
    it "refuses submit! and a direct submit_batch! without a request, leaving the batch pending" do
      batch, _tasks = anthropic_batch_with_tasks
      retire_llm_key(anthropic_key)

      expect { batch.submit! }.to raise_error(Raif::Errors::RetiredModelError)
      expect { Raif.llm(anthropic_key, allow_retired: true).submit_batch!(batch) }.to raise_error(Raif::Errors::RetiredModelError)
      expect(batch.reload.status).to eq("pending")
      expect(batch.provider_batch_id).to be_nil
    end

    it "refuses a batch with a child completion whose own key is retired" do
      batch, _tasks = anthropic_batch_with_tasks
      FB.create(:raif_model_completion, raif_model_completion_batch: batch, batch_custom_id: "other_model",
        llm_model_key: "anthropic_claude_5_5_haiku", model_api_name: "claude-haiku-5-5")
      retire_llm_key(:anthropic_claude_5_5_haiku)

      expect { Raif.llm(anthropic_key).submit_batch!(batch) }.to raise_error(Raif::Errors::RetiredModelError) { |error|
        expect(error.key).to eq(:anthropic_claude_5_5_haiku)
      }
      expect(batch.reload.status).to eq("pending")
    end

    it "refuses to refresh a pending batch completion" do
      batch, (task, _other) = anthropic_batch_with_tasks
      completion = task.raif_model_completion
      task.llm # memoized while the key was still registered
      retire_llm_key(anthropic_key)

      expect { Raif::Task.find(task.id).refresh_pending_model_completion!(completion) }.to raise_error(Raif::Errors::RetiredModelError)
      expect { task.refresh_pending_model_completion!(completion) }.to raise_error(Raif::Errors::RetiredModelError)
      expect(batch.reload.status).to eq("pending")
    end
  end

  describe "the provider compatibility guard" do
    it "refuses a key that now resolves to an adapter with another batch class" do
      batch = FB.create(:raif_model_completion_batch_anthropic, llm_model_key: "open_ai_gpt_4o", model_api_name: "gpt-4o",
        provider_batch_id: "msgbatch_mismatch", status: "submitted", submitted_at: 1.minute.ago)

      expect { batch.fetch_status! }.to raise_error(Raif::Errors::InvalidBatchError, /cannot collect/)
      expect { batch.submit! }.to raise_error(Raif::Errors::InvalidBatchError, /cannot collect/)
    end

    it "refuses an OpenAI batch submitted to another endpoint than the key's adapter uses" do
      batch = FB.create(:raif_model_completion_batch_open_ai_responses, llm_model_key: "open_ai_gpt_4o", model_api_name: "gpt-4o",
        provider_batch_id: "batch_mismatch", status: "submitted", submitted_at: 1.minute.ago,
        provider_response: { "endpoint" => "/v1/responses" })

      expect { batch.fetch_results! }.to raise_error(Raif::Errors::InvalidBatchError, /cannot collect/)
    end

    it "accepts a pending OpenAI batch whose endpoint is not recorded yet" do
      batch = FB.create(:raif_model_completion_batch_open_ai_completions, llm_model_key: "open_ai_gpt_4o", model_api_name: "gpt-4o")

      expect(Raif.llm(:open_ai_gpt_4o).batch_compatible?(batch)).to be(true)
    end

    it "refuses a key whose adapter has no batch support" do
      batch = FB.create(:raif_model_completion_batch_anthropic, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm",
        provider_batch_id: "msgbatch_no_batch", status: "submitted", submitted_at: 1.minute.ago)

      expect { batch.cancel! }.to raise_error(Raif::Errors::InvalidBatchError, /cannot collect/)
    end
  end
end
