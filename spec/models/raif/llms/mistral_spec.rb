# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Mistral, type: :model do
  let(:llm){ Raif.llm(:mistral_large_4) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
    allow(Raif.config).to receive(:mistral_api_key){ ENV.fetch("MISTRAL_API_KEY", "placeholder-mistral-api-key") }
  end

  def build_completion(**attrs)
    Raif::ModelCompletion.new(
      messages: [{ "role" => "user", "content" => "Hello" }],
      llm_model_key: "mistral_large_4",
      model_api_name: "mistral-large-4-0",
      **attrs
    )
  end

  it "registers every Mistral model with this adapter" do
    keys = %i[mistral_large_4 mistral_small_4 mistral_ministral_3_14b mistral_ministral_3_8b]

    keys.each do |key|
      expect(Raif.llm(key)).to be_a(described_class)
    end
  end

  it "supports batch inference" do
    expect(llm.supports_batch_inference?).to eq(true)
    expect(llm).to respond_to(:submit_batch!)
  end

  describe "#chat" do
    # These cassettes were recorded when Raif sent 0.7 by default, and VCR matches on the
    # request body. Remove this once they are re-recorded without a temperature.
    before do
      allow(Raif.config).to receive(:default_llm_temperature).and_return(0.7)
    end

    it "sends a text request and records the response", vcr: { cassette_name: "mistral/text_response" } do
      model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant.")

      expect(model_completion.raw_response).to be_present
      expect(model_completion.response_finish_reason).to eq("completed")
      expect(model_completion.prompt_tokens).to be > 0
      expect(model_completion.completion_tokens).to be > 0
      expect(model_completion.total_tokens).to eq(model_completion.prompt_tokens + model_completion.completion_tokens)
      expect(model_completion.temperature).to eq(0.7)
    end

    it "sends a reasoning effort Mistral accepts", vcr: { cassette_name: "mistral/reasoning_effort_low" } do
      model_completion = llm.chat(messages: [{ role: "user", content: "What is 17 times 3?" }], reasoning_effort: :low)

      expect(model_completion.reasoning_effort.to_s).to eq("low")
      expect(model_completion.raw_response).to include("51")
    end

    it "returns a JSON object without a schema", vcr: { cassette_name: "mistral/json_response" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "Tell me a joke. Respond in JSON with joke and answer keys." }],
        response_format: :json
      )

      expect(model_completion.response_format_parameter).to eq("json_object")
      expect(model_completion.parsed_response).to be_a(Hash)
    end

    it "returns JSON that matches a strict schema", vcr: { cassette_name: "mistral/json_response_with_schema" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "Tell me a joke" }],
        response_format: :json,
        source: Raif::TestJsonTask.new(creator: FB.build(:raif_test_user))
      )

      expect(model_completion.response_format_parameter).to eq("json_schema")
      expect(model_completion.parsed_response.keys).to match_array(%w[joke answer])
      expect(model_completion.response_tool_calls).to be_nil
    end

    it "records a developer-managed tool call", vcr: { cassette_name: "mistral/developer_managed_fetch_url" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
        available_model_tools: [Raif::ModelTools::FetchUrl]
      )

      expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
      expect(model_completion.response_tool_calls.first["arguments"]["url"]).to match(/wsj\.com/)
    end

    it "honors a required tool choice", vcr: { cassette_name: "mistral/required_tool_choice" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "Hi there" }],
        available_model_tools: [Raif::ModelTools::FetchUrl],
        tool_choice: "required"
      )

      expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
    end

    it "reads an image", vcr: { cassette_name: "mistral/image_input" } do
      image = Raif::ModelImageInput.new(input: Raif::Engine.root.join("spec/fixtures/files/cultivate.png"))
      model_completion = llm.chat(messages: [{ "role" => "user", "content" => ["What text is in this image? Reply with the text only.", image] }])

      # The fixture is a small loading-spinner icon, so any description proves the image was read.
      expect(model_completion.raw_response).to be_present
      expect(model_completion.messages.first["content"].map { |part| part["type"] }).to eq(%w[text image_url])
    end

    it "reads a PDF", vcr: { cassette_name: "mistral/pdf_input" } do
      file = Raif::ModelFileInput.new(input: Raif::Engine.root.join("spec/fixtures/files/test.pdf"))
      model_completion = llm.chat(messages: [{ "role" => "user", "content" => ["Summarize this file in one sentence.", file] }])

      expect(model_completion.raw_response).to be_present
    end

    it "records a response cut off by max_output_tokens as truncated", vcr: { cassette_name: "mistral/max_output_tokens" } do
      expect do
        llm.chat(
          messages: [{ role: "user", content: "Write a 500 word essay about the ocean." }],
          max_completion_tokens: 20,
          reasoning_effort: :low
        )
      end.to raise_error(Raif::Errors::TruncatedResponseError)

      model_completion = Raif::ModelCompletion.order(:id).last
      expect(model_completion.completion_tokens).to be >= 20
      expect(model_completion.response_finish_reason).to eq("length")
      expect(model_completion).to be_truncated
    end

    it "searches the web and cites the results the answer links to", vcr: { cassette_name: "mistral/web_search" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "What did the European Central Bank decide at its most recent monetary policy meeting? " \
          "Today is 2026-12-18. Answer in two sentences and link your sources." }],
        available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
      )

      expect(model_completion.raw_response).to be_present
      expect(model_completion.citations).to be_present
      expect(model_completion.citations.map { |citation| citation["url"] }).to all(start_with("http"))
      expect(model_completion.web_search_source_urls).to include(*model_completion.citations.map { |citation| citation["url"] })
      expect(model_completion.provider_managed_tool_calls.map { |call| call["tool_name"] }).to all(eq("web_search"))
      expect(model_completion.provider_managed_tool_calls.map { |call| call["inferred"] }).to all(eq(false))
      expect(model_completion.prompt_tokens).to be > 5_000
    end

    it "searches the web for a JSON answer, which carries no citations", vcr: { cassette_name: "mistral/web_search_json_schema" } do
      model_completion = llm.chat(
        messages: [{ role: "user", content: "What did the European Central Bank decide at its most recent monetary policy meeting? " \
          "Today is 2026-12-18. Give the joke field a one-sentence summary and the answer field the deposit rate." }],
        response_format: :json,
        source: Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)),
        available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
      )

      expect(model_completion.parsed_response.keys).to match_array(%w[joke answer])
      expect(model_completion.citations).to eq([])
      expect(model_completion.web_search_source_urls).not_to be_empty
    end

    context "streaming" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(10)
      end

      it "streams a text response", vcr: { cassette_name: "mistral/streaming_text" } do
        deltas = []
        model_completion = llm.chat(messages: [{ role: "user", content: "Say hello in one short sentence." }]) do |_mc, delta, _event|
          deltas << delta
        end

        expect(deltas).not_to be_empty
        expect(model_completion.raw_response).to eq(deltas.join)
        expect(model_completion.completion_tokens).to be > 0
        expect(model_completion.prompt_tokens).to be > 0
        expect(model_completion.total_tokens).to be > 0
        expect(model_completion).to be_persisted
        expect(model_completion.model_api_name).to eq("mistral-large-4-0")
        expect(model_completion.response_finish_reason).to eq("completed")
      end

      it "streams a tool call", vcr: { cassette_name: "mistral/streaming_tool_call" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl],
          tool_choice: "required"
        ) { |_mc, _delta, _event| nil }

        expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
        expect(model_completion.response_tool_calls.first["arguments"]["url"]).to match(/wsj\.com/)
      end
    end
  end

  describe "#build_request_parameters" do
    let(:params) { llm.send(:build_request_parameters, model_completion) }

    context "with a system prompt" do
      let(:model_completion) { build_completion(system_prompt: "  You are a helpful assistant.\n", temperature: 0.5) }

      it "sends the base Conversations parameters" do
        expect(params[:model]).to eq("mistral-large-4-0")
        expect(params[:inputs]).to eq([{ "role" => "user", "content" => "Hello" }])
        expect(params[:instructions]).to eq("You are a helpful assistant.")
        expect(params[:store]).to eq(false)
        expect(params[:completion_args][:temperature]).to eq(0.5)
        expect(params).not_to have_key(:stream)
        expect(params).not_to have_key(:tools)
        expect(params.fetch(:completion_args, {})).not_to have_key(:tool_choice)
        expect(params[:completion_args]).not_to have_key(:reasoning_effort)
        expect(params[:completion_args]).not_to have_key(:parallel_tool_calls)
      end

      it "leaves the temperature out when nothing sets one" do
        model_completion.temperature = nil

        expect(params.fetch(:completion_args, {})).not_to have_key(:temperature)
      end

      it "sends max_tokens when the completion sets a cap" do
        model_completion.max_completion_tokens = 321

        expect(params[:completion_args][:max_tokens]).to eq(321)
      end

      it "always sends store: false, whatever the OpenAI store setting is" do
        model_completion.open_ai_store_responses = true

        expect(params[:store]).to eq(false)
      end

      it "omits instructions when the system prompt is blank" do
        model_completion.system_prompt = " "

        expect(params).not_to have_key(:instructions)
      end
    end

    context "with a JSON response format and no schema" do
      let(:model_completion) { build_completion(system_prompt: "Reply in JSON", response_format: "json") }

      it "sends the system prompt unchanged and asks for a JSON object" do
        expect(params[:instructions]).to eq("Reply in JSON")
        expect(params[:completion_args][:response_format]).to eq({ type: "json_object" })
        expect(model_completion.response_format_parameter).to eq("json_object")
      end
    end

    context "with a json_response_schema" do
      let(:model_completion) do
        build_completion(response_format: "json", source: Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)))
      end

      it "sends a strict json_schema response format" do
        expect(params[:completion_args][:response_format]).to eq({
          type: "json_schema",
          json_schema: {
            name: "json_response_schema",
            strict: true,
            schema: model_completion.json_response_schema
          }
        })
        expect(model_completion.response_format_parameter).to eq("json_schema")
      end
    end

    context "with developer-managed tools" do
      let(:model_completion) do
        build_completion(available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::AgentFinalAnswer])
      end

      it "sends function tools" do
        expect(params[:tools].map { |tool| tool[:type] }).to eq(%w[function function])
        expect(params[:tools].map { |tool| tool.dig(:function, :name) }).to eq(%w[wikipedia_search agent_final_answer])
        expect(params[:tools].first[:function]).to include(:description, :parameters)
        expect(params.fetch(:completion_args, {})).not_to have_key(:tool_choice)
      end

      it "requires a tool call without a parallel-calls setting, which Mistral rejects" do
        model_completion.tool_choice = "required"

        expect(params[:completion_args][:tool_choice]).to eq("required")
        expect(params[:completion_args]).not_to have_key(:parallel_tool_calls)
        expect(params).not_to have_key(:parallel_tool_calls)
      end

      it "raises for a forced tool, which Conversations cannot express" do
        model_completion.tool_choice = "Raif::ModelTools::AgentFinalAnswer"

        expect { params }.to raise_error(Raif::Errors::UnsupportedFeatureError, /forced tool choice/)
      end
    end

    context "with web search" do
      let(:model_completion) do
        build_completion(available_model_tools: [Raif::ModelTools::FetchUrl, Raif::ModelTools::ProviderManaged::WebSearch])
      end

      it "sends Mistral's web_search tool next to function tools" do
        expect(params[:tools].last).to eq({ type: "web_search" })
        expect(params[:tools].first[:type]).to eq("function")
      end

      it "omits a required tool choice, which Mistral rejects alongside a built-in connector" do
        model_completion.tool_choice = "required"

        expect(params.fetch(:completion_args, {})).not_to have_key(:tool_choice)
      end

      it "raises for a model that does not declare web search" do
        model_completion.llm_model_key = "mistral_ministral_3_8b"

        expect { Raif.llm(:mistral_ministral_3_8b).send(:build_request_parameters, model_completion) }
          .to raise_error(Raif::Errors::UnsupportedFeatureError)
      end
    end

    context "with replayed tool calls" do
      let(:model_completion) do
        build_completion(messages: llm.format_messages([
          { "role" => "user", "content" => "Weather in Lyon?" },
          { "type" => "tool_call", "provider_tool_call_id" => "abc", "name" => "get_weather", "arguments" => { "city" => "Lyon" } },
          { "type" => "tool_call_result", "provider_tool_call_id" => "abc", "result" => { "temp_c" => 4 } }
        ]))
      end

      it "sends function.call and function.result entries" do
        expect(params[:inputs].drop(1)).to eq([
          { "type" => "function.call", "tool_call_id" => "abc", "name" => "get_weather", "arguments" => "{\"city\":\"Lyon\"}" },
          { "type" => "function.result", "tool_call_id" => "abc", "result" => "{\"temp_c\":4}" }
        ])
      end
    end

    context "with a reasoning effort" do
      it "sends completion_args.reasoning_effort" do
        model_completion = build_completion
        model_completion.reasoning_effort = "low"
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:completion_args][:reasoning_effort]).to eq("low")
      end
    end

    context "when streaming" do
      it "sends stream: true" do
        model_completion = build_completion(stream_response: true)

        expect(llm.send(:build_request_parameters, model_completion)[:stream]).to eq(true)
      end
    end
  end

  describe "tool choice capabilities" do
    it "supports required tool choice but not a forced tool" do
      expect(llm.supports_required_tool_choice?).to eq(true)
      expect(llm.supports_forced_tool_choice?).to eq(false)
      expect(llm.build_required_tool_choice).to eq("required")
      expect { llm.build_forced_tool_choice("search") }.to raise_error(Raif::Errors::UnsupportedFeatureError)
    end

    it "declares no forced tool choice for every Mistral model" do
      %i[mistral_large_4 mistral_small_4 mistral_ministral_3_14b mistral_ministral_3_8b].each do |key|
        mistral = Raif.llm(key)
        expect(mistral.capabilities[:forced_tool_choice]).to eq(false), key.to_s
        expect(mistral.supports_forced_tool_choice?).to eq(false), key.to_s
      end
    end

    it "keeps parallel tool calls, which Mistral always allows" do
      expect(llm.supports_parallel_tool_calls?).to eq(true)
    end

    it "cannot faithfully require a tool when a provider-managed tool is present" do
      expect(llm.supports_faithful_required_tool_choice?([Raif::ModelTools::FetchUrl])).to eq(true)
      expect(llm.supports_faithful_required_tool_choice?([Raif::ModelTools::FetchUrl, Raif::ModelTools::ProviderManaged::WebSearch])).to eq(false)
    end
  end

  describe "reasoning effort levels" do
    it "accepts each model's declared levels" do
      expect(Raif.llm(:mistral_large_4).reasoning_effort_levels).to eq(%i[low medium high])
      expect(Raif.llm(:mistral_small_4).reasoning_effort_levels).to eq(%i[none high])
      expect(Raif.llm(:mistral_ministral_3_8b).reasoning_effort_levels).to eq([])
    end

    it "raises before any request for a level the model does not declare" do
      expect do
        Raif.llm(:mistral_small_4).chat(message: "Hi", reasoning_effort: :medium)
      end.to raise_error(ArgumentError, /medium/)
    end
  end

  describe "file inputs" do
    it "raises for a file given by URL" do
      file_input = Raif::ModelFileInput.new(url: "https://example.com/doc.pdf")

      expect do
        llm.format_model_file_input_message(file_input)
      end.to raise_error(Raif::Errors::UnsupportedFeatureError)
    end
  end

  describe "#update_model_completion" do
    let(:model_completion) { build_completion(max_completion_tokens: 1000) }

    let(:response_json) do
      {
        "conversation_id" => "conv_123",
        "outputs" => [
          { "type" => "message.output", "role" => "assistant", "content" => [
            { "type" => "thinking", "thinking" => [{ "type" => "text", "text" => "Thinking" }] },
            { "type" => "text", "text" => "Hi there" }
          ] },
          { "type" => "function.call", "tool_call_id" => "call1", "name" => "wikipedia_search", "arguments" => "{\"query\":\"Paris\"}" }
        ],
        "usage" => { "prompt_tokens" => 12, "completion_tokens" => 30, "total_tokens" => 42 }
      }
    end

    def update(json = response_json)
      llm.send(:update_model_completion, model_completion, json)
    end

    it "records the text without the thinking, the tool calls and usage" do
      update

      expect(model_completion.raw_response).to eq("Hi there")
      expect(model_completion.response_id).to eq("conv_123")
      expect(model_completion.response_array).to eq(response_json["outputs"])
      expect(model_completion.response_finish_reason).to eq("completed")
      expect(model_completion.prompt_tokens).to eq(12)
      expect(model_completion.completion_tokens).to eq(30)
      expect(model_completion.total_tokens).to eq(42)
      expect(model_completion.cache_read_input_tokens).to be_nil
      expect(model_completion.response_tool_calls).to eq([
        { "provider_tool_call_id" => "call1", "name" => "wikipedia_search", "arguments" => { "query" => "Paris" } }
      ])
    end

    it "reads string content" do
      response_json["outputs"] = [{ "type" => "message.output", "role" => "assistant", "content" => "Plain answer" }]
      update

      expect(model_completion.raw_response).to eq("Plain answer")
      expect(model_completion.response_tool_calls).to be_nil
    end

    it "counts connector tokens as prompt tokens, as Mistral bills them" do
      response_json["usage"] = { "prompt_tokens" => 800, "completion_tokens" => 2000, "total_tokens" => 37_800, "connector_tokens" => 35_000 }
      update

      expect(model_completion.prompt_tokens).to eq(35_800)
      expect(model_completion.total_tokens).to eq(model_completion.prompt_tokens + model_completion.completion_tokens)
    end

    it "marks a response that used its whole output limit as truncated" do
      response_json["usage"]["completion_tokens"] = 1000
      update

      expect(model_completion.response_finish_reason).to eq("length")
      expect(model_completion).to be_truncated
    end

    it "leaves the finish reason nil until usage arrives" do
      update(response_json.merge("usage" => nil))

      expect(model_completion.response_finish_reason).to be_nil
      expect(model_completion.prompt_tokens).to be_nil
    end

    it "records no text for a response with only a tool execution, so the blank-response check fails it" do
      update(response_json.merge("outputs" => [{ "type" => "tool.execution", "name" => "web_search", "arguments" => "{}" }]))

      expect(model_completion.raw_response).to be_nil
      expect(model_completion.response_tool_calls).to be_nil
      expect { llm.send(:ensure_model_completion_present!, model_completion) }.to raise_error(Raif::Errors::BlankResponseError)
    end
  end

  describe "web search results" do
    let(:model_completion) do
      build_completion(max_completion_tokens: 1000, available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch])
    end

    def search_entry(id, results)
      payload = results.each_with_index.to_h do |(url, title), index|
        ["search-result://#{id}#{index}", { "url" => url, "title" => title, "source" => "brave", "description" => "..." }]
      end
      {
        "type" => "tool.execution",
        "id" => "tool_exec_#{id}",
        "name" => "web_search",
        "arguments" => "{\"query\": \"ecb #{id}\"}",
        "info" => { "result" => JSON.generate(payload) }
      }
    end

    def body(text, *entries)
      {
        "conversation_id" => "conv_1",
        "outputs" => [*entries, { "type" => "message.output", "role" => "assistant", "content" => [{ "type" => "text", "text" => text }] }],
        "usage" => { "prompt_tokens" => 10, "completion_tokens" => 20, "total_tokens" => 30 }
      }
    end

    let(:first_search) do
      search_entry("a", [["https://www.ecb.europa.eu/press/pr.html?utm_source=brave", "Decisions"], ["https://example.com/news", "News"]])
    end
    let(:second_search) { search_entry("b", [["https://example.com/news", "News again"], ["https://example.org/analysis/", "Analysis"]]) }

    def update(json)
      llm.send(:update_model_completion, model_completion, json)
    end

    it "cites the search results the answer links to, in link order, once each" do
      update(body("See [analysis](https://example.org/analysis/) and https://www.ecb.europa.eu/press/pr.html. " \
        "Also [the ECB](https://www.ecb.europa.eu/press/pr.html?utm_medium=x).", first_search, second_search))

      expect(model_completion.citations).to eq([
        { "url" => "https://example.org/analysis/", "title" => "Analysis" },
        { "url" => "https://www.ecb.europa.eu/press/pr.html", "title" => "Decisions" }
      ])
    end

    it "cites a result whose URL holds parentheses, linked or bare" do
      planet = search_entry("p", [["https://en.wikipedia.org/wiki/Mercury_(planet)", "Mercury"], ["https://example.com/a_(b)", "B"]])

      update(body("See [Mercury](https://en.wikipedia.org/wiki/Mercury_(planet)) (and https://example.com/a_(b)).", planet))

      expect(model_completion.citations.map { |citation| citation["url"] })
        .to eq(%w[https://en.wikipedia.org/wiki/Mercury_(planet) https://example.com/a_(b)])
    end

    it "cites nothing when the answer links none of the results" do
      update(body("Rates rose. Background: https://en.wikipedia.org/wiki/ECB", first_search))

      expect(model_completion.citations).to eq([])
    end

    it "reports each search as a provider-managed tool call with every page it returned" do
      update(body("No links here.", first_search, second_search))

      calls = model_completion.provider_managed_tool_calls
      expect(calls.map { |call| call["provider_tool_call_id"] }).to eq(%w[tool_exec_a tool_exec_b])
      expect(calls.first["arguments"]).to eq({ "query" => "ecb a" })
      expect(calls.map { |call| call["inferred"] }).to eq([false, false])
      expect(model_completion.web_search_source_urls).to eq(%w[
        https://www.ecb.europa.eu/press/pr.html https://example.com/news https://example.org/analysis/
      ])
    end

    it "lists under each search only the pages that search returned, whatever the answer cites" do
      update(body("See [analysis](https://example.org/analysis/).", first_search, second_search))

      sources = model_completion.provider_managed_tool_calls.map { |call| call["sources"].map { |source| source["url"] } }
      expect(sources).to eq([
        %w[https://www.ecb.europa.eu/press/pr.html https://example.com/news],
        %w[https://example.com/news https://example.org/analysis/]
      ])
      expect(model_completion.provider_managed_tool_calls).to all(satisfy { |call| !call.key?("sources_complete") })
    end

    it "reads search results whose info arrived as a JSON string, as streamed entries carry it" do
      entry = first_search.merge("info" => JSON.generate(first_search["info"]))

      expect(Raif::Concerns::Llms::Mistral::ResponseParsing.search_results(entry).map { |result| result["url"] })
        .to eq(%w[https://www.ecb.europa.eu/press/pr.html https://example.com/news])
    end
  end
end
