# frozen_string_literal: true

# Mistral Batch API support for Raif::Llms::Mistral, on /v1/batch/jobs with the
# /v1/conversations endpoint. Each JSONL input line is { custom_id, body }, the body
# being the synchronous request without `model` (named once on the job) or `stream`.
# Results come back as an output file and, for entries Mistral rejected, an error
# file, both with OpenAI's { custom_id, response: { status_code, body }, error }
# envelope.
module Raif::Concerns::Llms::Mistral::BatchInference
  extend ActiveSupport::Concern

  include Raif::Concerns::Llms::FilesApiBatchInference

  BATCH_ENDPOINT = "/v1/conversations"

  def batch_class
    Raif::ModelCompletionBatches::Mistral
  end

  def submit_batch!(batch)
    completions = submittable_batch_completions(batch)

    jsonl = build_batch_jsonl(completions)
    input_file_id = with_batch_transient_retry(:submit_upload_input, batch_id: batch.id) do
      upload_batch_input_file!(jsonl)
    end

    response = with_batch_transient_retry(:submit_create, batch_id: batch.id) do
      batch_connection.post("batch/jobs") do |req|
        req.body = { input_files: [input_file_id], endpoint: BATCH_ENDPOINT, model: api_name }
      end
    end

    body = response.body
    submitted_at = Time.current

    Raif::ModelCompletionBatch.transaction do
      batch.update!(
        provider_batch_id: body["id"],
        status: map_batch_status(body["status"]),
        submitted_at: submitted_at,
        started_at: submitted_at,
        provider_response: (batch.provider_response || {}).merge("input_file_id" => input_file_id),
        request_counts: batch_request_counts(body)
      )

      batch.raif_model_completions.where(started_at: nil).update_all(started_at: submitted_at)
      persist_batch_completion_settings!(completions)
    end

    batch
  end

  def fetch_batch_status!(batch)
    response = with_batch_transient_retry(:fetch_status, batch_id: batch.id) do
      batch_connection.get("batch/jobs/#{batch.provider_batch_id}")
    end

    apply_batch_job!(batch, response.body)
  end

  # Cancellation is asynchronous: the job reports CANCELLATION_REQUESTED (in_progress)
  # until Mistral finishes it as CANCELLED.
  def cancel_batch!(batch)
    raise Raif::Errors::InvalidBatchError, "Batch ##{batch.id} has no provider_batch_id" if batch.provider_batch_id.blank?
    raise Raif::Errors::InvalidBatchError, "Batch ##{batch.id} is already terminal (status=#{batch.status})" if batch.terminal?

    response = with_batch_transient_retry(:cancel, batch_id: batch.id) do
      batch_connection.post("batch/jobs/#{batch.provider_batch_id}/cancel")
    end

    apply_batch_job!(batch, response.body)
  end

  def fetch_batch_results!(batch)
    completions_by_id = batch.raif_model_completions.index_by(&:batch_custom_id)

    apply_batch_result_file!(batch, batch.output_file_id, completions_by_id) if batch.output_file_id.present?
    apply_batch_result_file!(batch, batch.error_file_id, completions_by_id) if batch.error_file_id.present?

    completions_by_id.each_value do |mc|
      mc.reload
      next if mc.completed? || mc.failed?

      mc.started_at ||= batch.started_at
      mc.failure_error = "Mistral batch entry missing"
      mc.failure_reason = "Result not present in output_file or error_file (batch ##{batch.id})"
      mc.failed!
    end

    preload_inference_cost_events(completions_by_id.values)
    batch.recalculate_costs!
    batch
  end

  def apply_batch_result(mc, raw_result)
    response_envelope = raw_result["response"]
    error_envelope = raw_result["error"]

    mc.started_at ||= mc.raif_model_completion_batch&.started_at || Time.current

    if response_envelope.is_a?(Hash) && error_envelope.blank? && (response_envelope["status_code"] || 200).to_i.between?(200, 299)
      complete_batch_entry!(mc, response_envelope["body"])
    else
      err_message = if error_envelope.is_a?(Hash)
        error_envelope["message"]
      elsif error_envelope.present?
        error_envelope.to_s
      elsif response_envelope.is_a?(Hash)
        response_envelope.dig("body", "message") || response_envelope.dig("body", "detail").to_s.presence
      end

      mc.failure_error = "Mistral batch entry failed (status: #{response_envelope&.dig("status_code") || "unknown"})"
      mc.failure_reason = (err_message.presence || "unknown Mistral batch failure").to_s.truncate(255)
      mc.failed!
    end

    mc
  end

private

  def apply_batch_job!(batch, body)
    new_status = map_batch_status(body["status"])

    batch.with_lock do
      return batch.status if batch.terminal?

      updates = {
        status: new_status,
        request_counts: batch_request_counts(body),
        provider_response: (batch.provider_response || {}).merge(
          "output_file_id" => body["output_file"],
          "error_file_id" => body["error_file"],
          "errors" => body["errors"].presence
        ).compact
      }
      if Raif::ModelCompletionBatch::TERMINAL_STATUSES.include?(new_status) && batch.ended_at.nil?
        updates[:ended_at] = Time.current
      end

      batch.update!(updates)
    end

    new_status
  end

  def batch_request_counts(body)
    {
      "total" => body["total_requests"],
      "completed" => body["completed_requests"],
      "succeeded" => body["succeeded_requests"],
      "failed" => body["failed_requests"]
    }.compact
  end

  # Mistral batch job status -> Raif::ModelCompletionBatch::STATUSES.
  def map_batch_status(provider_status)
    case provider_status
    when "QUEUED", "RUNNING", "CANCELLATION_REQUESTED" then "in_progress"
    when "SUCCESS" then "ended"
    when "FAILED" then "failed"
    when "TIMEOUT_EXCEEDED" then "expired"
    when "CANCELLED" then "canceled"
    else
      Raif.logger.warn(
        "Raif::Concerns::Llms::Mistral::BatchInference: unknown Mistral batch status " \
          "#{provider_status.inspect}; treating as in_progress."
      )
      "in_progress"
    end
  end

  def batch_jsonl_line(mc, request_body)
    { custom_id: mc.batch_custom_id, body: request_body.except(:model, :stream) }
  end

  def batch_provider_label
    "Mistral"
  end

  def batch_connection
    @batch_connection ||= Faraday.new(url: Raif.config.mistral_base_url, request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.mistral_api_key}"
      f.request :json
      f.response :json
      f.response :raise_error
    end
  end

  def batch_files_upload_connection
    @batch_files_upload_connection ||= Faraday.new(url: Raif.config.mistral_base_url, request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.mistral_api_key}"
      f.request :multipart
      f.request :url_encoded
      f.response :json
      f.response :raise_error
    end
  end

  def batch_files_download_connection
    @batch_files_download_connection ||= Faraday.new(url: Raif.config.mistral_base_url, request: Raif.default_request_options) do |f|
      f.headers["Authorization"] = "Bearer #{Raif.config.mistral_api_key}"
      f.response :raise_error
    end
  end
end
