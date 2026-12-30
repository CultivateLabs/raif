# frozen_string_literal: true

module Raif
  # A terminal provider status can commit before the worker fetches results
  # or dispatches the completion handler. PollModelCompletionBatchJob resumes
  # both steps under their existing locks without polling the provider again.
  # A finished batch is retried at growing intervals until it is older than
  # Raif.config.model_completion_batch_max_age.
  class ResumeStalledModelCompletionBatchPollsJob < ApplicationJob

    # Skip batches whose next_poll_at landed within this window. A poll job
    # that fires at exactly next_poll_at takes a moment to call reschedule!,
    # so a too-small grace would race the normally-firing chain. 5 minutes
    # is comfortably outside the tightest entry in the default poll schedule
    # (60s) without leaving stranded batches unattended for long.
    POLL_GRACE = 5.minutes

    def perform
      cutoff = POLL_GRACE.ago

      Raif::ModelCompletionBatch
        .stalled_polls(at: cutoff)
        .find_each do |batch|
          Raif::PollModelCompletionBatchJob.perform_later(batch.id)
          batch.defer_recovery! if batch.terminal?
          Raif.logger.info(
            "Raif::ResumeStalledModelCompletionBatchPollsJob: enqueued poll for batch ##{batch.id} " \
              "(status=#{batch.status}, next_poll_at=#{batch.next_poll_at&.iso8601 || "nil"}, " \
              "provider_batch_id=#{batch.provider_batch_id.inspect})"
          )
        rescue StandardError => e
          # Per-batch rescue so a single bad enqueue (queue-backend hiccup,
          # serialization failure) doesn't block recovery of every later batch
          # in the sweep. The next tick re-enters and retries any batch that's
          # still overdue.
          Raif.logger.error(
            "Raif::ResumeStalledModelCompletionBatchPollsJob: failed to enqueue poll for batch ##{batch.id}: #{e.class}: #{e.message}"
          )
          Raif.logger.error(e.backtrace.first(20).join("\n")) if e.backtrace.present?

          Rails.error.report(e, handled: true, severity: :error,
            context: { component: "raif_resume_stalled_model_completion_batch_polls_job", batch_id: batch.id })
        end
    end

  end
end
