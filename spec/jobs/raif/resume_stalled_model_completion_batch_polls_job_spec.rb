# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ResumeStalledModelCompletionBatchPollsJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  describe "#perform" do
    it "enqueues a poll job for non-terminal batches whose next_poll_at is past the grace window" do
      stalled = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_stalled",
        submitted_at: 1.hour.ago,
        started_at: 1.hour.ago,
        next_poll_at: 30.minutes.ago
      )

      expect do
        described_class.perform_now
      end.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(stalled.id)
    end

    it "resumes an interrupted completion handler without refetching results" do
      handler = Class.new do
        def self.handle_batch_completion(_batch)
        end
      end
      stub_const("RecoverableBatchHandler", handler)
      allow(handler).to receive(:handle_batch_completion)
      batch = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "ended",
        provider_batch_id: "accepted",
        submitted_at: 1.hour.ago,
        results_fetched_at: 20.minutes.ago,
        next_poll_at: 30.minutes.ago,
        completion_handler_class_name: handler.name
      )

      2.times { perform_enqueued_jobs { described_class.perform_now } }

      expect(batch.reload.handler_dispatched_at).to be_present
      expect(handler).to have_received(:handle_batch_completion).with(batch).once
    end

    it "retries a handler that keeps failing at growing intervals, then stops" do
      handler = Class.new do
        def self.handle_batch_completion(_batch)
          raise "still broken"
        end
      end
      stub_const("BrokenBatchHandler", handler)
      allow(handler).to receive(:handle_batch_completion).and_call_original
      finished_at = Time.current
      FB.create(
        :raif_model_completion_batch_anthropic,
        status: "ended", provider_batch_id: "accepted", submitted_at: 1.hour.ago, ended_at: finished_at,
        results_fetched_at: finished_at, next_poll_at: finished_at, completion_handler_class_name: handler.name
      )

      attempts = []
      (0..(30 * 12)).each do |tick|
        travel_to(finished_at + (tick * 5).minutes) do
          described_class.perform_now
          next if enqueued_jobs.empty?

          attempts << tick * 5
          expect { perform_enqueued_jobs }.to raise_error("still broken")
        end
      end

      expect(attempts.size).to be_between(5, 10)
      expect(attempts.each_cons(2).map { |a, b| b - a }).to eq(attempts.each_cons(2).map { |a, b| b - a }.sort)
      expect(attempts.last).to be < 26 * 60
      expect(handler).to have_received(:handle_batch_completion).exactly(attempts.size).times
    end

    it "leaves unfinished work on batches past the maximum age alone" do
      FB.create(
        :raif_model_completion_batch_anthropic,
        status: "ended", provider_batch_id: "old", submitted_at: 3.months.ago, ended_at: 3.months.ago,
        next_poll_at: 3.months.ago, completion_handler_class_name: "RemovedHandler"
      )

      expect { described_class.perform_now }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
    end

    it "skips unresolved attempts and batches without a confirmed id even with a stale poll time" do
      %w[submitting submission_unknown submitted].each do |status|
        FB.create(:raif_model_completion_batch_anthropic, status: status, next_poll_at: 15.minutes.ago)
      end

      expect { described_class.perform_now }.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob)
    end

    it "skips terminal batches with results and no pending handler" do
      ended = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "ended",
        provider_batch_id: "msgbatch_ended",
        submitted_at: 1.hour.ago,
        ended_at: 30.minutes.ago,
        results_fetched_at: 20.minutes.ago,
        next_poll_at: 30.minutes.ago
      )

      expect do
        described_class.perform_now
      end.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(ended.id)
    end

    it "skips batches whose next_poll_at is in the future" do
      not_yet_due = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_future",
        submitted_at: 5.minutes.ago,
        started_at: 5.minutes.ago,
        next_poll_at: 2.minutes.from_now
      )

      expect do
        described_class.perform_now
      end.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(not_yet_due.id)
    end

    it "skips batches whose next_poll_at is in the past but within the grace window" do
      within_grace = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_grace",
        submitted_at: 10.minutes.ago,
        started_at: 10.minutes.ago,
        next_poll_at: 30.seconds.ago
      )

      expect do
        described_class.perform_now
      end.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(within_grace.id)
    end

    it "skips batches with a null next_poll_at (never scheduled)" do
      no_poll = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_nopoll",
        submitted_at: 1.hour.ago,
        started_at: 1.hour.ago,
        next_poll_at: nil
      )

      expect do
        described_class.perform_now
      end.not_to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(no_poll.id)
    end

    it "rescues per-batch so a single enqueue failure does not block recovery of later batches" do
      first = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_bad",
        submitted_at: 1.hour.ago,
        started_at: 1.hour.ago,
        next_poll_at: 30.minutes.ago
      )
      second = FB.create(
        :raif_model_completion_batch_anthropic,
        status: "in_progress",
        provider_batch_id: "msgbatch_good",
        submitted_at: 1.hour.ago,
        started_at: 1.hour.ago,
        next_poll_at: 29.minutes.ago
      )

      # find_each iterates ordered by primary key, so `first` is processed
      # before `second`. Stub perform_later to raise for the first batch only.
      allow(Raif::PollModelCompletionBatchJob).to receive(:perform_later).and_call_original
      allow(Raif::PollModelCompletionBatchJob).to receive(:perform_later).with(first.id).and_raise(StandardError, "synthetic queue failure")
      allow(Raif.logger).to receive(:error)
      allow(Rails.error).to receive(:report)

      expect do
        described_class.perform_now
      end.to have_enqueued_job(Raif::PollModelCompletionBatchJob).with(second.id)

      expect(Rails.error).to have_received(:report).with(
        an_object_having_attributes(message: "synthetic queue failure"),
        handled: true,
        severity: :error,
        context: { component: "raif_resume_stalled_model_completion_batch_polls_job", batch_id: first.id }
      ).once

      expect(Raif.logger).to have_received(:error)
        .with(a_string_matching(/failed to enqueue poll for batch ##{first.id}.*synthetic queue failure/))
    end
  end
end
