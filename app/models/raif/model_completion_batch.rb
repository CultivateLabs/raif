# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_model_completion_batches
#
#  id                            :bigint           not null, primary key
#  completion_handler_class_name :string
#  creator_type                  :string
#  ended_at                      :datetime
#  failed_at                     :datetime
#  failure_error                 :string
#  failure_reason                :text
#  handler_dispatched_at         :datetime
#  llm_model_key                 :string           not null
#  metadata                      :jsonb
#  model_api_name                :string           not null
#  next_poll_at                  :datetime
#  output_token_cost             :decimal(10, 6)
#  prompt_token_cost             :decimal(10, 6)
#  provider_response             :jsonb
#  request_counts                :jsonb
#  results_fetched_at            :datetime
#  started_at                    :datetime
#  status                        :string           default("pending"), not null
#  submitted_at                  :datetime
#  total_cost                    :decimal(10, 6)
#  type                          :string           not null
#  created_at                    :datetime         not null
#  updated_at                    :datetime         not null
#  creator_id                    :bigint
#  provider_batch_id             :string
#
# Indexes
#
#  index_raif_model_completion_batches_on_creator            (creator_type,creator_id)
#  index_raif_model_completion_batches_on_next_poll_at       (next_poll_at)
#  index_raif_model_completion_batches_on_provider_batch_id  (provider_batch_id)
#  index_raif_model_completion_batches_on_status             (status)
#  index_raif_model_completion_batches_on_submitted_at       (submitted_at)
#  index_raif_model_completion_batches_on_type               (type)
#
module Raif
  class ModelCompletionBatch < Raif::ApplicationRecord
    UNRESOLVED_SUBMISSION_STATUSES = %w[submitting submission_unknown].freeze
    TERMINAL_STATUSES = %w[ended canceled expired failed].freeze
    STATUSES = ["pending", *UNRESOLVED_SUBMISSION_STATUSES, "submitted", "in_progress", *TERMINAL_STATUSES].freeze

    belongs_to :creator, polymorphic: true, optional: true

    has_many :raif_model_completions,
      class_name: "Raif::ModelCompletion",
      foreign_key: :raif_model_completion_batch_id,
      inverse_of: :raif_model_completion_batch,
      dependent: :nullify

    validates :type, presence: true
    validates :llm_model_key, presence: true
    validates :model_api_name, presence: true
    validates :status, presence: true, inclusion: { in: STATUSES }

    after_initialize -> { self.metadata ||= {} }
    after_initialize -> { self.provider_response ||= {} }
    after_initialize -> { self.request_counts ||= {} }

    # Keep the poll deadline in the same write as acceptance. A worker can
    # stop after this transaction commits and before it reaches the queue.
    before_update :stamp_first_poll, if: -> { @auto_poll && will_save_change_to_provider_batch_id? && provider_batch_id.present? }

    scope :pending, -> { where(status: "pending") }
    scope :submission_unresolved, -> { where(status: UNRESOLVED_SUBMISSION_STATUSES) }
    scope :submitted, -> { where(status: "submitted") }
    scope :in_progress, -> { where(status: "in_progress") }
    scope :ended, -> { where(status: "ended") }
    scope :failed, -> { where(status: "failed") }
    scope :terminal, -> { where(status: TERMINAL_STATUSES) }
    scope :non_terminal, -> { where.not(status: TERMINAL_STATUSES) }
    scope :due_for_poll, ->(at: Time.current) { where(status: %w[submitted in_progress], next_poll_at: ..at) }

    scope :stalled_polls, ->(at:) do
      finished = terminal.where(next_poll_at: ..at)
        .where("COALESCE(ended_at, failed_at, submitted_at) > ?", Raif.config.model_completion_batch_max_age.ago)
      due_for_poll(at: at)
        .or(finished.where(results_fetched_at: nil))
        .or(finished.where(handler_dispatched_at: nil).where.not(completion_handler_class_name: [nil, ""]))
        .where.not(provider_batch_id: [nil, ""])
    end

    def terminal?
      TERMINAL_STATUSES.include?(status)
    end

    def successful?
      status == "ended"
    end

    # @param allow_retired [Boolean] also resolve a retired key, for a batch
    #   submitted before its model was retired.
    # @raise [Raif::Errors::InvalidBatchError] when the key resolves to an adapter
    #   that cannot submit or collect this batch
    def llm(allow_retired: false)
      llm = Raif.llm(llm_model_key.to_sym, allow_retired: allow_retired)
      assert_compatible_llm!(llm)
      llm
    end

    # Convenience accessor for batches whose children were produced via
    # Raif::Task.build_for_batch (the typical case). Returns the Raif::Task
    # records attached to this batch through their child Raif::ModelCompletions.
    #
    # Heterogeneous batches that mix Raif::Task producers with raw
    # Raif::Llm#build_pending_model_completion producers will see only the
    # Raif::Task subset here; use raif_model_completions for full coverage.
    def tasks
      Raif::Task.where(
        id: raif_model_completions.where(source_type: "Raif::Task").select(:source_id)
      )
    end

    # Attaches an existing Raif::Task to this batch as a pending child
    # completion through Raif::Task#prepare_for_batch!, which saves the task if
    # it is unsaved, populates its prompts, and builds the pending
    # Raif::ModelCompletion. A task with no llm_model_key takes this batch's;
    # one with a different key raises ArgumentError.
    #
    # Pair with Raif::Llm#create_batch when the producer constructs tasks
    # outside of the batch (composing them in a loop, in a service object,
    # etc.). For the one-call shortcut – build + save + attach in a single
    # call – use Raif::Task.build_for_batch instead.
    #
    # @param task [Raif::Task]
    # @param batch_custom_id [String, nil] unique-within-batch identifier;
    #   defaults to "raif_task_<task.id>".
    # @return [Raif::Task] the same task, now attached to this batch.
    def add_task(task, batch_custom_id: nil)
      task.prepare_for_batch!(batch: self, batch_custom_id: batch_custom_id)
      task
    end

    # Consumer-facing API: ask the batch to do its provider's work.
    #
    # Each method delegates to the LLM provider's SupportsBatchInference
    # implementation. The provider-side methods (Raif::Llm#submit_batch!,
    # #fetch_batch_status!, #fetch_batch_results!, #cancel_batch!) are the
    # contract every batch-capable provider implements; these façades are
    # how callers actually invoke them.

    # Submits the batch to the provider and (by default) enqueues
    # Raif::PollModelCompletionBatchJob so the polling chain starts on its
    # own. Pass enqueue_poll: false if your host app is driving its own
    # poll scheduler off the Raif::ModelCompletionBatch.due_for_poll scope.
    #
    # A returned batch may still be awaiting confirmation. Check
    # #submission_unresolved? before attempting any fallback.
    #
    # @param enqueue_poll [Boolean] whether to auto-enqueue the polling job
    # @return [Raif::ModelCompletionBatch] self
    def submit!(enqueue_poll: true)
      with_initial_poll(enqueue_poll) { llm.submit_batch!(self) }
    end

    def submission_key
      provider_response["submission_key"]
    end

    def submission_started_at
      Time.zone.parse(provider_response["submission_started_at"].to_s) || updated_at
    end

    def submission_unresolved?
      UNRESOLVED_SUBMISSION_STATUSES.include?(status)
    end

    # Use the key from the attempt you verified. A different attempt may
    # already be in flight by the time the operator records the outcome.
    def confirm_nonacceptance!(submission_key:)
      with_lock do
        verify_submission_key!(submission_key)
        update!(status: "pending", provider_response: provider_response.except(
          "submission_key", "submission_started_at", "submission_error", "reported_batch_id", "input_file_id"
        ))
      end
      self
    end

    def confirm_submission!(submission_key:, provider_batch_id:, enqueue_poll: true, status: "submitted", request_counts: {}, provider_response: {})
      unless provider_batch_id.is_a?(String) && provider_batch_id.match?(/\A[[:alnum:]_-][[:alnum:]_.~-]*\z/)
        raise Raif::Errors::InvalidBatchError, "Batch ##{id} requires a provider batch id"
      end

      with_initial_poll(enqueue_poll) do
        confirmed = with_lock do
          verify_submission_key!(submission_key)
          submitted_at = Time.current
          update!(
            provider_batch_id: provider_batch_id, status: status, submitted_at: submitted_at, started_at: submitted_at,
            provider_response: self.provider_response.merge(provider_response), request_counts: request_counts
          )
          raif_model_completions.where(started_at: nil).update_all(started_at: submitted_at)
        end
        raise Raif::Errors::InvalidBatchError, "Batch ##{id} confirmation rolled back" unless confirmed

        self
      end
    end

    # Stamps next_poll_at and enqueues the first Raif::PollModelCompletionBatchJob
    # using the first entry of Raif.config.model_completion_batch_poll_schedule.
    # Called by #submit! by default; can also be invoked manually if a host
    # opted out of auto-enqueue (#submit!(enqueue_poll: false)) and wants to
    # start polling later.
    #
    # Guards against being called on a batch that hasn't been submitted yet
    # (no provider_batch_id, so the polling job's fetch_batch_status! would
    # 404 and burn the entire poll schedule until max_age expiry) or that's
    # already terminal (nothing to poll for). Raises Raif::Errors::InvalidBatchError
    # so a misordered call surfaces immediately instead of silently scheduling
    # a doomed poll chain.
    def enqueue_first_poll!
      if provider_batch_id.blank?
        raise Raif::Errors::InvalidBatchError,
          "Raif::ModelCompletionBatch ##{id}#enqueue_first_poll! requires provider_batch_id; " \
            "call submit! (or llm.submit_batch!(batch)) first."
      end
      if terminal?
        raise Raif::Errors::InvalidBatchError,
          "Raif::ModelCompletionBatch ##{id}#enqueue_first_poll! refusing to schedule a poll " \
            "for a terminal batch (status=#{status})."
      end

      stamp_first_poll
      update_column(:next_poll_at, next_poll_at)
      enqueue_scheduled_poll!
    end

    def fetch_status!
      llm(allow_retired: true).fetch_batch_status!(self)
    end

    def fetch_results!
      llm(allow_retired: true).fetch_batch_results!(self)
    end

    # Asks the provider to cancel the batch. Cancellation is asynchronous on
    # both Anthropic and OpenAI: the provider acknowledges with a transitional
    # status and the next poll picks up the final canceled state. The polling
    # job then routes the canceled batch through the same finalize/dispatch
    # path as any other terminal status, force-failing remaining children.
    def cancel!
      llm(allow_retired: true).cancel_batch!(self)
    end

    def assert_submitted!
      return if provider_batch_id.present? && !submission_unresolved?

      raise Raif::Errors::InvalidBatchError, "Batch ##{id} has no confirmed provider_batch_id"
    end

    # Idempotency guard for batch submission. Raises Raif::Errors::InvalidBatchError
    # if the batch already has a provider_batch_id or has moved past `pending`,
    # so a duplicate batch.submit! / llm.submit_batch!(batch) call cannot create
    # a second provider-side batch and orphan the first one. Called by every
    # provider's #submit_batch! at the top of the method.
    def assert_submittable!
      return if status == "pending" && provider_batch_id.blank?

      raise Raif::Errors::InvalidBatchError,
        "Raif::ModelCompletionBatch ##{id} is not submittable: status=#{status}, " \
          "provider_batch_id=#{provider_batch_id.inspect}."
    end

    # Called from SupportsBatchInference#submittable_batch_completions before
    # #assert_submittable!, so overriding #assert_submittable! does not skip it.
    def assert_model_not_retired!
      Raif.ensure_llm_key_not_retired!(llm_model_key)
    end

    # Resolves and invokes the batch's completion handler, if one is configured.
    # The handler class must implement `.handle_batch_completion(batch)`.
    #
    # Idempotent via handler_dispatched_at: once a successful run finishes, future
    # callers (the polling job's terminal-batch path, the safety sweep, an
    # ActiveJob retry of either) skip the dispatch. If the handler raises,
    # handler_dispatched_at stays NULL so a future caller can re-dispatch --
    # without that retry path the polling job's `return if batch.terminal?`
    # guard would silently swallow handler-raised errors and the consumer's
    # on_batch_completion block would never run.
    #
    # At-most-once across concurrent callers: the guard + handler invocation +
    # timestamp write are wrapped in #with_lock so a normal poll job racing
    # with the safety sweep (or a resume-stalled poll) cannot both pass the
    # blank-handler_dispatched_at check and run the handler twice. Cheap
    # callers still short-circuit before taking the lock.
    def dispatch_completion_handler!
      return if handler_dispatched_at.present?
      return if completion_handler_class_name.blank?
      # Local-side resolution must be complete before the handler runs --
      # otherwise the handler would dispatch against child completions that
      # haven't been hydrated with their provider results yet, which is how
      # batches got silently stranded under the prior code path.
      return if results_fetched_at.blank?

      handler = completion_handler_class_name.safe_constantize
      if handler.blank?
        Raif.logger.error(
          "Raif::ModelCompletionBatch##{id} has completion_handler_class_name=#{completion_handler_class_name.inspect} " \
            "which could not be resolved to a class. Skipping handler dispatch."
        )
        return
      end

      with_lock do
        # Re-check under lock: another worker may have dispatched between our
        # early-return check above and lock acquisition.
        return if handler_dispatched_at.present?

        handler.handle_batch_completion(self)
        update_column(:handler_dispatched_at, Time.current)
      end
    end

    # True once submitted_at is older than Raif.config.model_completion_batch_max_age.
    # Used by the polling and expire-stuck jobs to decide when to force-fail a batch
    # that the provider hasn't finalized in time.
    def max_age_exceeded?
      return false if submitted_at.blank?

      Time.current - submitted_at >= Raif.config.model_completion_batch_max_age
    end

    # Called by the polling job once the batch reaches a terminal status. On
    # `ended` (successful), fetches per-entry results from the provider. On the
    # other terminal statuses (canceled / expired / failed), force-fails every
    # still-pending child completion since there are no per-entry results to
    # collect.
    #
    # Idempotent via results_fetched_at: once a successful run finishes, future
    # callers (the poll job's terminal-at-top path, the safety sweep, an
    # ActiveJob retry of either) skip the provider round-trip. If
    # fetch_results! raises mid-stream, results_fetched_at stays NULL so a
    # subsequent finalize! call retries the fetch -- this is how the
    # poll chain self-heals from transient provider errors on the results
    # endpoint without permanently stranding the child completions.
    #
    # At-most-once across concurrent callers: the guard + fetch + stamp are
    # wrapped in #with_lock so a normal poll job racing with the safety
    # sweep (or a resume-stalled poll) cannot both pass the blank-
    # results_fetched_at check and double-call fetch_results!. Cheap callers
    # still short-circuit before taking the lock.
    def finalize!
      return if results_fetched_at.present?

      with_lock do
        # Re-check under lock: another worker may have hydrated results
        # between our early-return check above and lock acquisition.
        return if results_fetched_at.present?

        if successful?
          fetch_results!
          update_column(:results_fetched_at, Time.current)
        else
          # force_fail! sets results_fetched_at inside its transaction so the
          # success/failure paths converge on the same on-disk signal.
          force_fail!(reason: "Batch ended with status: #{status}")
        end
      end
    end

    # Used by the expiry paths (the polling job's max_age_exceeded? branch and
    # Raif::ExpireStuckModelCompletionBatchesJob) when *we* decide to give up
    # on a batch the provider hasn't finalized yet. Distinct from
    # #force_fail!, which only flips local state -- this method also issues a
    # best-effort provider-side cancel so we don't keep paying for batch
    # results we've stopped reading and don't keep occupying the provider's
    # per-org concurrent-batch quota.
    #
    # Cancellation is best-effort: if it fails (5xx, network, auth, etc.) we
    # log and continue, because the local force-fail still has to happen so
    # any waiting workflow can advance. A still-running provider-side batch
    # will eventually self-finalize via the provider's own timer; the worst
    # case is paying for results we discard.
    #
    # Skips the cancel call entirely when the batch is already terminal (the
    # provider's done with it) or hasn't been submitted yet (no
    # provider_batch_id to cancel).
    def expire!(reason:)
      known_provider_id = provider_batch_id
      if !terminal? && provider_batch_id.present?
        begin
          llm(allow_retired: true).cancel_batch!(self)
        rescue StandardError => e
          Raif.logger.warn(
            "Raif::ModelCompletionBatch ##{id} best-effort provider-side cancel failed " \
              "while expiring: #{e.class}: #{e.message}. Continuing with local force-fail; " \
              "the provider-side batch may still complete and be billed."
          )
        end
      end

      with_lock do
        # A successful poll can win the race with expiry before fetching
        # results. Failing here would mark those results as fetched.
        next if successful? || submission_unresolved? || provider_batch_id != known_provider_id

        fail_unfinished!(reason)
      end
    end

    # Gives up on a batch the provider never confirmed accepting. When the provider
    # did return an ID and only saving it failed, follows that batch instead, since
    # running the work again would pay for it twice.
    def expire_unconfirmed_submission!(timeout:)
      with_lock do
        next unless submission_unresolved? && submission_started_at <= timeout.ago
        next if confirm_reported_batch!

        fail_unfinished!("The provider did not confirm the batch within #{timeout.inspect}")
      end
    end

    # Marks every non-terminal child completion as failed and sets the batch to
    # `failed` (preserving an already-terminal status, e.g. `canceled`). Idempotent:
    # children already completed or failed are skipped.
    #
    # Wrapped in a transaction so a partial failure mid-iteration rolls back the
    # batch-status update too. Without this, an exception while flipping
    # children would leave the batch terminal and prevent the polling/expire
    # jobs from re-entering this path on a future run.
    #
    # Local-only: does not touch the provider. Use #expire! when expiring a
    # batch the provider hasn't finalized yet, so the provider-side batch is
    # canceled on a best-effort basis.
    #
    # @raise [Raif::Errors::InvalidBatchError] when the provider may have accepted
    #   the batch, or another process recorded its acceptance after this record was
    #   loaded. Failing it then could lead a caller to run billed work again.
    def force_fail!(reason:)
      known_provider_id = provider_batch_id
      with_lock do
        if submission_unresolved?
          raise Raif::Errors::InvalidBatchError,
            "Batch ##{id} may have been accepted (status=#{status}). Call confirm_nonacceptance! or confirm_submission! first."
        end
        if provider_batch_id != known_provider_id
          raise Raif::Errors::InvalidBatchError, "Batch ##{id} was accepted as #{provider_batch_id.inspect} after this record was loaded"
        end

        fail_unfinished!(reason)
      end
    end

    # Spaces out the recovery sweep's attempts on a finished batch: each wait is as
    # long as the time since it finished, so a lasting failure is retried a few times.
    def defer_recovery!
      finished_at = ended_at || failed_at || submitted_at
      update_column(:next_poll_at, Time.current + (Time.current - finished_at))
    end

    # Aggregates total_cost / prompt_token_cost / output_token_cost from child completions
    # after results have been applied. Should be called by the polling job once
    # all children have been finalized.
    def recalculate_costs!
      if raif_model_completions.empty?
        Raif.logger.warn(
          "Raif::ModelCompletionBatch ##{id}#recalculate_costs! skipped: no child raif_model_completions to aggregate"
        )
        return
      end

      # Three .sum calls instead of one Arel-flavored pick. The dataset is bounded
      # by batch size and these only run once per batch finalization, so the extra
      # round-trips are immaterial and the call is much easier to read.
      prompt_sum = raif_model_completions.sum(:prompt_token_cost)
      output_sum = raif_model_completions.sum(:output_token_cost)
      total_sum = raif_model_completions.sum(:total_cost)

      # ActiveRecord's .sum returns 0 (not nil) when every row's column is NULL.
      # Skip the write if everything is zero so we don't null-out manually-set
      # batch-level cost values from the host (rare, but cheap to guard).
      if prompt_sum.zero? && output_sum.zero? && total_sum.zero?
        Raif.logger.warn(
          "Raif::ModelCompletionBatch ##{id}#recalculate_costs! skipped: every child completion's " \
            "prompt_token_cost / output_token_cost / total_cost is NULL or zero"
        )
        return
      end

      update_columns(
        prompt_token_cost: prompt_sum,
        output_token_cost: output_sum,
        total_cost: total_sum,
        updated_at: Time.current
      )
    end

  private

    def confirm_reported_batch!
      reported_id = provider_response["reported_batch_id"]
      return false if reported_id.blank?

      confirm_submission!(submission_key: submission_key, provider_batch_id: reported_id)
      true
    rescue Raif::Errors::InvalidBatchError
      # An ID that fails the format check can never be polled.
      false
    end

    def fail_unfinished!(reason)
      reason_str = reason.to_s.truncate(255)

      unless terminal?
        update!(status: "failed", failed_at: Time.current, failure_reason: reason_str)
      end

      raif_model_completions.each do |mc|
        mc.reload
        next if mc.completed? || mc.failed?

        mc.failure_error = "Raif::ModelCompletionBatch ##{id} #{status}"
        mc.failure_reason = reason_str
        mc.started_at = started_at if mc.started_at.nil? && started_at.present?
        mc.failed_at = Time.current
        # Skips validation so a child that no longer validates still fails.
        mc.save!(validate: false)
      end

      update_column(:results_fetched_at, Time.current) if results_fetched_at.blank?
    end

    def with_initial_poll(enabled)
      outer_poll = @auto_poll
      return yield if outer_poll || !enabled

      @auto_poll = true
      result = yield
      ActiveRecord.after_all_transactions_commit { enqueue_scheduled_poll! } if provider_batch_id.present?
      result
    ensure
      @auto_poll = outer_poll
    end

    def stamp_first_poll
      delay = Array(Raif.config.model_completion_batch_poll_schedule).first || 1.minute
      self.next_poll_at = terminal? ? Time.current : delay.from_now
    end

    def enqueue_scheduled_poll!
      assert_submitted!
      if terminal?
        Raif::PollModelCompletionBatchJob.perform_later(id)
      else
        Raif::PollModelCompletionBatchJob.set(wait_until: next_poll_at).perform_later(id)
      end
    end

    def verify_submission_key!(key)
      return if submission_unresolved? && provider_batch_id.blank? && key.present? && key == submission_key

      raise Raif::Errors::InvalidBatchError, "Batch ##{id} has no matching unresolved submission"
    end

    def assert_compatible_llm!(llm)
      return if llm.class.supports_batch_inference? && llm.batch_compatible?(self)

      raise Raif::Errors::InvalidBatchError,
        "#{self.class.name} ##{id} uses #{llm_model_key}, which resolves to #{llm.class.name}; " \
          "that adapter cannot collect or submit this batch."
    end
  end
end
