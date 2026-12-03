# frozen_string_literal: true

class Raif::StreamingResponses::Google
  # The latest continuationToken seen, and the cumulative usageMetadata as of
  # the latest checkpoint: a chunk with a token and no finish reason (about
  # every 5,000 tokens past 32,768 in a streamed Gemini 4 Carbon hop on
  # 2026-12-02). Google bills a dropped stream through its last checkpoint.
  attr_reader :continuation_token, :checkpoint_usage

  def initialize
    @response_json = { "candidates" => [{ "content" => { "parts" => [] } }], "usageMetadata" => {} }
    @finish_reason = nil
  end

  def process_streaming_event(event_type, event)
    delta = nil

    # Google streams complete candidate objects, so we need to extract the new text
    candidates = event["candidates"]
    if candidates.present?
      candidate = candidates[0]

      # Check for finish reason. Mirror it into the accumulated response JSON so
      # update_model_completion (which digs candidates/0/finishReason) sees it -
      # otherwise streamed completions would always persist a nil finish reason.
      if candidate["finishReason"].present?
        @finish_reason = candidate["finishReason"]
        @response_json["candidates"][0]["finishReason"] = @finish_reason
      end

      record_grounding_metadata(candidate)
      record_continuation_token(candidate, event["usageMetadata"])

      # Process content parts
      parts = candidate.dig("content", "parts")
      delta = process_content_parts(parts) if parts.present?
    end

    # Update usage metadata
    usage_metadata = event["usageMetadata"]
    @response_json["usageMetadata"] = usage_metadata if usage_metadata.present?

    # A blocked prompt streams one event with promptFeedback and no candidates, text, or finish
    # reason. Its block reason is returned in the finish reason slot so the stream handler treats
    # the event as terminal and saves it; it is not stored as the candidate's finishReason.
    prompt_feedback = event["promptFeedback"]
    @response_json["promptFeedback"] = prompt_feedback if prompt_feedback.present?

    [delta, @finish_reason || prompt_feedback&.dig("blockReason")]
  end

  def current_response_json
    @response_json
  end

private

  # Parts are accumulated in arrival order, not by their index within a chunk:
  # Gemini 3 sends a function call as parts[0] of one chunk and then a finish
  # chunk whose parts[0] is an empty text delta, which would overwrite the call.
  def process_content_parts(parts)
    delta = nil

    parts.each do |part|
      if part.key?("text")
        delta = part["text"]
        accumulate_text_part(part)
      else
        # functionCall parts arrive complete in one chunk because the request does
        # not opt into streamFunctionCallArguments; enabling that would require
        # accumulating partialArgs the way text is accumulated.
        accumulated_parts << part
      end
    end

    delta
  end

  # Gemini sends groundingMetadata whole on the final chunk, beside the finish
  # reason (observed with gemini-3.5-flash-lite on 2026-12-02). Keeping the
  # latest copy, rather than appending, also stays correct if it ever arrives
  # as cumulative snapshots: appending those would duplicate groundingChunks
  # and break the indexes groundingSupports uses to point into them.
  def record_grounding_metadata(candidate)
    grounding_metadata = candidate["groundingMetadata"]
    return if grounding_metadata.blank?

    @response_json["candidates"][0]["groundingMetadata"] = grounding_metadata.deep_dup
  end

  def accumulate_text_part(part)
    last_part = accumulated_parts.last

    if last_part.present? && last_part.key?("text")
      last_part["text"] += part["text"]
    elsif !part["text"].empty?
      accumulated_parts << part.dup
    end
  end

  # A token on the finishing chunk ends a long decode hop, so it goes into the
  # accumulated JSON for the hop loop to resend.
  def record_continuation_token(candidate, usage_metadata)
    token = candidate["continuationToken"]
    return if token.blank?

    @continuation_token = token
    if candidate["finishReason"].present?
      @response_json["candidates"][0]["continuationToken"] = token
    elsif usage_metadata.present?
      @checkpoint_usage = usage_metadata
    end
  end

  def accumulated_parts
    @response_json["candidates"][0]["content"]["parts"]
  end

end
