# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Anthropic, type: :model do
  # These cassettes exercise the legacy protocol, including the JSON-tool fallback.
  # The model is retired, so they cannot be re-recorded; the registration supplies the
  # temperature (0.7) they were recorded with.
  let(:llm) do
    described_class.new(
      key: :anthropic_legacy_protocol_fixture,
      api_name: "claude-opus-4-1",
      temperature: 0.7,
      max_completion_tokens: 32_000,
      supported_provider_managed_tools: [Raif::ModelTools::ProviderManaged::WebSearch, Raif::ModelTools::ProviderManaged::CodeExecution]
    )
  end

  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:test_connection) do
    Faraday.new do |builder|
      builder.adapter :test, stubs
      builder.request :json
      builder.response :json
      builder.response :raise_error
    end
  end

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
    allow(Raif).to receive(:llm_registry).and_return(Raif.llm_registry.merge(
      anthropic_legacy_protocol_fixture: {
        llm_class: described_class, key: :anthropic_legacy_protocol_fixture, api_name: "claude-opus-4-1",
        input_token_cost: 0.000015, output_token_cost: 0.000075
      }
    ))
  end

  describe "#connection" do
    it "sends the pinned anthropic-version header" do
      expect(llm.send(:connection).headers["anthropic-version"]).to eq("2023-06-01")
    end
  end

  describe "#update_model_completion" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "anthropic_legacy_protocol_fixture",
        model_api_name: "claude-opus-4-1"
      )
    end

    def response_json_with_stop_reason(stop_reason)
      {
        "id" => "msg_123",
        "content" => [{ "type" => "text", "text" => "Hello" }],
        "stop_reason" => stop_reason,
        "usage" => { "input_tokens" => 10, "output_tokens" => 5 }
      }
    end

    it "stores the stop reason and flags a max_tokens response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_stop_reason("max_tokens"))

      expect(model_completion.response_finish_reason).to eq("max_tokens")
      expect(model_completion).to be_truncated
    end

    it "does not flag a normally completed response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_stop_reason("end_turn"))

      expect(model_completion.response_finish_reason).to eq("end_turn")
      expect(model_completion).not_to be_truncated
    end
  end

  describe "#chat" do
    context "when the response format is text" do
      it "makes a request to the Anthropic API and processes the text response", vcr: { cassette_name: "anthropic/format_text" } do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant.")

        expect(model_completion.messages).to eq([{ "role" => "user", "content" => [{ "type" => "text", "text" => "Hello" }] }])
        expect(model_completion.raw_response).to eq("Hello! How are you doing today? Is there anything I can help you with?")
        expect(model_completion.completion_tokens).to eq(20)
        expect(model_completion.prompt_tokens).to eq(14)
        expect(model_completion.total_tokens).to eq(34)
        expect(model_completion.llm_model_key).to eq("anthropic_legacy_protocol_fixture")
        expect(model_completion.model_api_name).to eq("claude-opus-4-1")
        expect(model_completion.response_format).to eq("text")
        expect(model_completion.temperature).to eq(0.7)
        expect(model_completion.system_prompt).to eq("You are a helpful assistant.")
        expect(model_completion.response_id).to eq("msg_abc123")
        expect(model_completion.response_array).to eq([{
          "type" => "text",
          "text" => "Hello! How are you doing today? Is there anything I can help you with?"
        }])
      end
    end

    context "when the response format is JSON and model does not use json_response tool" do
      it "makes a request to the Anthropic API and processes the JSON response", vcr: { cassette_name: "anthropic/format_json" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Please give me a JSON object with a name and age. Don't include any other text in your response." }],
          system_prompt: "You are a helpful assistant.",
          response_format: :json
        )

        expect(model_completion.raw_response).to eq("{\n    \"name\": \"John Doe\",\n    \"age\": 35\n}")
        expect(model_completion.completion_tokens).to eq(23)
        expect(model_completion.prompt_tokens).to eq(35)
        expect(model_completion.total_tokens).to eq(58)
        expect(model_completion.llm_model_key).to eq("anthropic_legacy_protocol_fixture")
        expect(model_completion.model_api_name).to eq("claude-opus-4-1")
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.response_id).to eq("msg_abc123")
        expect(model_completion.response_array).to eq([{ "type" => "text", "text" => "{\n    \"name\": \"John Doe\",\n    \"age\": 35\n}" }])
      end
    end

    context "when the response format is JSON and model uses json_response tool" do
      let(:test_task) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "extracts JSON response from json_response tool call", vcr: { cassette_name: "anthropic/format_json_with_tool" } do
        model_completion = llm.chat(
          messages: [{
            role: "user",
            content: "Please give me a JSON object with a joke and answer. Don't include any other text in your response."
          }],
          response_format: :json,
          source: test_task
        )

        expected_json = JSON.generate({
          "joke" => "Why don't scientists trust atoms?",
          "answer" => "Because they make up everything!"
        })

        expect(model_completion.raw_response).to eq(expected_json)
        expect(model_completion.response_tool_calls).to eq([
          {
            "provider_tool_call_id" => "toolu_abc123",
            "name" => "json_response",
            "arguments" => {
              "joke" => "Why don't scientists trust atoms?",
              "answer" => "Because they make up everything!"
            }
          }
        ])
        expect(model_completion.completion_tokens).to eq(80)
        expect(model_completion.prompt_tokens).to eq(371)
        expect(model_completion.total_tokens).to eq(451)
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.response_id).to eq("msg_abc123")
        expect(model_completion.response_array).to eq([{
          "id" => "toolu_abc123",
          "input" => {
            "answer" => "Because they make up everything!",
            "joke" => "Why don't scientists trust atoms?"
          },
          "name" => "json_response",
          "type" => "tool_use"
        }])
      end
    end

    context "when JSON response format is requested but model returns mixed content" do
      let(:test_task) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "extracts JSON from the json_response tool ignoring text content", vcr: { cassette_name: "anthropic/format_json_with_mixed_content" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Tell me a joke" }],
          response_format: :json,
          source: test_task
        )

        expected_json = JSON.generate({
          "joke" => "What do you call a fish wearing a crown?",
          "answer" => "King Neptune!"
        })

        expect(model_completion.raw_response).to eq(expected_json)
        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "toolu_abc123",
          "name" => "json_response",
          "arguments" => {
            "joke" => "What do you call a fish wearing a crown?",
            "answer" => "King Neptune!"
          }
        }])
      end
    end

    context "when JSON response format is requested but no json_response tool is used" do
      let(:test_task) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "falls back to extracting text response when no json_response tool is found",
        vcr: { cassette_name: "anthropic/format_json_with_no_tool_use" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Tell me a joke" }],
          response_format: :json,
          source: test_task
        )

        expect(model_completion.raw_response).to eq("{\"joke\":\"Why did the chicken cross the road?\",\"answer\":\"To get to the other side!\"}")
        expect(model_completion.response_tool_calls).to be_nil
      end
    end

    context "when the model does not accept a temperature" do
      let(:llm) { Raif.llm(:anthropic_claude_5_5_opus) }
      let(:sent_bodies) { [] }

      before do
        allow(llm).to receive(:connection).and_return(test_connection)

        stubs.post("messages") do |env|
          sent_bodies << JSON.parse(env.request_body)
          [
            200,
            { "Content-Type" => "application/json" },
            {
              "id" => "msg_123",
              "content" => [{ "type" => "text", "text" => "Hi" }],
              "stop_reason" => "end_turn",
              "usage" => { "input_tokens" => 3, "output_tokens" => 1 }
            }
          ]
        end
      end

      it "neither sends nor saves a temperature, even when the caller sets one" do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], temperature: 0.4)

        expect(sent_bodies.size).to eq(1)
        expect(sent_bodies.first).not_to have_key("temperature")
        expect(model_completion.raw_response).to eq("Hi")
        expect(model_completion.reload.temperature).to be_nil
      end
    end

    context "when JSON response format is requested but content is nil" do
      let(:response_body) do
        {
          "usage" => { "input_tokens" => 5, "output_tokens" => 0 }
        }
      end

      before do
        allow(llm).to receive(:connection).and_return(test_connection)

        stubs.post("messages") do |_env|
          [200, { "Content-Type" => "application/json" }, response_body]
        end
      end

      it "raises BlankResponseError when content is missing" do
        expect do
          llm.chat(
            messages: [{ role: "user", content: "Hello" }],
            response_format: :json
          )
        end.to raise_error(Raif::Errors::BlankResponseError, /\(finish reason: none\)\z/)
      end
    end

    context "when the model refuses the prompt" do
      let(:request_count) { [0] }
      let(:content) { [] }

      before do
        allow(llm).to receive(:connection).and_return(test_connection)

        stubs.post("messages") do |_env|
          request_count[0] += 1
          [
            200,
            { "Content-Type" => "application/json" },
            { "id" => "msg_refused", "content" => content, "stop_reason" => "refusal", "usage" => { "input_tokens" => 4, "output_tokens" => 0 } }
          ]
        end
      end

      it "raises RefusalError on the first attempt instead of retrying a blank response" do
        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }], response_format: :json)
        end.to raise_error(Raif::Errors::RefusalError, /\(finish reason: refusal\)\z/)

        expect(request_count[0]).to eq(1)

        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.retry_count).to eq(0)
        expect(model_completion.failure_error).to eq("Raif::Errors::RefusalError")
        expect(model_completion.response_finish_reason).to eq("refusal")
      end

      context "when the refusal arrives after partial output" do
        let(:content) { [{ "type" => "text", "text" => "Here is the first part of" }] }

        it "raises RefusalError rather than completing with the partial output" do
          expect do
            llm.chat(messages: [{ role: "user", content: "Hello" }])
          end.to raise_error(Raif::Errors::RefusalError)

          expect(Raif::ModelCompletion.last).to be_failed
        end
      end
    end

    context "when using developer-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "anthropic/format_json_with_developer_managed_tool" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        )

        expect(model_completion.raw_response).to eq("I'll fetch the content of the Wall Street Journal homepage for you.")
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_array).to eq([
          {
            "type" => "text",
            "text" => "I'll fetch the content of the Wall Street Journal homepage for you."
          },
          {
            "id" => "toolu_abc123",
            "input" => { "url" => "https://www.wsj.com" },
            "name" => "fetch_url",
            "type" => "tool_use"
          }
        ])

        expect(model_completion.response_tool_calls).to eq([
          {
            "provider_tool_call_id" => "toolu_abc123",
            "name" => "fetch_url",
            "arguments" => { "url" => "https://www.wsj.com" }
          }
        ])
      end
    end

    context "when using provider-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "anthropic/format_json_with_provider_managed_tool" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What are the latest developments in Ruby on Rails?" }],
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
        )

        expect(model_completion.raw_response).to eq("Based on the search results, here are the latest developments in Ruby on Rails:\n\n1. Recent Versions and Release Strategy\n\nRuby on Rails 8.0.0 was released on November 8, 2024, introducing fundamental shifts in Rails development that enable individual developers to host and manage their applications independently\n. \nStarting with version 7.2, each minor release now follows a fixed support schedule: 1 year for bug fixes and 2 years for security fixes\n.\n\n2. Technological Improvements\n\nWith the 7th version, Rails introduced Hotwire, which solved frontend development challenges and made Ruby on Rails a true full-stack framework. Developers can now build fast, interactive UIs while relying less on JavaScript\n.\n\n3. Community and Popularity\n\nRuby on Rails has experienced a resurgence in recent years. The Hired 2023 State of Software Engineers report found it was the most in-demand skill for software engineering roles, with Ruby on Rails proficiency resulting in 1.64 times more interviews\n.\n\n4. Key Trends in 2025\n- \nPerformance remains a key focus, with an exciting change being a major emphasis on SQLite databases. Previously seen as a lightweight database for prototyping, it's now receiving more attention\n\n\n- \nWhile no longer setting trends as it did in the 2000s, Rails continues to update and improve its best practices. It remains a solid choice for building scalable, high-quality applications without reinventing the wheel\n\n\n5. Ongoing Development\n\nThe resurgence has been significantly bolstered by innovations like Hotwire and improvements in JavaScript integration\n. \nThe framework continues to get stronger with regular updates, becoming faster, more secure, and better at working with modern frameworks\n.\n\nUnique Selling Points:\n- \nRails enables teams to rapidly develop innovative web apps, with a focus on speed of development. Development teams can produce more with the same or fewer resources\n\n- \nIt provides ready-to-use tools that help developers build websites and apps faster, allowing them to focus on creating great features\n\n\nThe framework remains popular among major companies, \nincluding Airbnb, Basecamp, GitHub, Hulu, and Shopify\n. \nIt continues to be a reliable and versatile choice for all kinds of projects, from startups to business expansions, providing tools and efficiency to help developers succeed\n.") # rubocop:disable Layout/LineLength
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::ProviderManaged::WebSearch"])
        expect(model_completion.response_array.map{|v| v["type"] }).to eq([
          "server_tool_use",
          "web_search_tool_result",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text",
          "text"
        ])

        # Test that citations are extracted from web search results
        expect(model_completion.citations).to eq([
          {
            "url" => "https://en.wikipedia.org/wiki/Ruby_on_Rails",
            "title" => "Ruby on Rails - Wikipedia"
          },
          {
            "url" => "https://endoflife.date/rails",
            "title" => "Ruby on Rails | endoflife.date"
          },
          {
            "url" => "https://rubyroidlabs.com/blog/2025/03/ror-trends/",
            "title" => "Ruby on Rails Trends 2025: Key Updates and Insights"
          },
          {
            "url" => "https://devops.com/the-ruby-on-rails-resurgence-2/",
            "title" => "Best of 2024: The Ruby on Rails Resurgence - DevOps.com"
          }
        ])
      end
    end

    context "streaming" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(10)
      end

      it "streams a text response correctly", vcr: { cassette_name: "anthropic/streaming_text" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Hello" }]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("Hi there! How are you doing today? Is there anything I can help you with?")
        expect(model_completion.completion_tokens).to eq(21)
        expect(model_completion.prompt_tokens).to eq(8)
        expect(model_completion.total_tokens).to eq(29)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{ "role" => "user", "content" => [{ "type" => "text", "text" => "Hello" }] }])

        expect(deltas).to eq([
          "Hi there! How are you doing",
          " today? Is there anything I can help",
          " you with?"
        ])
      end

      it "raises RefusalError after the partial deltas of a streamed refusal",
        vcr: { cassette_name: "anthropic/streaming_refusal", match_requests_on: [:method, :uri] } do
        deltas = []

        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }]) do |_model_completion, delta, _sse_event|
            deltas << delta
          end
        end.to raise_error(Raif::Errors::RefusalError)

        expect(deltas).to eq(["Here is the first part of"])
        expect(Raif::ModelCompletion.last).to be_failed
        expect(Raif::ModelCompletion.last.retry_count).to eq(0)
      end

      it "streams a json response correctly", vcr: { cassette_name: "anthropic/streaming_json" } do
        system_prompt = "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key and a single `answer` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength

        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Can you you tell me a joke? Respond in json." }],
          system_prompt: system_prompt,
          response_format: :json
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("{\n    \"joke\": \"Why don't scientists trust atoms?\",\n    \"answer\": \"Because they make up everything!\"\n}") # rubocop:disable Layout/LineLength
        expect(model_completion.parsed_response).to eq({
          "joke" => "Why don't scientists trust atoms?",
          "answer" => "Because they make up everything!"
        })
        expect(model_completion.completion_tokens).to eq(32)
        expect(model_completion.prompt_tokens).to eq(70)
        expect(model_completion.total_tokens).to eq(102)
        expect(model_completion).to be_persisted
        expect(model_completion.response_array).to eq([{
          "type" => "text",
          "text" => "{\n    \"joke\": \"Why don't scientists trust atoms?\",\n    \"answer\": \"Because they make up everything!\"\n}"
        }])

        expect(deltas).to eq([
          "{\n    \"joke\":",
          " \"Why don't scientists",
          " trust atoms?",
          "\",\n    \"answer",
          "\": \"Because they make",
          " up everything!\"\n}"
        ])
      end

      it "streams a response with tool calls correctly", vcr: { cassette_name: "anthropic/streaming_tool_calls" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("I'll fetch the content of the Wall Street Journal homepage for you.")
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "toolu_abc123",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])

        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "role" => "user",
          "content" => [{
            "type" => "text",
            "text" => "What's on the homepage of https://www.wsj.com today?"
          }]
        }])

        expect(deltas).to eq(["I'll fetch", " the content", " of the Wall", " Street Journal homepage for", " you."])
      end

      it "handles streaming errors", vcr: { cassette_name: "anthropic/streaming_error" } do
        expect do
          llm.chat(
            messages: [{ role: "user", content: "trigger error" }]
          ) do # empty block to trigger streaming
          end
        end.to raise_error(Raif::Errors::StreamingError) do |error|
          expect(error.message).to start_with("[overloaded_error] Anthropic's API is temporarily overloaded. Please try again in a few minutes. (code=, event=") # rubocop:disable Layout/LineLength
          expect(error.type).to eq("overloaded_error")
          expect(error.event).to eq({
            "type" => "error",
            "error" => {
              "type" => "overloaded_error",
              "message" => "Anthropic's API is temporarily overloaded. Please try again in a few minutes."
            }
          })
        end
      end
    end

    context "error handling" do
      before do
        allow(llm).to receive(:connection).and_return(test_connection)
      end

      context "when the API returns a 400-level error" do
        let(:error_response_body) do
          <<~JSON
            {
              "error": {
                "message": "API rate limit exceeded",
                "type": "rate_limit_error"
              }
            }
          JSON
        end

        before do
          stubs.post("messages") do |_env|
            raise Faraday::ClientError.new(
              "Rate limited",
              { status: 429, body: error_response_body }
            )
          end

          allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
        end

        it "raises a Faraday::ClientError with the error message" do
          expect do
            llm.chat(message: "Hello")
          end.to raise_error(Faraday::ClientError)
        end
      end

      context "when the API returns a 500-level error" do
        let(:error_response_body) do
          <<~JSON
            {
              "type": "error",
              "error": {
                "type": "server_error",
                "message": "Internal server error"
              }
            }
          JSON
        end

        before do
          stubs.post("messages") do |_env|
            raise Faraday::ServerError.new(
              "Internal server error",
              { status: 500, body: error_response_body }
            )
          end

          allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
        end

        it "raises a Faraday::ServerError with the error message" do
          expect do
            llm.chat(message: "Hello")
          end.to raise_error(Faraday::ServerError)
        end
      end
    end
  end

  describe "#build_tools_parameter" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "anthropic_legacy_protocol_fixture",
        model_api_name: "claude-opus-4-1",
        available_model_tools: available_model_tools,
        response_format: response_format,
        source: source
      )
    end

    let(:response_format) { "text" }
    let(:source) { nil }

    context "with no tools and text response format" do
      let(:available_model_tools) { [] }

      it "returns an empty array" do
        result = llm.send(:build_tools_parameter, model_completion)
        expect(result).to eq([])
      end
    end

    context "with JSON response format and schema" do
      let(:available_model_tools) { [] }
      let(:response_format) { "json" }
      let(:source) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "includes json_response tool when JSON format is requested with schema" do
        result = llm.send(:build_tools_parameter, model_completion)

        expect(result).to eq([{
          name: "json_response",
          description: "Generate a structured JSON response based on the provided schema.",
          input_schema: {
            type: "object",
            additionalProperties: false,
            required: ["joke", "answer"],
            properties: {
              joke: { type: "string" },
              answer: { type: "string" }
            }
          }
        }])
      end
    end

    context "with JSON response format on a model that supports strict tool use" do
      let(:llm) { Raif.llm(:anthropic_claude_5_sonnet) }
      # WebSearch suppresses native structured outputs (citations
      # incompatibility), forcing the synthetic json_response tool path --
      # strict mode is what keeps that path schema-enforced.
      let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::WebSearch] }
      let(:response_format) { "json" }
      let(:source) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "marks the json_response tool strict so the API enforces the input schema" do
        result = llm.send(:build_tools_parameter, model_completion)

        tool = result.find { |t| t[:name] == "json_response" }
        expect(tool).to be_present
        expect(tool[:strict]).to eq(true)
        expect(tool[:input_schema]).to eq({
          type: "object",
          additionalProperties: false,
          required: ["joke", "answer"],
          properties: {
            joke: { type: "string" },
            answer: { type: "string" }
          }
        })
      end
    end

    context "with developer-managed tools" do
      let(:available_model_tools) { [Raif::TestModelTool] }

      it "formats developer-managed tools correctly" do
        result = llm.send(:build_tools_parameter, model_completion)

        expect(result).to eq([{
          name: "test_model_tool",
          description: "Mock Tool Description",
          input_schema: {
            type: "object",
            additionalProperties: false,
            required: ["items"],
            properties: {
              items: {
                type: "array",
                items: {
                  type: "object",
                  additionalProperties: false,
                  properties: {
                    title: { type: "string", description: "The title of the item" },
                    description: { type: "string" }
                  },
                  required: ["title", "description"]
                }
              }
            }
          }
        }])
      end
    end

    context "with provider-managed tools" do
      context "with WebSearch tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::WebSearch] }

        it "formats WebSearch tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{
            type: "web_search_20250305",
            name: "web_search",
            max_uses: 5
          }])
        end
      end

      context "with CodeExecution tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::CodeExecution] }

        it "formats CodeExecution tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{
            type: "code_execution_20250522",
            name: "code_execution"
          }])
        end
      end

      context "with ImageGeneration tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::ImageGeneration] }

        it "raises Raif::Errors::UnsupportedFeatureError" do
          expect do
            llm.send(:build_tools_parameter, model_completion)
          end.to raise_error(Raif::Errors::UnsupportedFeatureError)
        end
      end
    end

    context "with mixed tool types and JSON response" do
      let(:available_model_tools) { [Raif::TestModelTool, Raif::ModelTools::ProviderManaged::WebSearch] }
      let(:response_format) { "json" }
      let(:source) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }

      it "includes json_response tool and formats all tools correctly" do
        result = llm.send(:build_tools_parameter, model_completion)

        expect(result).to contain_exactly(
          {
            name: "json_response",
            description: "Generate a structured JSON response based on the provided schema.",
            input_schema: {
              type: "object",
              additionalProperties: false,
              required: ["joke", "answer"],
              properties: {
                joke: { type: "string" },
                answer: { type: "string" }
              }
            }
          },
          {
            name: "test_model_tool",
            description: "Mock Tool Description",
            input_schema: {
              type: "object",
              additionalProperties: false,
              required: ["items"],
              properties: {
                items: {
                  type: "array",
                  items: {
                    type: "object",
                    additionalProperties: false,
                    properties: {
                      title: { type: "string", description: "The title of the item" },
                      description: { type: "string" }
                    },
                    required: ["title", "description"]
                  }
                }
              }
            }
          },
          {
            type: "web_search_20250305",
            name: "web_search",
            max_uses: 5
          }
        )
      end
    end

    context "when native tool use is not supported" do
      let(:available_model_tools) { [Raif::TestModelTool] }

      before do
        allow(llm).to receive(:supports_native_tool_use?).and_return(false)
      end

      it "does not include developer-managed tools" do
        result = llm.send(:build_tools_parameter, model_completion)
        expect(result).to eq([])
      end
    end
  end

  describe "#format_messages" do
    it "formats an interleaved multi-tool-call turn into paired tool_use/tool_result messages" do
      messages = [
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "toolu_1",
          "name" => "wikipedia_search",
          "arguments" => { "query" => "France" },
          "assistant_message" => "Let me search and fetch."
        },
        { "type" => "tool_call_result", "provider_tool_call_id" => "toolu_1", "name" => "wikipedia_search", "result" => { "ok" => true } },
        { "type" => "tool_call", "provider_tool_call_id" => "toolu_2", "name" => "fetch_url", "arguments" => { "url" => "https://example.com" } },
        { "type" => "tool_call_result", "provider_tool_call_id" => "toolu_2", "name" => "fetch_url", "result" => { "ok" => true } }
      ]

      expect(llm.format_messages(messages)).to eq([
        {
          "role" => "assistant",
          "content" => [
            { "type" => "text", "text" => "Let me search and fetch." },
            { "type" => "tool_use", "id" => "toolu_1", "name" => "wikipedia_search", "input" => { "query" => "France" } }
          ]
        },
        {
          "role" => "user",
          "content" => [{ "type" => "tool_result", "tool_use_id" => "toolu_1", "content" => "{\"ok\":true}" }]
        },
        {
          "role" => "assistant",
          "content" => [{ "type" => "tool_use", "id" => "toolu_2", "name" => "fetch_url", "input" => { "url" => "https://example.com" } }]
        },
        {
          "role" => "user",
          "content" => [{ "type" => "tool_result", "tool_use_id" => "toolu_2", "content" => "{\"ok\":true}" }]
        }
      ])
    end

    it "formats the messages correctly with a string as the content" do
      messages = [{ "role" => "user", "content" => "Hello" }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
    end

    it "formats the messages correctly with an array as the content" do
      messages = [{ "role" => "user", "content" => ["Hello", "World"] }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "content" => [
            { "type" => "text", "text" => "Hello" },
            { "type" => "text", "text" => "World" }
          ]
        }
      ])
    end

    it "formats the messages correctly with an image" do
      image_path = Raif::Engine.root.join("spec/fixtures/files/cultivate.png")
      image = Raif::ModelImageInput.new(input: image_path)
      messages = [{
        "role" => "user",
        "content" => [
          { "text" => "Hello" },
          image
        ]
      }]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "content" => [
            { "text" => "Hello" },
            {
              "type" => "image",
              "source" => {
                "type" => "base64",
                "media_type" => "image/png",
                "data" => Base64.strict_encode64(File.read(image_path))
              }
            }
          ]
        }
      ])
    end

    it "formats the messages correctly when using image_url" do
      image_url = "https://example.com/image.png"
      image = Raif::ModelImageInput.new(url: image_url)
      messages = [{ "role" => "user", "content" => [image] }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "content" => [
            {
              "type" => "image",
              "source" => {
                "type" => "url",
                "url" => image_url
              }
            }
          ]
        }
      ])
    end

    it "formats the messages correctly with a file" do
      file_path = Raif::Engine.root.join("spec/fixtures/files/test.pdf")
      file = Raif::ModelFileInput.new(input: file_path)
      messages = [{
        "role" => "user",
        "content" => [
          "What's in this file?",
          file
        ]
      }]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "content" => [
            { "type" => "text", "text" => "What's in this file?" },
            {
              "type" => "document",
              "source" => {
                "type" => "base64",
                "media_type" => "application/pdf",
                "data" => Base64.strict_encode64(File.read(file_path))
              }
            }
          ]
        }
      ])
    end

    it "formats the messages correctly when using file_url" do
      file_url = "https://example.com/file.pdf"
      file = Raif::ModelFileInput.new(url: file_url)
      messages = [{ "role" => "user", "content" => [file] }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "content" => [
            {
              "type" => "document",
              "source" => {
                "type" => "url",
                "url" => file_url
              }
            }
          ]
        }
      ])
    end

    it "consolidates consecutive user-role tool results and user messages" do
      messages = [
        {
          "type" => "tool_call_result",
          "provider_tool_call_id" => "call_123",
          "name" => "fetch_url",
          "result" => { "content" => "Page content here" }
        },
        { "role" => "user", "content" => "Summarize it" }
      ]

      expect(llm.format_messages(messages)).to eq([
        {
          "role" => "user",
          "content" => [
            {
              "type" => "tool_result",
              "tool_use_id" => "call_123",
              "content" => "{\"content\":\"Page content here\"}"
            },
            { "type" => "text", "text" => "Summarize it" }
          ]
        }
      ])
    end

    it "leaves non-consecutive same-role messages unchanged" do
      messages = [
        { "role" => "user", "content" => "First" },
        { "role" => "assistant", "content" => "Second" },
        { "role" => "user", "content" => "Third" }
      ]

      expect(llm.format_messages(messages)).to eq([
        { "role" => "user", "content" => [{ "type" => "text", "text" => "First" }] },
        { "role" => "assistant", "content" => [{ "type" => "text", "text" => "Second" }] },
        { "role" => "user", "content" => [{ "type" => "text", "text" => "Third" }] }
      ])
    end
  end

  # Degenerate tool-input shapes models have been observed to emit: payload
  # nested under a json_response key, double-encoded JSON strings, and stub
  # inputs that carry none of the schema's properties.
  describe "#extract_json_response normalization" do
    let(:schema) do
      {
        type: "object",
        additionalProperties: false,
        required: ["joke", "answer"],
        properties: {
          joke: { type: "string", minLength: 5 },
          answer: { type: "string" }
        }
      }
    end

    let(:model_completion) do
      instance_double(Raif::ModelCompletion, json_response_schema: schema)
    end

    def response_with_tool_input(input, text_blocks: [])
      content = text_blocks.map { |text| { "type" => "text", "text" => text } }
      content << { "type" => "tool_use", "name" => "json_response", "input" => input }
      { "content" => content }
    end

    it "passes a schema-conforming input through unchanged" do
      resp = response_with_tool_input({ "joke" => "A joke", "answer" => "An answer" })

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "A joke", "answer" => "An answer" })
    end

    it "unwraps a payload nested under a json_response key" do
      resp = response_with_tool_input({ "json_response" => { "joke" => "A joke", "answer" => "An answer" } })

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "A joke", "answer" => "An answer" })
    end

    it "decodes a double-encoded payload (single key whose value is a JSON string)" do
      resp = response_with_tool_input({ "json_response" => { "joke" => "A joke", "answer" => "An answer" }.to_json })

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "A joke", "answer" => "An answer" })
    end

    it "falls back to text blocks when the tool input carries none of the schema's properties" do
      json_in_text = { "joke" => "From text", "answer" => "Also from text" }.to_json
      resp = response_with_tool_input({ "query" => "forecast" }, text_blocks: [json_in_text])

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "From text", "answer" => "Also from text" })
    end

    it "falls back to text blocks when the tool input only partially satisfies the schema" do
      json_in_text = { "joke" => "From text", "answer" => "Also from text" }.to_json
      resp = response_with_tool_input({ "joke" => "Incomplete" }, text_blocks: [json_in_text])

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "From text", "answer" => "Also from text" })
    end

    it "falls back to text blocks when the tool input violates a stripped constraint" do
      json_in_text = { "joke" => "From text", "answer" => "Also from text" }.to_json
      resp = response_with_tool_input({ "joke" => "No", "answer" => "An answer" }, text_blocks: [json_in_text])

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(JSON.parse(extracted)).to eq({ "joke" => "From text", "answer" => "Also from text" })
    end

    it "returns empty text when a stub input has no usable candidate and no text blocks exist" do
      resp = response_with_tool_input({ "query" => {} })

      extracted = llm.send(:extract_json_response, resp, model_completion)
      expect(extracted).to eq("")
    end

    it "passes the input through unchanged when no schema is available" do
      resp = response_with_tool_input({ "query" => "forecast" })

      extracted = llm.send(:extract_json_response, resp, instance_double(Raif::ModelCompletion, json_response_schema: nil))
      expect(JSON.parse(extracted)).to eq({ "query" => "forecast" })
    end
  end

  describe "#build_forced_tool_choice" do
    it "returns the correct format for forcing a specific tool" do
      result = llm.build_forced_tool_choice("agent_final_answer")
      expect(result).to eq({ "type" => "tool", "name" => "agent_final_answer", "disable_parallel_tool_use" => true })
    end
  end

  describe "#build_required_tool_choice" do
    it "returns the correct format for requiring any tool" do
      expect(llm.build_required_tool_choice).to eq({ "type" => "any", "disable_parallel_tool_use" => true })
    end
  end

  it "saves the web search citations of a streamed response" do
    citation = { type: "web_search_result_location", url: "https://example.com/ruby", title: "Ruby", cited_text: "Ruby", encrypted_index: "abc" }
    events = [
      { type: "message_start", message: { id: "msg_123", content: [], usage: { input_tokens: 10 } } },
      { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
      { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "Ruby is a language." } },
      { type: "content_block_delta", index: 0, delta: { type: "citations_delta", citation: citation } },
      { type: "content_block_stop", index: 0 },
      { type: "message_delta", delta: { stop_reason: "end_turn" }, usage: { output_tokens: 5 } },
      { type: "message_stop" }
    ]
    stub_request(:post, "https://api.anthropic.com/v1/messages").to_return(
      status: 200,
      body: events.map { |event| "event: #{event[:type]}\ndata: #{event.to_json}\n\n" }.join
    )

    model_completion = Raif.llm(:anthropic_claude_4_6_sonnet).chat(
      message: "What is Ruby?",
      available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
    ) { |_model_completion, _delta, _event| nil }

    expect(model_completion.reload.raw_response).to eq("Ruby is a language.")
    expect(model_completion.citations).to eq([{ "url" => "https://example.com/ruby", "title" => "Ruby" }])
  end

  it "saves the search and citations of a recorded web search stream", vcr: { cassette_name: "anthropic/streaming_web_search" } do
    model_completion = Raif.llm(:anthropic_claude_5_6_sonnet).chat(
      message: "Search the web once: what is the latest stable version of Ruby? Answer in one sentence and cite your source.",
      available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
    ) { |_model_completion, _delta, _event| nil }

    search = model_completion.reload.response_array.find { |block| block["type"] == "server_tool_use" }
    expect(search["input"]).to match("query" => be_present)
    expect(model_completion.raw_response).to include("Ruby")
    expect(model_completion.citations).to be_present
    expect(model_completion.citations).to all(include("url" => a_string_starting_with("https://"), "title" => be_present))
  end

  describe "a response that never matched its schema" do
    let(:llm) { Raif.llm(:anthropic_claude_4_6_sonnet) }
    let(:source) { Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }
    let(:answer) { { "joke" => "A joke", "answer" => "An answer" } }
    let(:messages_url) { "https://api.anthropic.com/v1/messages" }

    def json_message(content:, stop_reason:)
      {
        status: 200,
        headers: { "Content-Type" => "application/json" },
        body: { id: "msg_123", content: content, stop_reason: stop_reason, usage: { input_tokens: 10, output_tokens: 5 } }.to_json
      }
    end

    def event_stream(*events)
      { status: 200, body: events.map { |event| "event: #{event[:type]}\ndata: #{event.to_json}\n\n" }.join }
    end

    def streamed_text(text, stop_reason:)
      event_stream(
        { type: "message_start", message: { id: "msg_123", content: [], usage: { input_tokens: 10 } } },
        { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
        { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: text } },
        { type: "message_delta", delta: { stop_reason: stop_reason }, usage: { output_tokens: 5 } },
        { type: "message_stop" }
      )
    end

    def chat(**options, &block)
      llm.chat(messages: [{ role: "user", content: "Tell me a joke" }], response_format: :json, source: source, **options, &block)
    end

    it "sends the request again and returns the answer that matches" do
      request = stub_request(:post, messages_url).to_return(
        json_message(content: [{ type: "text", text: "{\"joke\": \"A jo" }], stop_reason: "schema_enforcement_failed"),
        json_message(content: [{ type: "text", text: answer.to_json }], stop_reason: "end_turn")
      )

      model_completion = chat

      expect(request).to have_been_requested.twice
      expect(model_completion).to be_completed
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.parsed_response).to eq(answer)
    end

    it "raises SchemaEnforcementError once the retries are used up" do
      request = stub_request(:post, messages_url).to_return(json_message(content: [], stop_reason: "schema_enforcement_failed"))

      expect { chat }.to raise_error(Raif::Errors::SchemaEnforcementError, /\(finish reason: schema_enforcement_failed\)\z/)

      expect(request).to have_been_requested.times(Raif.config.llm_request_max_retries + 1)
      expect(Raif::ModelCompletion.last).to be_failed
      expect(Raif::ModelCompletion.last.failure_error).to eq("Raif::Errors::SchemaEnforcementError")
    end

    it "does not return the text left behind when the json_response tool call is dropped" do
      stub_request(:post, messages_url).to_return(
        json_message(content: [{ type: "text", text: "Here is what I found." }], stop_reason: "schema_enforcement_failed")
      )

      expect { chat(available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]) }
        .to raise_error(Raif::Errors::SchemaEnforcementError)
    end

    it "does not return the tool calls that preceded the one that did not match" do
      stub_request(:post, messages_url).to_return(
        json_message(
          content: [{ type: "tool_use", id: "toolu_123", name: "fetch_url", input: { url: "https://example.com" } }],
          stop_reason: "schema_enforcement_failed"
        )
      )

      expect { chat(available_model_tools: [Raif::ModelTools::FetchUrl]) }.to raise_error(Raif::Errors::SchemaEnforcementError)
    end

    it "retries a stream, keeping only the output of the attempt that matched" do
      stub_request(:post, messages_url).to_return(
        streamed_text("{\"joke\": \"A jo", stop_reason: "schema_enforcement_failed"),
        streamed_text(answer.to_json, stop_reason: "end_turn")
      )
      deltas = []

      model_completion = chat { |_model_completion, delta, _sse_event| deltas << delta }

      expect(deltas).to eq(["{\"joke\": \"A jo", answer.to_json])
      expect(model_completion).to be_completed
      expect(model_completion.retry_count).to eq(1)
      expect(model_completion.parsed_response).to eq(answer)
    end

    it "raises for a stream that leaves the strict tool call open" do
      stub_request(:post, messages_url).to_return(
        event_stream(
          { type: "message_start", message: { id: "msg_123", content: [], usage: { input_tokens: 10 } } },
          { type: "content_block_start", index: 0, content_block: { type: "tool_use", id: "toolu_123", name: "json_response", input: {} } },
          { type: "content_block_delta", index: 0, delta: { type: "input_json_delta", partial_json: "{\"joke\": \"A jo" } },
          { type: "message_delta", delta: { stop_reason: "schema_enforcement_failed" }, usage: { output_tokens: 5 } },
          { type: "message_stop" }
        )
      )

      expect { chat(available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]) { nil } }
        .to raise_error(Raif::Errors::SchemaEnforcementError)
    end
  end

  describe "#build_request_parameters with prompt caching" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "anthropic_claude_4_6_sonnet",
        model_api_name: "claude-sonnet-4-6",
        temperature: 0.8,
        response_format: "text",
        system_prompt: "You are a helpful assistant"
      )
    end

    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    context "when prompt caching is enabled" do
      before { model_completion.anthropic_prompt_caching_enabled = true }

      it "includes cache_control in the request parameters" do
        expect(parameters[:cache_control]).to eq({ type: "ephemeral" })
      end
    end

    context "when prompt caching is not enabled" do
      it "does not include cache_control in the request parameters" do
        expect(parameters).not_to have_key(:cache_control)
      end
    end
  end

  describe "#build_request_parameters with native structured outputs" do
    let(:test_task) do
      Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)).tap do |task|
        allow(task).to receive(:json_response_schema).and_return({
          type: "object",
          additionalProperties: false,
          required: ["score"],
          properties: {
            score: { type: "number", minimum: 0, maximum: 1 }
          }
        })
      end
    end

    context "with a json_response_schema and a supporting model" do
      let(:llm){ Raif.llm(:anthropic_claude_4_6_sonnet) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "anthropic_claude_4_6_sonnet",
          model_api_name: "claude-sonnet-4-6",
          response_format: "json",
          source: test_task
        )
      end

      it "emits output_config.format with a strict-compatible version of the source's schema" do
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:output_config]).to eq({
          format: {
            type: "json_schema",
            schema: {
              type: "object",
              additionalProperties: false,
              required: ["score"],
              properties: {
                score: { type: "number", description: "Must be at least 0. Must be at most 1." }
              }
            }
          }
        })
      end

      it "does NOT inject a json_response function tool" do
        params = llm.send(:build_request_parameters, model_completion)

        if params[:tools].present?
          tool_names = params[:tools].map { |t| t[:name] }
          expect(tool_names).not_to include("json_response")
        else
          expect(params[:tools]).to be_blank
        end
      end

      it "sets model_completion.response_format_parameter to 'json_schema'" do
        llm.send(:build_request_parameters, model_completion)
        expect(model_completion.response_format_parameter).to eq("json_schema")
      end

      it "rejects native output that violates constraints removed from the provider schema" do
        response_json = {
          "id" => "msg_123",
          "content" => [{ "type" => "text", "text" => { score: -1 }.to_json }],
          "stop_reason" => "end_turn",
          "usage" => { "input_tokens" => 10, "output_tokens" => 5 }
        }

        expect do
          llm.send(:update_model_completion, model_completion, response_json)
        end.to raise_error(Raif::Errors::InvalidJsonResponseError) do |error|
          expect(error.message).to include("score")
        end

        expect(model_completion.reload.raw_response).to eq({ score: -1 }.to_json)
      end

      it "leaves blank responses for the existing blank-response handling" do
        response_json = {
          "id" => "msg_123",
          "content" => [],
          "stop_reason" => "end_turn",
          "usage" => { "input_tokens" => 10, "output_tokens" => 0 }
        }

        expect do
          llm.send(:update_model_completion, model_completion, response_json)
        end.not_to raise_error

        expect do
          llm.send(:ensure_model_completion_present!, model_completion)
        end.to raise_error(Raif::Errors::BlankResponseError)
      end

      it "reports JSON cut off at the output limit as a truncation" do
        response_json = {
          "id" => "msg_123",
          "content" => [{ "type" => "text", "text" => "{\"sco" }],
          "stop_reason" => "max_tokens",
          "usage" => { "input_tokens" => 10, "output_tokens" => 3 }
        }

        expect do
          llm.send(:update_model_completion, model_completion, response_json)
        end.to raise_error(Raif::Errors::TruncatedResponseError, /cut off at the output limit \(finish reason: max_tokens\)/)
      end

      it "validates a streamed response once, after its final write" do
        streamed = Raif::ModelCompletion.create!(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "anthropic_claude_4_6_sonnet",
          model_api_name: "claude-sonnet-4-6",
          response_format: "json",
          stream_response: true
        )
        allow(streamed).to receive(:json_response_schema).and_return(test_task.json_response_schema)
        events = [
          { "type" => "message_start", "message" => { "id" => "msg_123", "usage" => { "input_tokens" => 10, "output_tokens" => 0 } } },
          { "type" => "content_block_start", "index" => 0, "content_block" => { "type" => "text", "text" => "" } },
          { "type" => "content_block_delta", "index" => 0, "delta" => { "type" => "text_delta", "text" => "{\"sco" } },
          { "type" => "content_block_stop", "index" => 0 },
          { "type" => "message_delta", "delta" => { "stop_reason" => "max_tokens" }, "usage" => { "output_tokens" => 3 } },
          { "type" => "message_stop" }
        ]
        stubs = Faraday::Adapter::Test::Stubs.new
        stubs.post("messages") do |env|
          events.each do |event|
            sse = "event: #{event["type"]}\ndata: #{event.to_json}\n\n"
            env.request.on_data.call(sse, sse.bytesize, env)
          end
          [200, { "Content-Type" => "text/event-stream" }, ""]
        end
        allow(llm).to receive(:connection).and_return(Faraday.new { |builder| builder.adapter :test, stubs })
        allow(Raif.logger).to receive(:warn)

        expect do
          llm.send(:perform_model_completion!, streamed) { |_mc, _delta, _event| nil }
        end.to raise_error(Raif::Errors::TruncatedResponseError)

        expect(Raif.logger).not_to have_received(:warn).with(/could not persist final streaming state/)
        expect(streamed.reload.raw_response).to eq("{\"sco")
      end

      it "leaves truncated JSON from a refusal for the refusal handling" do
        response_json = {
          "id" => "msg_123",
          "content" => [{ "type" => "text", "text" => "{\"sco" }],
          "stop_reason" => "refusal",
          "usage" => { "input_tokens" => 10, "output_tokens" => 3 }
        }

        expect do
          llm.send(:update_model_completion, model_completion, response_json)
        end.not_to raise_error

        expect do
          llm.send(:ensure_model_completion_present!, model_completion)
        end.to raise_error(Raif::Errors::RefusalError)
      end

      it "does not validate an intermediate developer-managed tool response as final JSON" do
        response_json = {
          "id" => "msg_123",
          "content" => [
            { "type" => "text", "text" => "I'll fetch that first." },
            {
              "type" => "tool_use",
              "id" => "toolu_123",
              "name" => "fetch_url",
              "input" => { "url" => "https://example.com" }
            }
          ],
          "stop_reason" => "tool_use",
          "usage" => { "input_tokens" => 10, "output_tokens" => 5 }
        }

        expect do
          llm.send(:update_model_completion, model_completion, response_json)
        end.not_to raise_error

        expect(model_completion.response_tool_calls).to contain_exactly(
          "provider_tool_call_id" => "toolu_123",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://example.com" }
        )
      end

      it "sends no constraint the structured-output validator rejects" do
        allow(model_completion).to receive(:json_response_schema).and_return({
          type: "object",
          additionalProperties: false,
          properties: {
            probability: { type: "integer", minimum: 0, maximum: 100 },
            probabilities: { type: "array", minItems: 3, maxItems: 3, items: { type: "string" } }
          },
          required: ["probability", "probabilities"]
        })

        params = llm.send(:build_request_parameters, model_completion)
        schema = params.dig(:output_config, :format, :schema)

        expect(schema.to_s).not_to match(/maximum|minimum|maxItems|uniqueItems|multipleOf/)
        expect(schema.dig(:properties, :probabilities, :minItems)).to eq(1)
      end
    end

    context "with a json_response_schema but a non-supporting model" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "anthropic_legacy_protocol_fixture",
          model_api_name: "claude-opus-4-1",
          response_format: "json",
          source: test_task
        )
      end

      it "does NOT include output_config" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params).not_to have_key(:output_config)
      end

      it "still injects the json_response function tool (existing fallback path)" do
        params = llm.send(:build_request_parameters, model_completion)
        tool_names = params[:tools].map { |t| t[:name] }
        expect(tool_names).to include("json_response")
      end
    end

    context "with a json_response_schema, a supporting model, AND provider-managed WebSearch" do
      let(:llm){ Raif.llm(:anthropic_claude_4_6_sonnet) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "anthropic_claude_4_6_sonnet",
          model_api_name: "claude-sonnet-4-6",
          response_format: "json",
          source: test_task,
          available_model_tools: ["Raif::ModelTools::ProviderManaged::WebSearch"]
        )
      end

      it "falls back to the json_response tool path so citations are preserved" do
        params = llm.send(:build_request_parameters, model_completion)

        expect(params).not_to have_key(:output_config)
        tool_names = params[:tools].map { |t| t[:name] }
        expect(tool_names).to include("json_response")
      end
    end

    context "without a json_response_schema on a supporting model" do
      let(:llm){ Raif.llm(:anthropic_claude_4_6_sonnet) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "anthropic_claude_4_6_sonnet",
          model_api_name: "claude-sonnet-4-6",
          response_format: "text"
        )
      end

      it "does NOT include output_config (no schema to enforce)" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params).not_to have_key(:output_config)
      end
    end
  end

  describe "#build_request_parameters with required tool_choice" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "anthropic_claude_4_6_sonnet",
        model_api_name: "claude-sonnet-4-6",
        temperature: 0.8,
        response_format: "text",
        system_prompt: "You are a helpful assistant",
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::AgentFinalAnswer],
        tool_choice: "required"
      )
    end

    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    it "sets tool_choice to the required format" do
      expect(parameters[:tool_choice]).to eq({ "type" => "any", "disable_parallel_tool_use" => true })
    end

    it "allows parallel tool use in the required tool_choice when the completion allows it" do
      model_completion.allow_parallel_tool_calls = true
      expect(parameters[:tool_choice]).to eq({ "type" => "any", "disable_parallel_tool_use" => false })
    end

    it "does not include parallel_tool_calls" do
      expect(parameters).not_to have_key(:parallel_tool_calls)
    end
  end

  describe "#extract_citations" do
    context "with citations in response" do
      it "extracts citations from text blocks with citations" do
        response_json = {
          "content" => [
            {
              "type" => "text",
              "text" => "Based on the search results, here are the latest AI developments.",
              "citations" => [
                {
                  "type" => "web_search_result_location",
                  "url" => "https://example.com/ai-news",
                  "title" => "Latest AI Developments",
                  "encrypted_index" => "abc123",
                  "cited_text" => "AI technology has advanced..."
                },
                {
                  "type" => "web_search_result_location",
                  "url" => "https://example.com/tech-news",
                  "title" => "Tech Industry News",
                  "encrypted_index" => "def456",
                  "cited_text" => "The tech industry is..."
                }
              ]
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)

        expect(citations).to contain_exactly(
          { "url" => "https://example.com/ai-news", "title" => "Latest AI Developments" },
          { "url" => "https://example.com/tech-news", "title" => "Tech Industry News" }
        )
      end

      it "removes duplicate citations by URL" do
        response_json = {
          "content" => [
            {
              "type" => "text",
              "text" => "First mention of the source.",
              "citations" => [
                {
                  "type" => "web_search_result_location",
                  "url" => "https://example.com/same-url",
                  "title" => "First Title"
                }
              ]
            },
            {
              "type" => "text",
              "text" => "Second mention of the same source.",
              "citations" => [
                {
                  "type" => "web_search_result_location",
                  "url" => "https://example.com/same-url",
                  "title" => "Second Title"
                }
              ]
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)

        expect(citations).to eq([
          { "url" => "https://example.com/same-url", "title" => "First Title" }
        ])
      end
    end

    context "without citations in response" do
      it "returns empty array when no content" do
        response_json = { "content" => nil }
        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "returns empty array when no citations in text blocks" do
        response_json = {
          "content" => [
            {
              "type" => "text",
              "text" => "Some response without citations"
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "ignores non-web_search_result_location citation types" do
        response_json = {
          "content" => [
            {
              "type" => "text",
              "text" => "Response with other citation types",
              "citations" => [
                {
                  "type" => "other_citation_type",
                  "url" => "https://example.com/ignored",
                  "title" => "Should be ignored"
                }
              ]
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end
    end
  end
end
