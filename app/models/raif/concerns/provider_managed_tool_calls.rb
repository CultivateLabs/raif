# frozen_string_literal: true

module Raif::Concerns::ProviderManagedToolCalls
  extend ActiveSupport::Concern

  # Marks a call whose sources are the full result list of that one search, so the
  # completion-wide citations are not merged into it. Mistral's citations are drawn from
  # those lists, and merging them would list a page under searches that did not return it.
  SOURCES_COMPLETE_KEY = "sources_complete"

  # Provider-managed tool data is not normalized by the provider SDKs the same
  # way developer-managed tool calls are. This method smooths those differences
  # into one admin-friendly structure for the model completion page.
  #
  # Not memoized, nor is sanitized_citations: a streamed completion is updated in
  # memory and yielded to the chat block before the stream ends, and a memoized
  # read there would hide the response and citations that arrive after it.
  def provider_managed_tool_calls
    tool_calls = extract_provider_managed_tool_calls
    tool_calls += inferred_provider_managed_tool_calls if tool_calls.none? { |call| call["tool_name"] == "web_search" }

    tool_calls.map do |tool_call|
      next tool_call.except(SOURCES_COMPLETE_KEY) if tool_call[SOURCES_COMPLETE_KEY]
      next tool_call unless tool_call["tool_name"] == "web_search"

      # Search sources can come from explicit provider result blocks
      # (Anthropic) or from top-level citations (OpenAI / Google), so we
      # merge both.
      tool_call.merge("sources" => merge_provider_managed_sources(tool_call["sources"], citations))
    end
  end

  # True when a provider-managed tool produced a generated image. Unlike search or code
  # execution, whose text follows in a message, the image is the response on its own.
  # Not memoized: the blank-response guard re-checks the same record after each retry,
  # and a memoized empty result would hide output from a later attempt.
  def provider_managed_image_output?
    extract_provider_managed_tool_calls.any? do |tool_call|
      tool_call["tool_name"] == "image_generation" && tool_call.dig("raw_result", "result").present?
    end
  end

  # URLs of the pages a provider-managed web search returned, whether or not the response
  # cites them. A model told to cite pages in a format of its own writes no provider
  # citation, so its citations alone miss pages it did retrieve. Google stores only the
  # cited pages, so for Google this returns the citations.
  def web_search_source_urls
    provider_managed_tool_calls
      .select { |tool_call| tool_call["tool_name"] == "web_search" }
      .flat_map { |tool_call| tool_call["sources"].filter_map { |source| source["url"] } }
      .uniq
  end

  # Returns citations with URLs sanitized to only allow http/https schemes.
  def sanitized_citations
    Array(citations).map do |citation|
      url = citation["url"]
      safe_url = url.present? && url.match?(%r{\Ahttps?://}i) ? url : nil
      citation.merge("url" => safe_url)
    end
  end

private

  def extract_provider_managed_tool_calls
    response_blocks = Array(response_array).grep(Hash)
    result_blocks_by_tool_use_id = response_blocks.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |block, hash|
      next if block["tool_use_id"].blank?

      hash[block["tool_use_id"]] << block
    end

    response_blocks.filter_map do |block|
      case block["type"]
      when "server_tool_use"
        # Anthropic stores the tool invocation in one block and the result in a
        # separate block keyed by `tool_use_id`.
        build_provider_managed_server_tool_call(block, result_blocks_by_tool_use_id)
      when "web_search_call", "web_search_preview",
           "code_interpreter_call", "code_interpreter",
           "image_generation_call", "image_generation"
        # OpenAI Responses persists provider-managed calls as top-level typed
        # blocks like `web_search_call`, `code_interpreter`, etc.
        build_provider_managed_tool_call_from_type(block)
      when "tool.execution"
        # Mistral's Conversations API records each built-in tool run as a
        # `tool.execution` entry, with the search results in `info`.
        build_mistral_tool_execution_call(block)
      else
        # Google has no `type`; its code execution shows up as an untyped
        # `executableCode` part followed by a `codeExecutionResult` part.
        build_provider_managed_code_execution_call(block, response_blocks) if block.key?("executableCode")
      end
    end
  end

  def build_provider_managed_code_execution_call(block, response_blocks)
    return unless provider_managed_tool_available?("code_execution")

    code = block["executableCode"]
    result = google_code_execution_result_for(block, response_blocks)&.except("id")
    {
      "tool_name" => "code_execution",
      "provider_tool_call_id" => code["id"],
      "status" => result&.dig("outcome"),
      "arguments" => code.except("id").presence,
      "sources" => [],
      "raw_result" => result.presence,
      "inferred" => false
    }
  end

  # Gemini 3 stamps a shared `id` on the code part and its result; older Gemini
  # models omit it, so the nth result is paired with the nth code part instead.
  def google_code_execution_result_for(block, response_blocks)
    results = response_blocks.filter_map { |candidate| candidate["codeExecutionResult"] }
    id = block.dig("executableCode", "id")
    return results.find { |result| result["id"] == id } if id.present?

    code_blocks = response_blocks.select { |candidate| candidate.key?("executableCode") }
    results[code_blocks.index { |candidate| candidate.equal?(block) }]
  end

  def build_provider_managed_server_tool_call(block, result_blocks_by_tool_use_id)
    tool_name = normalize_provider_managed_tool_name(block["name"])
    return unless provider_managed_tool_available?(tool_name)

    raw_result = result_blocks_by_tool_use_id[block["id"]].presence
    {
      "tool_name" => tool_name,
      "provider_tool_call_id" => block["id"],
      "status" => block["status"],
      "arguments" => block["input"].presence,
      "sources" => extract_provider_managed_sources(raw_result),
      "raw_result" => raw_result,
      "inferred" => false
    }
  end

  def build_provider_managed_tool_call_from_type(block)
    tool_name = normalize_provider_managed_tool_name(block["type"])
    return unless provider_managed_tool_available?(tool_name)

    payload = block.except("id", "type", "status").presence
    {
      "tool_name" => tool_name,
      "provider_tool_call_id" => block["id"],
      "status" => block["status"],
      "arguments" => payload,
      "sources" => tool_name == "web_search" ? open_ai_web_search_sources(block) : [],
      "raw_result" => payload,
      "inferred" => false
    }
  end

  def build_mistral_tool_execution_call(block)
    tool_name = normalize_provider_managed_tool_name(block["name"])
    return unless provider_managed_tool_available?(tool_name)

    arguments = Raif::Concerns::Llms::Mistral::ResponseParsing.parse_json_object(block["arguments"].to_s)
    {
      "tool_name" => tool_name,
      "provider_tool_call_id" => block["id"],
      "status" => "completed",
      "arguments" => arguments.presence,
      "sources" => tool_name == "web_search" ? Raif::Concerns::Llms::Mistral::ResponseParsing.search_results(block) : [],
      "raw_result" => block["info"].presence,
      "inferred" => false,
      SOURCES_COMPLETE_KEY => true
    }
  end

  # OpenAI lists a search's pages in `action.sources` when the request asks for them. An
  # `open_page` or `find` action carries the one page it fetched in `action.url`.
  def open_ai_web_search_sources(block)
    action = block["action"]
    return [] unless action.is_a?(Hash)

    sources = Array(action["sources"])
    sources += [{ "url" => action["url"] }] if action["url"].present?
    merge_provider_managed_sources([], sources)
  end

  def inferred_provider_managed_tool_calls
    # Google currently gives us citations for provider-managed web search, but
    # not a first-class tool call block in `response_array`, so we infer a
    # single search invocation when web search was available and citations exist.
    return [] unless provider_managed_tool_available?("web_search") && citations.present?

    [{
      "tool_name" => "web_search",
      "provider_tool_call_id" => nil,
      "status" => "completed",
      "arguments" => nil,
      "sources" => merge_provider_managed_sources([], citations),
      "raw_result" => nil,
      "inferred" => true
    }]
  end

  def extract_provider_managed_sources(result_blocks)
    Array(result_blocks).flat_map do |result_block|
      Array(result_block["content"]).filter_map do |content_block|
        next unless content_block.is_a?(Hash) && content_block["type"] == "web_search_result"

        {
          "title" => content_block["title"],
          "url" => Raif::Utils::HtmlFragmentProcessor.normalize_source_url(content_block["url"]),
          "page_age" => content_block["page_age"]
        }.compact
      end
    end.uniq { |source| source["url"].presence || source["title"] }
  end

  def merge_provider_managed_sources(existing_sources, extra_sources)
    (Array(existing_sources) + Array(extra_sources)).filter_map do |source|
      next unless source.is_a?(Hash)

      {
        "title" => source["title"],
        "url" => Raif::Utils::HtmlFragmentProcessor.normalize_source_url(source["url"]),
        "page_age" => source["page_age"]
      }.compact.presence
    end.uniq { |source| source["url"].presence || source["title"] }
  end

  def normalize_provider_managed_tool_name(name)
    case name.to_s
    when "web_search", "web_search_call", "web_search_preview"
      "web_search"
    when "code_execution", "code_interpreter", "code_interpreter_call"
      "code_execution"
    when "image_generation", "image_generation_call"
      "image_generation"
    end
  end

  def provider_managed_tool_available?(tool_name)
    return false if tool_name.blank?

    available_model_tools_map[tool_name]&.provider_managed?
  end
end
