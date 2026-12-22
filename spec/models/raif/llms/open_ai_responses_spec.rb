# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::OpenAiResponses, type: :model do
  let(:llm){ Raif.llm(:open_ai_responses_gpt_4o) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
  end

  describe "#update_model_completion" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o"
      )
    end

    it "stores the incomplete reason and flags a response that hit the max output token limit as truncated" do
      response_json = {
        "id" => "resp_123",
        "status" => "incomplete",
        "incomplete_details" => { "reason" => "max_output_tokens" },
        "output" => [
          {
            "id" => "fc_123",
            "type" => "function_call",
            "status" => "incomplete",
            "call_id" => "call_123",
            "name" => "wikipedia_search",
            "arguments" => "{\"query\":\"capital of Fra"
          }
        ],
        "usage" => { "input_tokens" => 100, "output_tokens" => 32_768, "total_tokens" => 32_868 }
      }

      llm.send(:update_model_completion, model_completion, response_json)

      expect(model_completion.response_finish_reason).to eq("max_output_tokens")
      expect(model_completion).to be_truncated
    end

    it "stores the status for a completed response and does not flag it as truncated" do
      response_json = {
        "id" => "resp_123",
        "status" => "completed",
        "output" => [
          {
            "id" => "msg_123",
            "type" => "message",
            "status" => "completed",
            "role" => "assistant",
            "content" => [{ "type" => "output_text", "annotations" => [], "text" => "Hello" }]
          }
        ],
        "usage" => { "input_tokens" => 10, "output_tokens" => 5, "total_tokens" => 15 }
      }

      llm.send(:update_model_completion, model_completion, response_json)

      expect(model_completion.response_finish_reason).to eq("completed")
      expect(model_completion).not_to be_truncated
    end
  end

  describe "#chat" do
    context "when the response format is text" do
      it "makes a request to the OpenAI Responses API and processes the response", vcr: { cassette_name: "open_ai_responses/format_text" } do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant")

        expect(model_completion.raw_response).to eq("Hi there! How can I assist you today?")
        expect(model_completion.completion_tokens).to eq(11)
        expect(model_completion.prompt_tokens).to eq(17)
        expect(model_completion.total_tokens).to eq(28)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "input_text" }] }])
        expect(model_completion.system_prompt).to eq("You are a helpful assistant")
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(nil)
        expect(model_completion.response_format).to eq("text")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("open_ai_responses_gpt_4o")
        expect(model_completion.model_api_name).to eq("gpt-4o")
        expect(model_completion.response_format_parameter).to be_nil
        expect(model_completion.response_id).to eq("resp_abc123")
        expect(model_completion.response_array).to eq([
          {
            "id" => "msg_abc123",
            "type" => "message",
            "status" => "completed",
            "content" => [
              {
                "type" => "output_text",
                "annotations" => [],
                "logprobs" => [],
                "text" => "Hi there! How can I assist you today?"
              }
            ],
            "role" => "assistant"
          }
        ])
      end

      context "when using a model without temperature support" do
        let(:llm) { Raif.llm(:open_ai_responses_gpt_5_6_terra) }

        it "makes a request to the OpenAI API and processes the response", vcr: { cassette_name: "open_ai_responses/format_text_gpt_5_6_terra" } do
          model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant")

          expect(model_completion.raw_response).to eq("Hello! How can I assist you today?")
          expect(model_completion.completion_tokens).to eq(15)
          expect(model_completion.prompt_tokens).to eq(16)
          expect(model_completion.total_tokens).to eq(31)
          expect(model_completion).to be_persisted
          expect(model_completion.temperature).to eq(nil) # the model does not support temperature
        end
      end
    end

    context "when the response format is json" do
      it "makes a request to the OpenAI Responses API and processes the response", vcr: { cassette_name: "open_ai_responses/format_json" } do
        messages = [
          { role: "user", content: "Hello" },
          { role: "assistant", content: "Hello! How can I assist you today?" },
          { role: "user", content: "Can you you tell me a joke? Respond in json." },
        ]

        system_prompt = "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength

        model_completion = llm.chat(messages: messages, response_format: :json, system_prompt: system_prompt)

        expect(model_completion.raw_response).to eq("{\n    \"joke\": \"Why don't skeletons fight each other? They don't have the guts.\"\n}")
        expect(model_completion.parsed_response).to eq({ "joke" => "Why don't skeletons fight each other? They don't have the guts." })
        expect(model_completion.completion_tokens).to eq(23)
        expect(model_completion.prompt_tokens).to eq(90)
        expect(model_completion.total_tokens).to eq(113)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([
          { "role" => "user", "content" => [{ "text" => "Hello", "type" => "input_text" }] },
          { "role" => "assistant", "content" => [{ "text" => "Hello! How can I assist you today?", "type" => "output_text" }] },
          { "role" => "user", "content" => [{ "text" => "Can you you tell me a joke? Respond in json.", "type" => "input_text" }] }
        ])
        expect(model_completion.system_prompt).to eq(system_prompt)
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(nil)
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("open_ai_responses_gpt_4o")
        expect(model_completion.model_api_name).to eq("gpt-4o")
        expect(model_completion.response_format_parameter).to eq("json_object")
        expect(model_completion.response_id).to eq("resp_abc123")
        expect(model_completion.response_array).to eq([{
          "id" => "msg_abc123",
          "type" => "message",
          "status" => "completed",
          "content" => [{
            "type" => "output_text",
            "annotations" => [],
            "logprobs" => [],
            "text" => "{\n    \"joke\": \"Why don't skeletons fight each other? They don't have the guts.\"\n}"
          }],
          "role" => "assistant"
        }])
      end
    end

    context "when using developer-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "open_ai_responses/developer_managed_fetch_url" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        )

        expect(model_completion.raw_response).to eq(nil)
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_array).to eq([{
          "id" => "fc_abc123",
          "type" => "function_call",
          "status" => "completed",
          "arguments" => "{\"url\":\"https://www.wsj.com\"}",
          "call_id" => "call_abc123",
          "name" => "fetch_url"
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "call_abc123",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])
      end
    end

    context "when using provider-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "open_ai_responses/provider_managed_web_search" } do
        # Recorded at 0.7. A fresh recording cites four-part Rails version numbers, which
        # spec/vcr_cassettes_spec.rb reads as public IP addresses.
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What are the latest developments in Ruby on Rails?" }],
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch],
          temperature: 0.7
        )

        expect(model_completion.raw_response).to eq("As of June 2025, Ruby on Rails (Rails) has introduced several significant updates and features aimed at enhancing developer productivity, application performance, and deployment flexibility.\n\n**Rails 8.0 Release**\n\nReleased on November 7, 2024, Rails 8.0 marks a pivotal shift in the framework's evolution. This version emphasizes empowering individual developers to manage application deployment and maintenance independently, reducing reliance on Platform-as-a-Service (PaaS) providers. Key enhancements include:\n\n- **Integrated Deployment Tools**: Rails 8.0 introduces built-in deployment solutions that seamlessly integrate with popular cloud providers. This allows developers to deploy applications with minimal configuration, streamlining the transition from development to production environments. ([zircon.tech](https://zircon.tech/blog/ruby-on-rails-8-0-a-new-era-of-independent-development/?utm_source=openai))\n\n- **Reduced External Dependencies**: By minimizing reliance on third-party libraries, Rails 8.0 offers faster, more stable applications with fewer security vulnerabilities. Essential features are now integrated directly into the framework, enhancing performance and simplifying maintenance. ([21twelveinteractive.com](https://www.21twelveinteractive.com/latest-features-and-updates-with-rails-8-0/?utm_source=openai))\n\n- **Enhanced Background Processing and Caching**: The new background worker system is optimized for concurrency, enabling applications to handle multiple tasks simultaneously. Additionally, the improved caching system reduces database query frequency, leading to better load times and user experiences. ([21twelveinteractive.com](https://www.21twelveinteractive.com/latest-features-and-updates-with-rails-8-0/?utm_source=openai))\n\n- **Push Notifications Framework**: Rails 8.0 introduces a built-in push notifications framework, simplifying the process of sending real-time updates to users without the need for third-party services. ([21twelveinteractive.com](https://www.21twelveinteractive.com/latest-features-and-updates-with-rails-8-0/?utm_source=openai))\n\n**Rails 7.x Enhancements**\n\nPrior to the 8.0 release, Rails 7.x versions brought notable improvements:\n\n- **Hotwire Integration**: Rails 7 introduced Hotwire, comprising Turbo and Stimulus, to facilitate building reactive and real-time features with minimal JavaScript. Turbo Streams and Turbo Frames allow for dynamic content updates without full page reloads. ([hyscaler.com](https://hyscaler.com/insights/updates-in-ruby-on-rails-7/?utm_source=openai))\n\n- **JavaScript Modernization**: The framework moved away from Webpacker, adopting lightweight options like Importmaps, esbuild, and rollup for managing JavaScript assets, thereby simplifying frontend development. ([hyscaler.com](https://hyscaler.com/insights/updates-in-ruby-on-rails-7/?utm_source=openai))\n\n- **Asynchronous Query Loading**: Active Record now supports asynchronous querying, allowing multiple database queries to run in parallel, which is beneficial for data-intensive applications. ([hyscaler.com](https://hyscaler.com/insights/updates-in-ruby-on-rails-7/?utm_source=openai))\n\n- **Encrypted Attributes**: Rails 7 introduced built-in support for encrypted attributes, enabling developers to store sensitive data securely and comply with data protection regulations. ([hyscaler.com](https://hyscaler.com/insights/updates-in-ruby-on-rails-7/?utm_source=openai))\n\n**Community and Ecosystem Developments**\n\nThe Rails community continues to thrive, with ongoing contributions and events:\n\n- **Rails World 2025**: The Call for Papers for Rails World 2025 is open, inviting talks that highlight the framework's power and competitive advantage. ([rubyonrails.org](https://rubyonrails.org/blog/?utm_source=openai))\n\n- **Continuous Integration Enhancements**: Recent updates include the introduction of `bin/ci` to standardize continuous integration workflows, improving testing and deployment processes. ([rubyonrails.org](https://rubyonrails.org/blog/?utm_source=openai))\n\nThese developments reflect Rails' commitment to evolving with modern web development needs, focusing on developer empowerment, performance optimization, and streamlined deployment processes.") # rubocop:disable Layout/LineLength
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::ProviderManaged::WebSearch"])
        expect(model_completion.response_array.map{|v| v["type"] }).to eq(["web_search_call", "message"])

        # Test that citations are extracted from web search results
        expect(model_completion.citations).to eq([
          {
            "url" => "https://zircon.tech/blog/ruby-on-rails-8-0-a-new-era-of-independent-development/",
            "title" => "Ruby on Rails 8.0: A New Era of Independent Development"
          },
          {
            "url" => "https://www.21twelveinteractive.com/latest-features-and-updates-with-rails-8-0/",
            "title" => "Exploring Rails 8.0: Latest Features and Updates"
          },
          {
            "url" => "https://hyscaler.com/insights/updates-in-ruby-on-rails-7/",
            "title" => "Exciting Updates in Ruby on Rails 7"
          },
          {
            "url" => "https://rubyonrails.org/blog/",
            "title" => "Ruby on Rails — News"
          }
        ])
      end

      it "returns the uncited pages a web search retrieved", vcr: { cassette_name: "open_ai_responses/provider_managed_web_search_sources" } do
        # Recorded at 0.7. A fresh recording cites four-part Rails version numbers, which
        # spec/vcr_cassettes_spec.rb reads as public IP addresses.
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What changed in the latest Ruby on Rails release? Answer in two sentences." }],
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch],
          temperature: 0.7
        )

        cited_urls = model_completion.citations.map { |citation| citation["url"] }
        expect(model_completion.web_search_source_urls).to include(*cited_urls)
        expect(model_completion.web_search_source_urls - cited_urls).not_to be_empty
      end
    end

    context "streaming" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(10)
      end

      it "streams a text response correctly", vcr: { cassette_name: "open_ai_responses/streaming_text" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Hello" }]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("Hi there! How can I assist you today?")
        expect(model_completion.completion_tokens).to eq(11)
        expect(model_completion.prompt_tokens).to eq(8)
        expect(model_completion.total_tokens).to eq(19)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{
            "text" => "Hello",
            "type" => "input_text"
          }],
          "role" => "user"
        }])

        expect(deltas).to eq(["Hi there! How", " can I assist", " you today", "?"])
      end

      it "streams a json response correctly", vcr: { cassette_name: "open_ai_responses/streaming_json" } do
        system_prompt = "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength

        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Can you you tell me a joke? Respond in json." }],
          system_prompt: system_prompt,
          response_format: :json
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("{\n    \"joke\": \"Why don't scientists trust atoms? Because they make up everything!\"\n}")
        expect(model_completion.parsed_response).to eq({ "joke" => "Why don't scientists trust atoms? Because they make up everything!" })
        expect(model_completion.completion_tokens).to eq(21)
        expect(model_completion.prompt_tokens).to eq(72)
        expect(model_completion.total_tokens).to eq(93)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{ "text" => "Can you you tell me a joke? Respond in json.", "type" => "input_text" }],
          "role" => "user"
        }])

        expect(deltas).to eq(["{\n \"joke\":", " \"Why don't", " scientists", " trust atoms", "? Because they", " make up everything", "!\"\n}"])
      end

      it "streams a response with tool calls correctly", vcr: { cassette_name: "open_ai_responses/streaming_tool_calls" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        # we're not accumulating deltas for tool calls since it seems like a bad idea to execute the tool call before arguments are complete
        expect(deltas).to eq([])

        expect(model_completion.raw_response).to eq(nil)
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_array).to eq([{
          "id" => "fc_abc123",
          "type" => "function_call",
          "status" => "completed",
          "arguments" => "{\"url\":\"https://www.wsj.com\"}",
          "call_id" => "call_abc123",
          "name" => "fetch_url"
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "call_abc123",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])

        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{ "text" => "What's on the homepage of https://www.wsj.com today?", "type" => "input_text" }],
          "role" => "user"
        }])
      end

      it "handles streaming errors", vcr: { cassette_name: "open_ai_responses/streaming_error" } do
        expect do
          llm.chat(
            messages: [{ role: "user", content: "Hello" }]
          ) do |_model_completion, delta, _sse_event|
            # empty block to trigger streaming
          end
        end.to raise_error(Raif::Errors::StreamingError) do |error|
          expect(error.message).to start_with("[error] Something went wrong (code=ERR_SOMETHING, event=")
          expect(error.type).to eq("error")
          expect(error.code).to eq("ERR_SOMETHING")
          expect(error.event).to eq({
            "type" => "error",
            "code" => "ERR_SOMETHING",
            "message" => "Something went wrong",
            "sequence_number" => 1,
            "param" => nil
          })
        end
      end
    end

    context "error handling" do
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
        allow(llm).to receive(:connection).and_return(test_connection)
      end

      context "when the API returns a 400-level error" do
        let(:error_response_body) do
          <<~JSON
            {
              "error": {
                "message": "API rate limit exceeded",
                "type": "rate_limit_error",
                "param": null,
                "code": null
              }
            }
          JSON
        end

        before do
          stubs.post("responses") do |_env|
            raise Faraday::ClientError.new(
              "Rate limited",
              { status: 429, body: error_response_body }
            )
          end

          allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
        end

        it "raises a Faraday::ClientError with the error message" do
          expect do
            llm.chat(messages: [{ role: "user", content: "Hello" }])
          end.to raise_error(Faraday::ClientError)
        end
      end

      context "when the API returns a 500-level error" do
        let(:error_response_body) do
          <<~JSON
            {
              "error": {
                "message": "Internal server error",
                "type": "server_error",
                "param": null,
                "code": null
              }
            }
          JSON
        end

        before do
          stubs.post("responses") do |_env|
            raise Faraday::ServerError.new(
              "Internal server error",
              { status: 500, body: error_response_body }
            )
          end

          allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
        end

        it "raises a Faraday::ServerError with the error message" do
          expect do
            llm.chat(messages: [{ role: "user", content: "Hello" }])
          end.to raise_error(Faraday::ServerError, "Internal server error")
        end
      end
    end
  end

  describe "reasoning effort" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        response_format: "text"
      )
    end

    it "is supported by the Responses adapter" do
      expect(described_class.supports_reasoning_effort?).to be(true)
    end

    it "sends reasoning.effort" do
      model_completion.reasoning_effort = "low"

      expect(llm.send(:build_request_parameters, model_completion)[:reasoning]).to eq({ effort: "low" })
    end

    it "sends it on a streaming request" do
      model_completion.stream_response = true
      model_completion.reasoning_effort = "high"
      parameters = llm.send(:build_request_parameters, model_completion)

      expect(parameters[:stream]).to be(true)
      expect(parameters[:reasoning]).to eq({ effort: "high" })
    end

    it "omits reasoning when no level is set" do
      expect(llm.send(:build_request_parameters, model_completion)).not_to have_key(:reasoning)
    end
  end

  describe "#build_request_parameters" do
    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    describe "the store parameter" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          response_format: "text"
        )
      end

      it "sends store: false, so OpenAI does not retain the prompt" do
        expect(parameters[:store]).to be(false)
      end

      it "sends the configured value when the host app opts in" do
        allow(Raif.config).to receive(:open_ai_store_responses).and_return(true)

        expect(parameters[:store]).to be(true)
      end

      it "prefers a request-scoped override over the config value" do
        allow(Raif.config).to receive(:open_ai_store_responses).and_return(false)
        model_completion.open_ai_store_responses = true

        expect(parameters[:store]).to be(true)
      end

      it "treats an override of false as an override rather than as unset" do
        allow(Raif.config).to receive(:open_ai_store_responses).and_return(true)
        model_completion.open_ai_store_responses = false

        expect(parameters[:store]).to be(false)
      end
    end

    context "for text response format" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.8,
          response_format: "text",
          system_prompt: system_prompt
        )
      end

      context "with system prompt" do
        let(:system_prompt) { "You are a helpful assistant" }

        it "includes instructions (system prompt) in the parameters" do
          expect(parameters[:model]).to eq("gpt-4o")
          expect(parameters[:temperature]).to eq(0.8)
          expect(parameters[:input]).to eq([{ "role" => "user", "content" => "Hello" }])
          expect(parameters[:instructions]).to eq("You are a helpful assistant")
          expect(parameters[:response_format]).to be_nil
        end
      end

      context "without system prompt" do
        let(:system_prompt) { nil }

        it "builds parameters without instructions" do
          expect(parameters[:model]).to eq("gpt-4o")
          expect(parameters[:temperature]).to eq(0.8)
          expect(parameters[:input]).to eq([{ "role" => "user", "content" => "Hello" }])
          expect(parameters[:instructions]).to be_nil
        end
      end
    end

    context "for JSON response format" do
      let(:system_prompt) { "You are a helpful assistant" }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          system_prompt: system_prompt,
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.5,
          response_format: "json"
        )
      end

      context "with existing system prompt" do
        it "appends 'Return your response as json.' to the system prompt" do
          expect(parameters[:instructions]).to eq("You are a helpful assistant. Return your response as JSON.")
        end
      end

      context "with no existing system prompt" do
        let(:system_prompt) { nil }

        it "Sets the instructions to 'Return your response as JSON.'" do
          expect(parameters[:instructions]).to eq("Return your response as JSON.")
        end
      end

      context "when the model completion has a json_response_schema" do
        before do
          model_completion.source = Raif::TestJsonTask.new
        end

        it "sets the response_format to json_schema" do
          expect(parameters[:text]).to eq({
            format: {
              type: "json_schema",
              name: "json_response_schema",
              strict: true,
              schema: {
                type: "object",
                additionalProperties: false,
                required: ["joke", "answer"],
                properties: {
                  joke: { type: "string" },
                  answer: { type: "string" }
                }
              }
            }
          })
        end
      end

      context "when the model completion does not have a json_response_schema" do
        it "sets the response_format to json_object" do
          expect(model_completion.json_response_schema).to be_nil
          expect(parameters[:text]).to eq({ format: { type: "json_object" } })
        end
      end
    end

    context "with max_completion_tokens" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.8,
          response_format: "text",
          max_completion_tokens: 1000
        )
      end

      it "includes max_output_tokens in the parameters" do
        expect(parameters[:max_output_tokens]).to eq(1000)
      end
    end

    context "with tools" do
      let(:model_completion) do
        mc = Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.8,
          response_format: "text"
        )
        allow(mc).to receive(:available_model_tools).and_return(["Raif::TestModelTool"])
        mc
      end

      before do
        allow(llm).to receive(:supports_native_tool_use?).and_return(true)
      end

      it "includes tools in the parameters" do
        expect(parameters[:tools]).to include({
          type: "function",
          name: "test_model_tool",
          description: "Mock Tool Description",
          parameters: {
            type: "object",
            additionalProperties: false,
            required: ["items"],
            properties: {
              items: {
                type: "array",
                items: {
                  type: "object",
                  additionalProperties: false,
                  required: ["title", "description"],
                  properties: {
                    title: {
                      type: "string",
                      description: "The title of the item"
                    },
                    description: {
                      type: "string"
                    }
                  }
                }
              }
            }
          }
        })
      end
    end

    context "with the WebSearch tool" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          response_format: "text",
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
        )
      end

      it "asks for the pages each search returned" do
        expect(parameters[:include]).to eq(["web_search_call.action.sources"])
      end
    end

    context "without the WebSearch tool" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o",
          response_format: "text",
          available_model_tools: [Raif::ModelTools::ProviderManaged::CodeExecution]
        )
      end

      it "does not ask for search sources" do
        expect(parameters).not_to have_key(:include)
      end
    end

    describe "encrypted reasoning" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: llm.key.to_s,
          model_api_name: llm.api_name,
          response_format: "text",
          available_model_tools: tools,
          source: source
        )
      end
      let(:tools) { [Raif::TestModelTool] }
      let(:source) { Raif::Agents::NativeToolCallingAgent.new }

      context "with a reasoning model and tools" do
        let(:llm) { Raif.llm(:open_ai_responses_gpt_6_luna) }

        it "asks for the encrypted reasoning" do
          expect(parameters[:include]).to eq(["reasoning.encrypted_content"])
        end
      end

      context "with a reasoning model and the WebSearch tool" do
        let(:llm) { Raif.llm(:open_ai_responses_gpt_6_luna) }
        let(:tools) { [Raif::ModelTools::ProviderManaged::WebSearch, Raif::TestModelTool] }

        it "asks for the search sources and the encrypted reasoning" do
          expect(parameters[:include]).to eq(["web_search_call.action.sources", "reasoning.encrypted_content"])
        end
      end

      context "with a reasoning model and a source that does not replay the reasoning" do
        let(:llm) { Raif.llm(:open_ai_responses_gpt_6_luna) }
        let(:source) { Raif::Conversation.new }

        it "does not ask for the encrypted reasoning" do
          expect(parameters).not_to have_key(:include)
        end
      end

      context "with a reasoning model and no tools" do
        let(:llm) { Raif.llm(:open_ai_responses_gpt_6_luna) }
        let(:tools) { [] }

        it "does not ask for the encrypted reasoning" do
          expect(parameters).not_to have_key(:include)
        end
      end

      context "with a model that does not reason" do
        it "does not ask for the encrypted reasoning" do
          expect(parameters).not_to have_key(:include)
        end
      end
    end
  end

  describe "#build_tools_parameter" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        available_model_tools: available_model_tools
      )
    end

    context "with no tools" do
      let(:available_model_tools) { [] }

      it "returns an empty array" do
        result = llm.send(:build_tools_parameter, model_completion)
        expect(result).to eq([])
      end
    end

    context "with developer-managed tools" do
      let(:available_model_tools) { [Raif::TestModelTool] }

      it "formats developer-managed tools correctly" do
        result = llm.send(:build_tools_parameter, model_completion)

        expect(result).to eq([{
          type: "function",
          name: "test_model_tool",
          description: "Mock Tool Description",
          parameters: {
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
            type: "web_search_preview"
          }])
        end
      end

      context "with CodeExecution tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::CodeExecution] }

        it "formats CodeExecution tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{
            type: "code_interpreter",
            container: { "type": "auto" }
          }])
        end
      end

      context "with ImageGeneration tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::ImageGeneration] }

        it "formats ImageGeneration tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{
            type: "image_generation"
          }])
        end
      end
    end
  end

  describe "#determine_response_format" do
    context "with text response format" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          response_format: "text",
          llm_model_key: "open_ai_responses_gpt_4o"
        )
      end

      it "returns nil" do
        expect(llm.send(:determine_response_format, model_completion)).to be_nil
      end
    end

    context "with json response format but no json_response_schema" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          response_format: "json",
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o"
        )
      end

      it "returns the default json_object format" do
        expect(model_completion.json_response_schema).to eq(nil)
        expect(llm.send(:determine_response_format, model_completion)).to eq({ type: "json_object" })
      end
    end

    context "with json response format and a model that doesn't support structured outputs" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          response_format: "json",
          llm_model_key: "open_ai_responses_gpt_5_4_pro",
          model_api_name: "gpt-5.4-pro",
          source: Raif::TestJsonTask.new
        )
      end

      it "returns json_object type when structured outputs are not supported" do
        llm = Raif.llm(:open_ai_responses_gpt_5_4_pro)
        expect(llm.supports_structured_outputs?).to eq(false)
        expect(model_completion.json_response_schema).to be_present
        result = llm.send(:determine_response_format, model_completion)
        expect(result).to eq({ type: "json_object" })
      end
    end

    context "with json format and source with json_response_schema" do
      let(:schema) do
        {
          type: "object",
          additionalProperties: false,
          required: ["result"],
          properties: {
            result: { type: "string" }
          }
        }
      end

      let(:source) do
        double("Source").tap do |s|
          allow(s).to receive(:respond_to?).with(:json_response_schema).and_return(true)
          allow(s).to receive(:json_response_schema).and_return(schema)
        end
      end

      let(:model_completion) do
        mc = Raif::ModelCompletion.new(
          response_format: "json",
          llm_model_key: "open_ai_responses_gpt_4o",
          model_api_name: "gpt-4o"
        )
        allow(mc).to receive(:source).and_return(source)
        mc
      end

      it "returns json_schema format with schema" do
        result = llm.send(:determine_response_format, model_completion)
        expect(result).to eq({
          type: "json_schema",
          name: "json_response_schema",
          strict: true,
          schema: schema
        })
      end
    end
  end

  describe "#extract_response_tool_calls" do
    context "when response has no output" do
      let(:response) { { "output" => nil } }

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end

    context "when response has empty output" do
      let(:response) { { "output" => [] } }

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end

    context "when response has only message outputs" do
      let(:response) do
        {
          "output" => [
            {
              "type" => "message",
              "content" => [{ "type" => "output_text", "text" => "Hello" }]
            }
          ]
        }
      end

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end
  end

  describe "reasoning replay" do
    let(:reasoning_one) { { "type" => "reasoning", "id" => "rs_1", "summary" => [], "encrypted_content" => "enc-1" } }
    let(:reasoning_two) { { "type" => "reasoning", "id" => "rs_2", "summary" => [], "encrypted_content" => "enc-2" } }
    let(:search_call) do
      {
        "type" => "function_call",
        "id" => "fc_1",
        "status" => "completed",
        "call_id" => "call_1",
        "name" => "search",
        "arguments" => "{\"q\":\"a\"}"
      }
    end
    let(:read_call) { { "type" => "function_call", "call_id" => "call_2", "name" => "read", "arguments" => "{\"id\":1}" } }

    it "attaches the reasoning that directly precedes a function call to that call only" do
      tool_calls = llm.send(:extract_response_tool_calls, { "output" => [reasoning_one, search_call, read_call] })

      expect(tool_calls).to eq([
        {
          "provider_tool_call_id" => "call_1",
          "name" => "search",
          "arguments" => { "q" => "a" },
          "provider_metadata" => { "reasoning_items" => [reasoning_one], "item_id" => "fc_1", "item_status" => "completed" }
        },
        { "provider_tool_call_id" => "call_2", "name" => "read", "arguments" => { "id" => 1 } }
      ])
    end

    it "drops reasoning that led to an item Raif does not replay, and reasoning with no encrypted content" do
      web_search = { "type" => "web_search_call", "id" => "ws_1", "status" => "completed" }
      unencrypted = { "type" => "reasoning", "id" => "rs_3", "summary" => [] }

      tool_calls = llm.send(:extract_response_tool_calls, { "output" => [reasoning_one, web_search, unencrypted, reasoning_two, search_call] })

      expect(tool_calls.first["provider_metadata"]["reasoning_items"]).to eq([reasoning_two])
    end

    it "replays the reasoning items in front of their function call, with the call's original id and status" do
      messages = [
        { "role" => "user", "content" => "Hello" },
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "call_1",
          "name" => "search",
          "arguments" => { "q" => "a" },
          "provider_metadata" => { "reasoning_items" => [reasoning_one, reasoning_two], "item_id" => "fc_1", "item_status" => "completed" }
        },
        { "type" => "tool_call_result", "provider_tool_call_id" => "call_1", "name" => "search", "result" => "found" }
      ]

      expect(llm.format_messages(messages)).to eq([
        { "role" => "user", "content" => [{ "type" => "input_text", "text" => "Hello" }] },
        reasoning_one,
        reasoning_two,
        {
          "type" => "function_call",
          "call_id" => "call_1",
          "name" => "search",
          "arguments" => "{\"q\":\"a\"}",
          "id" => "fc_1",
          "status" => "completed"
        },
        { "type" => "function_call_output", "call_id" => "call_1", "output" => "found" }
      ])
    end
  end

  describe "#extract_raw_response" do
    context "when response has no output" do
      let(:response) { { "output" => nil } }

      it "returns nil" do
        expect(llm.send(:extract_raw_response, response)).to be_nil
      end
    end

    context "when response has empty output" do
      let(:response) { { "output" => [] } }

      it "returns nil" do
        expect(llm.send(:extract_raw_response, response)).to be_nil
      end
    end

    context "when response has only function calls" do
      let(:response) do
        {
          "output" => [
            {
              "type" => "function_call",
              "name" => "get_weather",
              "arguments" => { "location" => "San Francisco" }
            }
          ]
        }
      end

      it "returns nil" do
        expect(llm.send(:extract_raw_response, response)).to be_nil
      end
    end

    context "when response has message outputs" do
      let(:response) do
        {
          "output" => [
            {
              "type" => "message",
              "content" => [
                { "type" => "output_text", "text" => "Hello" },
                { "type" => "output_text", "text" => "World" }
              ]
            }
          ]
        }
      end

      it "extracts and joins text content" do
        result = llm.send(:extract_raw_response, response)
        expect(result).to eq("Hello\nWorld")
      end
    end

    context "when response has multiple message outputs" do
      let(:response) do
        {
          "output" => [
            {
              "type" => "message",
              "content" => [
                { "type" => "output_text", "text" => "First message" }
              ]
            },
            {
              "type" => "message",
              "content" => [
                { "type" => "output_text", "text" => "Second message" }
              ]
            }
          ]
        }
      end

      it "extracts and joins text from all messages" do
        result = llm.send(:extract_raw_response, response)
        expect(result).to eq("First message\nSecond message")
      end
    end

    context "when response has mixed content types" do
      let(:response) do
        {
          "output" => [
            {
              "type" => "message",
              "content" => [
                { "type" => "output_text", "text" => "Text content" },
                { "type" => "image", "url" => "http://example.com/image.jpg" }
              ]
            }
          ]
        }
      end

      it "only extracts text content" do
        result = llm.send(:extract_raw_response, response)
        expect(result).to eq("Text content")
      end
    end
  end

  describe "#extract_citations" do
    context "with citations in response" do
      it "extracts citations from message output annotations" do
        response_json = {
          "output" => [
            {
              "type" => "message",
              "content" => [
                {
                  "type" => "output_text",
                  "text" => "Based on recent news, here are the latest AI developments.",
                  "annotations" => [
                    {
                      "type" => "url_citation",
                      "url" => "https://example.com/ai-news",
                      "title" => "Latest AI Developments"
                    },
                    {
                      "type" => "url_citation",
                      "url" => "https://example.com/tech-news",
                      "title" => "Tech Industry News"
                    }
                  ]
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
          "output" => [
            {
              "type" => "message",
              "content" => [
                {
                  "type" => "output_text",
                  "text" => "First mention.",
                  "annotations" => [
                    {
                      "type" => "url_citation",
                      "url" => "https://example.com/same-url",
                      "title" => "First Title"
                    }
                  ]
                }
              ]
            },
            {
              "type" => "message",
              "content" => [
                {
                  "type" => "output_text",
                  "text" => "Second mention.",
                  "annotations" => [
                    {
                      "type" => "url_citation",
                      "url" => "https://example.com/same-url",
                      "title" => "Second Title"
                    }
                  ]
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
      it "returns empty array when no output" do
        response_json = { "output" => nil }
        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "returns empty array when no annotations in messages" do
        response_json = {
          "output" => [
            {
              "type" => "message",
              "content" => [
                {
                  "type" => "output_text",
                  "text" => "Some response without citations"
                }
              ]
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "ignores non-url_citation annotation types" do
        response_json = {
          "output" => [
            {
              "type" => "message",
              "content" => [
                {
                  "type" => "output_text",
                  "text" => "Response with other annotation types",
                  "annotations" => [
                    {
                      "type" => "other_annotation_type",
                      "url" => "https://example.com/ignored",
                      "title" => "Should be ignored"
                    }
                  ]
                }
              ]
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "ignores non-message output types" do
        response_json = {
          "output" => [
            {
              "type" => "function_call",
              "name" => "some_function",
              "arguments" => "{}"
            }
          ]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end
    end
  end

  describe "#build_forced_tool_choice" do
    it "returns the correct format for forcing a specific tool" do
      result = llm.build_forced_tool_choice("agent_final_answer")
      expect(result).to eq({ "type" => "function", "name" => "agent_final_answer" })
    end
  end

  describe "#build_required_tool_choice" do
    it "returns 'required'" do
      expect(llm.build_required_tool_choice).to eq("required")
    end
  end

  describe "#build_request_parameters with required tool_choice" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        temperature: 0.8,
        response_format: "text",
        system_prompt: "You are a helpful assistant",
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::AgentFinalAnswer],
        tool_choice: "required"
      )
    end

    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    it "sets tool_choice to 'required' without constantizing" do
      expect(parameters[:tool_choice]).to eq("required")
    end

    it "disables parallel tool calls" do
      expect(parameters[:parallel_tool_calls]).to eq(false)
    end

    it "enables parallel tool calls when the completion allows them" do
      model_completion.allow_parallel_tool_calls = true
      expect(parameters[:parallel_tool_calls]).to eq(true)
    end
  end

  describe "#build_request_parameters with tools and no tool_choice" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        temperature: 0.8,
        response_format: "text",
        system_prompt: "You are a helpful assistant",
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::AgentFinalAnswer]
      )
    end

    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    it "omits parallel_tool_calls so the request inherits the provider default" do
      expect(parameters).not_to have_key(:parallel_tool_calls)
    end

    it "still omits parallel_tool_calls even when the completion allows them" do
      model_completion.allow_parallel_tool_calls = true
      expect(parameters).not_to have_key(:parallel_tool_calls)
    end
  end

  describe "#ensure_model_completion_present!" do
    let(:image_only_response) do
      {
        "id" => "resp_123",
        "status" => "completed",
        "output" => [
          {
            "id" => "ig_123",
            "type" => "image_generation_call",
            "status" => "completed",
            "result" => "iVBORw0KGgo="
          }
        ],
        "usage" => { "input_tokens" => 10, "output_tokens" => 5, "total_tokens" => 15 }
      }
    end

    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "open_ai_responses_gpt_4o",
        model_api_name: "gpt-4o",
        available_model_tools: [Raif::ModelTools::ProviderManaged::ImageGeneration]
      )
    end

    it "accepts a response whose only output is a provider-managed image generation call" do
      llm.send(:update_model_completion, model_completion, image_only_response)

      expect(model_completion.raw_response).to be_blank
      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.not_to raise_error
    end

    it "accepts provider-managed output on a retry after a blank first attempt" do
      llm.send(:update_model_completion, model_completion, image_only_response.merge("output" => []))
      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.to raise_error(Raif::Errors::BlankResponseError)

      llm.send(:update_model_completion, model_completion, image_only_response)
      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.not_to raise_error
    end

    it "still raises for a response with no text, tool calls, or provider-managed output" do
      llm.send(:update_model_completion, model_completion, image_only_response.merge("output" => []))

      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.to raise_error(Raif::Errors::BlankResponseError)
    end

    it "still raises for an image generation call with no result" do
      output = [{ "id" => "ig_123", "type" => "image_generation_call", "status" => "in_progress" }]
      llm.send(:update_model_completion, model_completion, image_only_response.merge("output" => output))

      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.to raise_error(Raif::Errors::BlankResponseError)
    end

    it "still raises for a response whose only output is a web search or code interpreter call" do
      model_completion.available_model_tools = [
        Raif::ModelTools::ProviderManaged::WebSearch,
        Raif::ModelTools::ProviderManaged::CodeExecution
      ]
      output = [
        { "id" => "ws_123", "type" => "web_search_call", "status" => "completed", "action" => { "query" => "raif" } },
        { "id" => "ci_123", "type" => "code_interpreter_call", "status" => "completed", "code" => "print(1)" }
      ]
      llm.send(:update_model_completion, model_completion, image_only_response.merge("output" => output))

      expect(model_completion.provider_managed_tool_calls.map { |call| call["tool_name"] }).to eq(["web_search", "code_execution"])
      expect do
        llm.send(:ensure_model_completion_present!, model_completion)
      end.to raise_error(Raif::Errors::BlankResponseError)
    end
  end
end
