# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ExpireStuckModelCompletionBatchesJob, type: :job do
  before do
    allow(Raif.config).to receive(:model_completion_batch_max_age).and_return(26.hours)
  end

  it "expires non-terminal batches whose submitted_at is older than the max age, attempting a provider-side cancel, then dispatches their handler" do
    stub_const("ExpireHandlerStub", Class.new do
      @batches = []

      class << self
        attr_reader :batches
      end

      def self.handle_batch_completion(batch)
        @batches << batch
      end
    end)

    stuck = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "in_progress",
      provider_batch_id: "msgbatch_stuck",
      submitted_at: 30.hours.ago,
      started_at: 30.hours.ago,
      completion_handler_class_name: "ExpireHandlerStub"
    )

    fresh = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "in_progress",
      provider_batch_id: "msgbatch_fresh",
      submitted_at: 5.minutes.ago,
      started_at: 5.minutes.ago,
      completion_handler_class_name: "ExpireHandlerStub"
    )

    already_done = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "ended",
      provider_batch_id: "msgbatch_done",
      submitted_at: 30.hours.ago,
      ended_at: 6.hours.ago
    )

    stuck_mc = FB.create(
      :raif_model_completion,
      raif_model_completion_batch: stuck,
      batch_custom_id: "stuck1",
      model_api_name: "claude-haiku-4-5",
      llm_model_key: "anthropic_claude_4_5_haiku"
    )

    cancel_called_for = []
    allow_any_instance_of(Raif::Llms::Anthropic).to receive(:cancel_batch!) do |_llm, batch|
      cancel_called_for << batch.id
    end

    described_class.perform_now

    expect(stuck.reload.status).to eq("failed")
    expect(stuck.failed_at).to be_present
    expect(stuck.failure_reason).to include("max_age")

    expect(stuck_mc.reload.failed?).to be(true)
    expect(stuck_mc.failure_reason).to include("max_age")

    expect(fresh.reload.status).to eq("in_progress")
    expect(already_done.reload.status).to eq("ended")

    # Best-effort provider-side cancel was issued only for the stuck batch.
    # Fresh batches aren't expired; already-terminal batches are skipped by
    # the `non_terminal` scope and wouldn't receive a cancel even if reached.
    expect(cancel_called_for).to eq([stuck.id])

    expect(ExpireHandlerStub.batches).to contain_exactly(stuck)
  end

  it "rescues per-batch so one bad handler does not block expiry of later batches" do
    bad_handler = Class.new do
      def self.handle_batch_completion(_batch)
        raise StandardError, "synthetic handler failure"
      end
    end
    good_handler = Class.new do
      @batches = []
      class << self
        attr_reader :batches
      end
      def self.handle_batch_completion(batch)
        @batches << batch
      end
    end

    stub_const("BadExpireHandlerStub", bad_handler)
    stub_const("GoodExpireHandlerStub", good_handler)

    bad_batch = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "in_progress",
      provider_batch_id: "msgbatch_bad",
      submitted_at: 30.hours.ago,
      started_at: 30.hours.ago,
      completion_handler_class_name: "BadExpireHandlerStub"
    )

    good_batch = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "in_progress",
      provider_batch_id: "msgbatch_good",
      submitted_at: 30.hours.ago,
      started_at: 30.hours.ago,
      completion_handler_class_name: "GoodExpireHandlerStub"
    )

    allow_any_instance_of(Raif::Llms::Anthropic).to receive(:cancel_batch!)
    allow(Raif.logger).to receive(:error)
    allow(Rails.error).to receive(:report)

    described_class.perform_now

    expect(Rails.error).to have_received(:report).with(
      an_object_having_attributes(message: "synthetic handler failure"),
      handled: true,
      severity: :error,
      context: { component: "raif_expire_stuck_model_completion_batches_job", batch_id: bad_batch.id }
    ).once

    # Both batches should have expired locally despite the bad handler raising.
    expect(bad_batch.reload.status).to eq("failed")
    expect(good_batch.reload.status).to eq("failed")

    # The good handler still ran for its own batch.
    expect(GoodExpireHandlerStub.batches).to contain_exactly(good_batch)

    # The failure was logged with the bad batch's id.
    expect(Raif.logger).to have_received(:error)
      .with(a_string_matching(/failed to expire batch ##{bad_batch.id}.*synthetic handler failure/))
  end

  describe "a submission the provider never confirmed" do
    let(:handled) { [] }
    let(:completion) { batch.raif_model_completions.sole }
    let(:batch) { build_batch(started_at: 61.minutes.ago) }

    before do
      handled_ids = handled
      stub_const("UnconfirmedHandlerStub", Class.new do
        define_singleton_method(:handle_batch_completion) { |batch| handled_ids << [batch.id, batch.status] }
      end)
    end

    def build_batch(started_at:, status: "submission_unknown")
      FB.create(
        :raif_model_completion_batch_anthropic,
        status: status,
        provider_response: { "submission_key" => "key", "submission_started_at" => started_at.iso8601(6) },
        completion_handler_class_name: "UnconfirmedHandlerStub"
      ).tap do |created|
        FB.create(:raif_model_completion, raif_model_completion_batch: created, batch_custom_id: "one",
          model_api_name: "claude-haiku-4-5", llm_model_key: "anthropic_claude_4_5_haiku")
      end
    end

    %w[submitting submission_unknown].each do |status|
      it "fails a #{status} batch after the timeout and runs its handler once, without calling the provider" do
        batch.update!(status: status)
        expect_any_instance_of(Raif::Llms::Anthropic).not_to receive(:cancel_batch!)

        2.times { described_class.perform_now }

        expect(batch.reload).to have_attributes(status: "failed", failure_reason: /did not confirm the batch within 1 hour/)
        expect(batch.submission_key).to eq("key")
        expect(completion).to be_failed
        expect(handled).to eq([[batch.id, "failed"]])
      end
    end

    it "waits for a submission still inside the timeout, however long ago the batch was created" do
      recent = build_batch(started_at: 59.minutes.ago)
      recent.update_columns(created_at: 3.days.ago, updated_at: 3.days.ago)

      described_class.perform_now

      expect(recent.reload.status).to eq("submission_unknown")
      expect(handled).to be_empty
    end

    it "uses the last update when the start time was not recorded" do
      batch.update_columns(provider_response: { "submission_key" => "key" }, updated_at: 2.hours.ago)
      described_class.perform_now
      expect(batch.reload.status).to eq("failed")
    end

    it "keeps waiting when the timeout is nil" do
      batch
      allow(Raif.config).to receive(:model_completion_batch_submission_timeout).and_return(nil)
      described_class.perform_now
      expect(batch.reload.status).to eq("submission_unknown")
    end

    it "commits the failure before the handler runs, and runs a handler that raised again on the next run" do
      batch
      allow(Rails.error).to receive(:report)
      allow(UnconfirmedHandlerStub).to receive(:handle_batch_completion).and_raise(StandardError, "synthetic handler failure")
      described_class.perform_now
      expect(batch.reload).to have_attributes(status: "failed", handler_dispatched_at: nil)
      expect(completion.reload).to be_failed
      expect(Rails.error).to have_received(:report).once

      allow(UnconfirmedHandlerStub).to receive(:handle_batch_completion).and_call_original
      2.times { described_class.perform_now }
      expect(handled).to eq([[batch.id, "failed"]])
    end

    it "stops running a raising handler once the batch failed longer ago than the max age" do
      batch.update!(status: "failed", failed_at: 27.hours.ago, results_fetched_at: 27.hours.ago)
      described_class.perform_now
      expect(handled).to be_empty
    end

    it "does not run the handler of a pending batch the host app failed itself" do
      batch.confirm_nonacceptance!(submission_key: "key")
      batch.force_fail!(reason: "Host app gave up")
      described_class.perform_now
      expect(handled).to be_empty
    end

    it "follows the batch instead when the provider returned an ID that was never saved" do
      batch.update!(provider_response: batch.provider_response.merge("reported_batch_id" => "msgbatch_known"))

      expect { described_class.perform_now }.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(batch.id)

      expect(batch.reload).to have_attributes(status: "submitted", provider_batch_id: "msgbatch_known", next_poll_at: be_present)
      expect(completion).not_to be_failed
      expect(handled).to be_empty
    end

    it "gives up when the reported ID is not usable" do
      batch.update!(provider_response: batch.provider_response.merge("reported_batch_id" => "../not an id"))
      described_class.perform_now
      expect(batch.reload).to have_attributes(status: "failed", provider_batch_id: nil)
      expect(handled).to eq([[batch.id, "failed"]])
    end

    it "does not fail a batch confirmed after the sweep loaded it" do
      stale = Raif::ModelCompletionBatch.find(batch.id)
      batch.confirm_submission!(submission_key: "key", provider_batch_id: "accepted")
      stale.expire_unconfirmed_submission!(timeout: 1.hour)
      expect(batch.reload).to have_attributes(status: "submitted", provider_batch_id: "accepted")
      expect(handled).to be_empty
    end
  end

  it "still expires the batch locally when the provider-side cancel raises" do
    stub_const("ExpireHandlerStub", Class.new do
      def self.handle_batch_completion(_batch); end
    end)

    stuck = FB.create(
      :raif_model_completion_batch_anthropic,
      status: "in_progress",
      provider_batch_id: "msgbatch_stuck",
      submitted_at: 30.hours.ago,
      started_at: 30.hours.ago,
      completion_handler_class_name: "ExpireHandlerStub"
    )

    allow_any_instance_of(Raif::Llms::Anthropic).to receive(:cancel_batch!).and_raise(StandardError, "anthropic 503")
    allow(Raif.logger).to receive(:warn)

    described_class.perform_now

    expect(stuck.reload.status).to eq("failed")
    expect(Raif.logger).to have_received(:warn).with(a_string_matching(/best-effort provider-side cancel failed/))
  end
end
