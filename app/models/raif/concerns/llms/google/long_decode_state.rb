# frozen_string_literal: true

# The hop loop's state for a Gemini 4 long decode completion. It keeps two
# accumulators: the content of every hop that ended in CONTINUATION (rolled
# back to on a retry), and the usage of every billed attempt (which only grows,
# because Google bills a hop a retry later discards).
class Raif::Concerns::Llms::Google::LongDecodeState
  # Google's 1,048,576-token window divided by the smallest hop (32,768). A
  # healthy loop runs out of maxOutputTokens first; this guards a provider fault.
  MAX_DEPTH = 32

  SUMMED_USAGE_FIELDS = %w[
    promptTokenCount toolUsePromptTokenCount candidatesTokenCount
    thoughtsTokenCount cachedContentTokenCount totalTokenCount
  ].freeze

  # Parts carrying anything besides text (a thought, a thought signature, a
  # function call, code) stay whole at a hop boundary.
  PLAIN_TEXT_KEYS = ["text"].freeze

  attr_reader :resume_token, :kept_depth
  attr_accessor :current_stream, :request_params

  def initialize
    @kept_parts = []
    @kept_chunks = []
    @billed_usage = {}
    @kept_depth = 0
    @resume_token = nil
  end

  # The response JSON to persist while a hop is in flight or just finished:
  # kept content joined to the hop's, and billed usage plus the hop's.
  def merge(hop_json)
    merged = hop_json.deep_dup
    candidates = merged["candidates"].presence || [{}]
    candidate = candidates[0]
    hop_parts = candidate.dig("content", "parts") || []

    candidate["content"] = (candidate["content"] || {}).merge("parts" => join(@kept_parts, hop_parts))
    chunks = @kept_chunks + grounding_chunks(candidate)
    candidate["groundingMetadata"] = (candidate["groundingMetadata"] || {}).merge("groundingChunks" => chunks) if chunks.any?

    merged["candidates"] = candidates
    merged["usageMetadata"] = (merged["usageMetadata"] || {}).merge(sum_usage(@billed_usage, hop_json["usageMetadata"]))
    merged
  end

  # Records a finished hop: its usage is billed whatever happens next, and its
  # content is kept only when the response continues.
  def finish_hop!(hop_json)
    @billed_usage = sum_usage(@billed_usage, hop_json["usageMetadata"])

    candidate = hop_json.dig("candidates", 0) || {}
    token = candidate["continuationToken"]
    return :stop unless candidate["finishReason"] == "CONTINUATION" && token.present?

    @kept_parts = join(@kept_parts, candidate.dig("content", "parts") || [])
    @kept_chunks += grounding_chunks(candidate).deep_dup
    @kept_depth += 1
    @resume_token = token
    @kept_depth >= MAX_DEPTH ? :guard : :continue
  end

  # Usage billed for a hop whose content is discarded: a dropped stream or a reply with no finish reason.
  def record_discarded_usage!(usage_metadata)
    @billed_usage = sum_usage(@billed_usage, usage_metadata)
  end

  # The row's content as of the last kept hop, with everything billed so far.
  def restore_json
    json = { "usageMetadata" => @billed_usage.deep_dup }
    return json if @kept_depth.zero?

    candidate = {
      "content" => { "role" => "model", "parts" => @kept_parts.deep_dup },
      "finishReason" => "CONTINUATION"
    }
    candidate["groundingMetadata"] = { "groundingChunks" => @kept_chunks.deep_dup } if @kept_chunks.any?
    json.merge("candidates" => [candidate])
  end

private

  def join(kept, hop_parts)
    joined = kept.deep_dup
    incoming = hop_parts.deep_dup
    last = joined.last
    first = incoming.first

    if last && first && last.keys == PLAIN_TEXT_KEYS && first.keys == PLAIN_TEXT_KEYS
      last["text"] += first["text"]
      incoming.shift
    end

    joined + incoming
  end

  def grounding_chunks(candidate)
    candidate.dig("groundingMetadata", "groundingChunks") || []
  end

  def sum_usage(total, usage)
    return total.dup if usage.blank?

    SUMMED_USAGE_FIELDS.each_with_object(total.dup) do |field, sum|
      next unless sum.key?(field) || usage.key?(field)

      sum[field] = sum[field].to_i + usage[field].to_i
    end
  end
end
