# frozen_string_literal: true

# Maps a Conversations response body ({conversation_id, outputs, usage}) onto a
# Raif::ModelCompletion. The streaming parser and the batch path build the same
# body shape, so all three share #update_model_completion.
module Raif::Concerns::Llms::Mistral::ResponseParsing
  extend ActiveSupport::Concern

  # A URL may hold one level of balanced parentheses, as Wikipedia's often do.
  LINKED_URL_PATTERN = %r{\]\((https?://(?:[^\s()]|\([^\s()]*\))+)\)|(https?://(?:[^\s<>()\[\]"'`]|\([^\s<>()\[\]"'`]*\))+)}

  # The pages one web_search `tool.execution` entry returned, as [{ "url", "title" }].
  # `info` is an object holding `result`, a JSON string keyed by search-result id; a
  # streamed `tool.execution.done` event carries `info` itself as a JSON string.
  def self.search_results(entry)
    info = entry["info"]
    info = parse_json_object(info) if info.is_a?(String)
    return [] unless info.is_a?(Hash)

    results = info["result"]
    results = parse_json_object(results) if results.is_a?(String)
    return [] unless results.is_a?(Hash)

    results.values.filter_map do |result|
      next unless result.is_a?(Hash)

      url = Raif::Utils::HtmlFragmentProcessor.normalize_source_url(result["url"])
      { "url" => url, "title" => result["title"] } if url
    end.uniq { |result| result["url"] }
  end

  def self.web_search_entries(outputs)
    Array(outputs).select { |entry| entry.is_a?(Hash) && entry["type"] == "tool.execution" && entry["name"] == "web_search" }
  end

  def self.parse_json_object(value)
    parsed = JSON.parse(value)
    parsed.is_a?(Hash) ? parsed : nil
  rescue JSON::ParserError
    nil
  end

private

  def update_model_completion(model_completion, response_json, persist: true)
    return if response_json.nil?

    attributes = mistral_response_attributes(model_completion, response_json)
    persist ? model_completion.update!(attributes) : model_completion.assign_attributes(attributes)
  end

  def mistral_response_attributes(model_completion, response_json)
    outputs = Array(response_json["outputs"])
    usage = response_json["usage"]
    text = extract_mistral_text(outputs)

    {
      response_id: response_json["conversation_id"],
      response_finish_reason: mistral_finish_reason(model_completion, usage),
      response_tool_calls: extract_mistral_tool_calls(outputs),
      raw_response: text,
      response_array: outputs,
      citations: extract_mistral_citations(outputs, text),
      # Mistral bills connector tokens (web search results it feeds the model) as input tokens.
      prompt_tokens: usage && (usage["prompt_tokens"].to_i + usage["connector_tokens"].to_i),
      completion_tokens: usage&.dig("completion_tokens"),
      total_tokens: usage&.dig("total_tokens")
    }
  end

  # `content` is a string, or an array of chunks where `thinking` chunks hold reasoning
  # that is not part of the answer.
  def extract_mistral_text(outputs)
    texts = outputs.filter_map do |entry|
      next unless entry.is_a?(Hash) && entry["type"] == "message.output"

      content = entry["content"]
      text = if content.is_a?(String)
        content
      else
        Array(content).filter_map { |chunk| chunk["text"] if chunk.is_a?(Hash) && chunk["type"] == "text" }.join
      end
      text.presence
    end

    texts.join("\n").presence
  end

  def extract_mistral_tool_calls(outputs)
    tool_calls = outputs.filter_map do |entry|
      next unless entry.is_a?(Hash) && entry["type"] == "function.call"

      {
        "provider_tool_call_id" => entry["tool_call_id"],
        "name" => entry["name"],
        "arguments" => begin
          JSON.parse(entry["arguments"])
        rescue JSON::ParserError, TypeError
          entry["arguments"]
        end
      }
    end

    tool_calls.presence
  end

  # Conversations responses carry no finish reason. A response that used its whole
  # output limit is treated as cut off; with no usage yet (a mid-stream save) there
  # is no finish reason at all.
  def mistral_finish_reason(model_completion, usage)
    return if usage.blank?

    limit = model_completion.max_completion_tokens
    completion_tokens = usage["completion_tokens"]
    return "length" if limit.present? && completion_tokens.present? && completion_tokens >= limit

    "completed"
  end

  # Only the search results the answer links to. Every page the searches returned
  # stays available through ModelCompletion#web_search_source_urls.
  def extract_mistral_citations(outputs, text)
    entries = Raif::Concerns::Llms::Mistral::ResponseParsing.web_search_entries(outputs)
    return [] if entries.empty? || text.blank?

    results_by_url = entries
      .flat_map { |entry| Raif::Concerns::Llms::Mistral::ResponseParsing.search_results(entry) }
      .index_by { |result| result["url"] }

    text.scan(LINKED_URL_PATTERN).filter_map do |markdown_url, bare_url|
      # A bare URL that ends a sentence picks up the full stop.
      url = Raif::Utils::HtmlFragmentProcessor.normalize_source_url(markdown_url || bare_url.sub(/[.,;:!?]+\z/, ""))
      results_by_url[url]
    end.uniq { |citation| citation["url"] }
  end
end
