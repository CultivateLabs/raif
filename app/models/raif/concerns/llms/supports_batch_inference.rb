# frozen_string_literal: true

# Mixed into LLM provider classes (e.g. Raif::Llms::Anthropic, Raif::Llms::OpenAiBase)
# that can submit work to the provider's Batch API in exchange for a discounted rate.
#
# The contract is intentionally narrow: a provider implementation must know how to
# (1) submit a Raif::ModelCompletionBatch holding pending Raif::ModelCompletion children,
# (2) poll the provider for status, (3) fetch and apply per-entry results, and
# (4) name the Raif::ModelCompletionBatches subclass that should back its batches.
# Provider-side cancellation (#cancel_batch!) is opt-in.
#
# Submission orchestration: Raif::ModelCompletionBatch#submit! enqueues
# Raif::PollModelCompletionBatchJob automatically; the job self-reschedules
# until the batch reaches a terminal status, at which point it dispatches
# the batch's completion handler.
#
# Producers: in v1, Raif::Task is the only built-in producer for batch entries
# (via Raif::Task.build_for_batch / Raif::Task#prepare_for_batch!). The
# pipeline itself (poll, finalize, dispatch handler) is producer-agnostic.
# Other call sites that want to attach Raif::ModelCompletion records to a
# batch can call Raif::Llm#build_pending_model_completion directly with
# batch_custom_id: set to a unique-within-batch identifier; the rest of the
# pipeline does not care where the completion came from.
module Raif::Concerns::Llms::SupportsBatchInference
  extend ActiveSupport::Concern

  class_methods do
    def supports_batch_inference?
      true
    end
  end

  # The Raif::ModelCompletionBatches::* STI subclass that holds batches submitted to this provider.
  # @return [Class]
  def batch_class
    raise NotImplementedError, "#{self.class.name} must implement #batch_class"
  end

  # Convenience: creates and persists a Raif::ModelCompletionBatch sized to this
  # LLM. Saves callers from having to know the provider's batch subclass or
  # repeat the LLM model key / api_name.
  #
  # All other batch attributes (creator, completion_handler_class_name,
  # metadata, ...) are forwarded.
  #
  # @return [Raif::ModelCompletionBatch] a persisted batch in the `pending` state
  def create_batch(**attrs)
    batch_class.create!(
      llm_model_key: key.to_s,
      model_api_name: api_name,
      **attrs
    )
  end

  # Whether this adapter can submit and collect the given batch.
  # @param batch [Raif::ModelCompletionBatch]
  def batch_compatible?(batch)
    batch.is_a?(batch_class)
  end

  # Submits a Raif::ModelCompletionBatch (with its child Raif::ModelCompletion records already
  # built and persisted) to the provider's Batch API. Adapters supply #build_batch_submission,
  # which returns the create request's path and body, and #batch_submission_attributes, which
  # reads the provider's response.
  #
  # A lost response cannot establish that a batch was rejected. The durable
  # claim also covers a process that exits before it can handle an exception.
  #
  # @param batch [Raif::ModelCompletionBatch]
  # @return [Raif::ModelCompletionBatch] the same batch, persisted with provider state
  def submit_batch!(batch)
    if batch.class.current_transaction.open?
      raise Raif::Errors::InvalidBatchError, "Submit batch ##{batch.id} outside the current transaction so its claim can commit"
    end

    completions = batch.with_lock do
      next if batch.submission_unresolved?

      records = submittable_batch_completions(batch)
      batch.update!(
        status: "submitting",
        provider_response: batch.provider_response.merge(
          "submission_key" => SecureRandom.uuid, "submission_started_at" => Time.current.iso8601(6)
        )
      )
      records
    end
    return batch unless completions

    key = batch.submission_key
    request = prepare_batch_submission!(batch, key, completions)
    return batch unless request

    create_remote_batch!(batch, key, *request)
  end

  # Polls the provider for the batch's current status. Should update batch.status,
  # batch.request_counts, and any provider-specific bookkeeping in provider_response.
  #
  # @param batch [Raif::ModelCompletionBatch]
  # @return [String] the new status (one of Raif::ModelCompletionBatch::STATUSES)
  def fetch_batch_status!(batch)
    raise NotImplementedError, "#{self.class.name} must implement #fetch_batch_status!"
  end

  # Streams the batch's results from the provider and applies them to each child
  # Raif::ModelCompletion via #apply_batch_result. Each child should be transitioned
  # to `completed!` or `failed!` (via record_failure!) before this method returns.
  #
  # @param batch [Raif::ModelCompletionBatch]
  # @return [void]
  def fetch_batch_results!(batch)
    raise NotImplementedError, "#{self.class.name} must implement #fetch_batch_results!"
  end

  # Applies a single per-entry batch result to its corresponding Raif::ModelCompletion.
  # Implementations should populate prompt/completion tokens and any other usage data,
  # apply the provider's batch discount to token costs, and persist the completion.
  #
  # @param model_completion [Raif::ModelCompletion]
  # @param raw_result [Hash] provider-specific per-entry result payload
  # @return [Raif::ModelCompletion]
  def apply_batch_result(model_completion, raw_result)
    raise NotImplementedError, "#{self.class.name} must implement #apply_batch_result"
  end

  # Optional. Requests cancellation of a batch from the provider.
  #
  # Cancellation is typically asynchronous: the provider acknowledges with a
  # transitional status (e.g. "canceling" / "cancelling"), and the next poll
  # picks up the final "canceled" state. Implementations should send the
  # cancel request, update batch.status from the response, and return the
  # new (possibly transitional) status.
  #
  # Implementations should refuse to cancel a batch that's already terminal
  # or that hasn't been submitted yet (no provider_batch_id) by raising
  # Raif::Errors::InvalidBatchError.
  #
  # @param batch [Raif::ModelCompletionBatch]
  # @return [String] the batch's new status (one of Raif::ModelCompletionBatch::STATUSES)
  def cancel_batch!(batch)
    raise NotImplementedError, "#{self.class.name} must implement #cancel_batch!"
  end

protected

  def prepare_batch_submission!(batch, key, completions)
    path, body = build_batch_submission(batch, completions)
    batch.with_lock do
      next unless batch.status == "submitting" && batch.submission_key == key && batch.provider_batch_id.blank?

      persist_batch_completion_settings!(completions)
      input_file_id = body[:input_file_id] || body[:input_files]&.first
      batch.update!(provider_response: batch.provider_response.merge("input_file_id" => input_file_id)) if input_file_id
      [path, body]
    end
  rescue StandardError, SignalException
    # Even a failed file upload occurs before the batch create request. A worker
    # shutdown raises a SignalException, which StandardError does not cover.
    batch.reload.confirm_nonacceptance!(submission_key: key)
    raise
  end

  # Raised while opening the connection, so the create request was never written.
  UNSENT_REQUEST_ERRORS = [Errno::ECONNREFUSED, SocketError, Net::OpenTimeout].freeze

  # Only a direct rejection of the create request, or a connection that never
  # opened, permits another send. A read timeout, connection reset, server error,
  # malformed response or failed local write can all follow a successful create.
  # Never wrap this POST in TransientRetry.
  def create_remote_batch!(batch, key, path, body)
    response = batch_connection.post(path, body)
    unless response.success? && response.body.is_a?(Hash)
      raise Raif::Errors::InvalidBatchError, "Unexpected response to batch ##{batch.id} creation"
    end

    attributes = batch_submission_attributes(response.body)
    batch.confirm_submission!(submission_key: key, enqueue_poll: false, **attributes)
  rescue StandardError => error
    if response.nil? && batch_create_not_accepted?(error)
      batch.confirm_nonacceptance!(submission_key: key)
      raise
    end

    batch.reload.with_lock do
      next unless batch.submission_unresolved? && batch.submission_key == key && batch.provider_batch_id.blank?

      details = { "submission_error" => error.class.name, "reported_batch_id" => attributes&.dig(:provider_batch_id) }.compact
      batch.update!(status: "submission_unknown", provider_response: batch.provider_response.merge(details))
    end
    if batch.submission_unresolved?
      Raif.logger.error("Batch ##{batch.id} submission #{key} needs reconciliation after #{error.class}")
    elsif attributes && attributes[:provider_batch_id] != batch.provider_batch_id
      report_untracked_batch(batch, attributes[:provider_batch_id])
    end
    batch
  end

  # The submission was settled while its create request was still running, by the
  # submission timeout or by hand, so the work may already be running elsewhere.
  def report_untracked_batch(batch, provider_batch_id)
    message = "Batch ##{batch.id} was accepted by the provider as #{provider_batch_id} after its submission was settled " \
      "(status=#{batch.status}). Raif is not tracking it, and it may be billed."
    Raif.logger.error(message)
    Rails.error.report(Raif::Errors::InvalidBatchError.new(message), handled: true, severity: :error,
      context: { component: "raif_batch_submission", batch_id: batch.id, provider_batch_id: provider_batch_id })
  end

  def batch_create_not_accepted?(error)
    case error
    when Faraday::ClientError
      [400, 401, 403, 404, 413, 415, 422, 429].include?(error.response_status)
    when Faraday::ConnectionFailed
      UNSENT_REQUEST_ERRORS.any? { |error_class| error.wrapped_exception.is_a?(error_class) }
    end
  end

  # Errors that mean a batch entry's response is not a usable answer. They are the
  # synchronous path's checks; a batch entry cannot be retried, so each one fails the
  # entry rather than raising.
  BATCH_ENTRY_FAILURES = [
    Raif::Errors::BlankResponseError,
    Raif::Errors::RefusalError,
    Raif::Errors::AbortedResponseError,
    Raif::Errors::TruncatedResponseError,
    Raif::Errors::InvalidJsonResponseError,
    Raif::Errors::SchemaEnforcementError
  ].freeze

  # Every adapter's #apply_batch_result calls this for an entry the provider reports as successful.
  #
  # Raif::ModelCompletionBatch#finalize! holds one transaction open for the whole batch, so each
  # entry gets a savepoint: a response the database cannot store fails its own entry and leaves
  # the others. Any other database error is raised, and the results are fetched again.
  def complete_batch_entry!(model_completion, response_body)
    Raif::ModelCompletion.transaction(requires_new: true) do
      update_model_completion(model_completion, response_body)
      ensure_model_completion_present!(model_completion)
      model_completion.completed!
    rescue *BATCH_ENTRY_FAILURES => e
      # Rescued inside the savepoint, which holds the response and usage saved above.
      model_completion.record_failure!(e)
    end
  rescue StandardError => e
    raise unless Raif::ModelCompletion.unsaveable_value_error?(e)

    model_completion.record_failure!(e)
  end

  # For an entry the provider rejected or could not run. `code` is the provider's
  # status, error code or result type, where it gives one.
  def fail_batch_entry!(model_completion, message, code: nil)
    reason = message.presence || "unknown failure"
    reason = "#{reason} (code: #{code})" if code.present?
    model_completion.record_failure!(Raif::Errors::BatchEntryRejectedError.new(reason))
  end

  # Fails every completion the results never mentioned (possible when a batch expired
  # or was canceled mid-flight), so the workflow can advance, then totals the batch's costs.
  def finish_batch_results!(batch, completions)
    completions.each do |mc|
      mc.reload
      next if mc.completed? || mc.failed?

      mc.started_at ||= batch.started_at
      mc.record_failure!(Raif::Errors::BatchEntryMissingError.new("Result not present in the batch results (batch ##{batch.id})"))
    end

    preload_inference_cost_events(completions)
    batch.recalculate_costs!
    batch
  end

  # Wraps a single batch-API HTTP call in Raif's standard transient-error
  # retry (Raif.config.llm_request_max_retries on
  # Raif.config.llm_request_retriable_exceptions). Adapters call this around
  # individual Faraday calls inside upload_batch_input / fetch_batch_status! /
  # fetch_batch_results! / cancel_batch! so a single upstream 5xx / network
  # blip self-heals before bubbling up to the host app.
  #
  # @param operation [Symbol, String] short operation label appended to the
  #   provider name in log lines (e.g. :fetch_status, :submit_upload_input).
  # @param batch_id [Integer, nil] surfaced in the log line for traceability.
  def with_batch_transient_retry(operation, batch_id: nil, &block)
    label = +"#{self.class.name} #{operation}"
    label << " (batch ##{batch_id})" if batch_id
    Raif::Utils::TransientRetry.call(label: label, &block)
  end

  # Loads each completion's cost event in one query, for the cost event sync
  # that runs when each completion's save commits. It runs after the
  # missing-entry sweep: the sweep's reload clears association caches, and under
  # Raif::ModelCompletionBatch#finalize!'s lock the syncs run only after it.
  def preload_inference_cost_events(completions)
    ActiveRecord::Associations::Preloader.new(records: completions, associations: :raif_inference_cost_event).call
  end

  # The batch's child completions, checked and ready to serialize. Each
  # adapter's #submit_batch! starts here.
  #
  # #build_pending_model_completion applies batch_max_completion_tokens only
  # when the batch exists at build time. A completion built with batch: nil and
  # attached later still carries the synchronous limit, which a provider whose
  # Batch API accepts fewer output tokens rejects, so the cap is applied again
  # here. A completion with no limit at all gets the cap too, since the provider
  # default can exceed it. The temperature is also matched to the model's
  # current setting, which can change between build and submission: cleared if
  # the model does not accept one, else given the fallback if missing. A saved
  # reasoning effort the model no longer declares raises instead, since there is
  # no level to substitute and the provider would reject that entry.
  # Both changes are saved after local validation and before sending, so they
  # survive a lost response and later reconciliation.
  def submittable_batch_completions(batch)
    batch.assert_model_not_retired!
    batch.assert_submittable!

    completions = batch.raif_model_completions.to_a
    raise Raif::Errors::InvalidBatchError, "Batch ##{batch.id} has no child completions" if completions.empty?

    # A completion attached through build_pending_model_completion can name its own key.
    completions.map(&:llm_model_key).uniq.each { |key| Raif.ensure_llm_key_not_retired!(key) }

    unaccepted = completions.select { |mc| mc.reasoning_effort.present? && !accepts_reasoning_effort?(mc.reasoning_effort) }
    if unaccepted.any?
      ids = unaccepted.map { |mc| "##{mc.id} (#{mc.reasoning_effort.inspect})" }.join(", ")
      accepted = Raif::ReasoningEffort.describe_levels(reasoning_effort_levels)
      raise Raif::Errors::InvalidBatchError,
        "Batch ##{batch.id}: #{key} does not accept the reasoning effort saved on completion #{ids}; it accepts: #{accepted}"
    end

    if batch_max_completion_tokens
      completions.each do |mc|
        limit = mc.max_completion_tokens || default_max_completion_tokens
        mc.max_completion_tokens = batch_max_completion_tokens if limit.nil? || limit > batch_max_completion_tokens
      end
    end

    completions.each { |mc| mc.temperature = supports_temperature? ? (mc.temperature || fallback_temperature) : nil }

    completions
  end

  def persist_batch_completion_settings!(completions)
    completions.each do |mc|
      changed = mc.changed & %w[max_completion_tokens temperature]
      mc.update_columns(mc.slice(*changed)) if changed.any?
    end
  end
end
