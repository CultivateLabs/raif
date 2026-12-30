# frozen_string_literal: true

require "faraday/multipart"
require "stringio"

# The including adapter supplies #batch_jsonl_line, #batch_files_upload_connection,
# #batch_files_download_connection and #batch_provider_label.
module Raif::Concerns::Llms::FilesApiBatchInference
  extend ActiveSupport::Concern

  include Raif::Concerns::Llms::SupportsBatchInference

  # The error file holds the entries the provider rejected before running them, in the
  # output file's envelope.
  def fetch_batch_results!(batch)
    batch.assert_submitted!

    completions_by_id = batch.raif_model_completions.index_by(&:batch_custom_id)

    apply_batch_result_file!(batch, batch.output_file_id, completions_by_id) if batch.output_file_id.present?
    apply_batch_result_file!(batch, batch.error_file_id, completions_by_id) if batch.error_file_id.present?

    finish_batch_results!(batch, completions_by_id.values)
  end

private

  # Retried, unlike the batch create request: an upload alone starts no inference.
  def upload_batch_input(batch, completions)
    jsonl = build_batch_jsonl(completions)
    with_batch_transient_retry(:submit_upload_input, batch_id: batch.id) do
      upload_batch_input_file!(jsonl)
    end
  end

  def build_batch_jsonl(completions)
    completions.map do |mc|
      if mc.batch_custom_id.blank?
        raise Raif::Errors::InvalidBatchError, "Raif::ModelCompletion ##{mc.id} has blank batch_custom_id"
      end

      batch_jsonl_line(mc, build_request_parameters(mc)).to_json
    end.join("\n")
  end

  def upload_batch_input_file!(jsonl_string)
    file_part = Faraday::Multipart::FilePart.new(
      StringIO.new(jsonl_string),
      "application/jsonl",
      "batch.jsonl"
    )

    response = batch_files_upload_connection.post("files") do |req|
      req.body = batch_file_upload_fields.merge(file: file_part)
    end

    body = response.body.is_a?(Hash) ? response.body : {}
    file_id = body["id"] || body["file_id"]
    if file_id.blank?
      raise Raif::Errors::InvalidBatchError,
        "#{batch_provider_label} /v1/files upload returned no file id (body=#{response.body.inspect})"
    end

    file_id
  end

  # xAI takes only the file.
  def batch_file_upload_fields
    { purpose: "batch" }
  end

  def apply_batch_result_file!(batch, file_id, completions_by_id)
    response = with_batch_transient_retry(:fetch_results_file, batch_id: batch.id) do
      batch_files_download_connection.get("files/#{file_id}/content")
    end

    response.body.to_s.each_line do |line|
      line = line.strip
      next if line.blank?

      begin
        raw = JSON.parse(line)
      rescue JSON::ParserError => e
        # One bad line shouldn't poison the rest of the batch. Any child completion it
        # held is never matched, so the adapter's missing-entry sweep fails it.
        Raif.logger.error(
          "#{batch_provider_label} batch ##{batch.id} results: skipping malformed JSONL line " \
            "(#{e.class}: #{e.message}): #{line.inspect}"
        )
        next
      end

      custom_id = raw["custom_id"]
      mc = completions_by_id[custom_id]
      if mc.nil?
        Raif.logger.warn(
          "#{batch_provider_label} batch results: custom_id #{custom_id.inspect} did not match any child completion in batch ##{batch.id}"
        )
        next
      end

      apply_batch_result(mc, raw)
    end
  end
end
