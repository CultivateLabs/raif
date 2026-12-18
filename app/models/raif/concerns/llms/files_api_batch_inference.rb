# frozen_string_literal: true

require "faraday/multipart"
require "stringio"

# The JSONL file mechanics that the OpenAI, xAI and Mistral batch APIs share: the
# input file built from the synchronous request builder and uploaded to /v1/files,
# and, for providers that return results as files, reading an output or error file
# line by line into #apply_batch_result. The including adapter supplies
# #batch_jsonl_line, #batch_files_upload_connection, #batch_files_download_connection
# and #batch_provider_label.
module Raif::Concerns::Llms::FilesApiBatchInference
  extend ActiveSupport::Concern

  include Raif::Concerns::Llms::SupportsBatchInference

private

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

  # Form fields sent with the file. xAI takes only the file.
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
