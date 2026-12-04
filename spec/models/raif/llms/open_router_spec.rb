# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::OpenRouter, type: :model do
  it_behaves_like "an LLM that uses OpenAI's Completions API message formatting"
  it_behaves_like "an LLM that uses OpenAI's Completions API tool formatting"

  let(:llm){ Raif.llm(:open_router_llama_3_1_8b_instruct) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
  end

  describe "#update_model_completion" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "open_router_llama_3_1_8b_instruct",
        model_api_name: "meta-llama/llama-3.1-8b-instruct"
      )
    end

    def response_json_with_finish_reason(finish_reason)
      {
        "id" => "gen-123",
        "choices" => [
          {
            "index" => 0,
            "message" => { "role" => "assistant", "content" => "Hello" },
            "finish_reason" => finish_reason
          }
        ],
        "usage" => { "prompt_tokens" => 10, "completion_tokens" => 5, "total_tokens" => 15 }
      }
    end

    it "stores the finish reason and flags a length-limited response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_finish_reason("length"))

      expect(model_completion.response_finish_reason).to eq("length")
      expect(model_completion).to be_truncated
    end

    it "does not flag a normally completed response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_finish_reason("stop"))

      expect(model_completion.response_finish_reason).to eq("stop")
      expect(model_completion).not_to be_truncated
    end
  end

  describe "#chat" do
    context "when the response format is text" do
      it "makes a request to the OpenRouter API and processes the text response", vcr: { cassette_name: "open_router/text_response" } do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant.")

        expect(model_completion.raw_response).to eq("Hello. Is there something I can help you with, or would you like to chat?")
        expect(model_completion.completion_tokens).to eq(19)
        expect(model_completion.prompt_tokens).to eq(42)
        expect(model_completion.total_tokens).to eq(61)
        expect(model_completion.llm_model_key).to eq("open_router_llama_3_1_8b_instruct")
        expect(model_completion.model_api_name).to eq("meta-llama/llama-3.1-8b-instruct")
        expect(model_completion.response_format).to eq("text")
        expect(model_completion.temperature).to be_nil
        expect(model_completion.system_prompt).to eq("You are a helpful assistant.")
        expect(model_completion.response_array).to eq([{
          "finish_reason" => "stop",
          "index" => 0,
          "logprobs" => nil,
          "message" => {
            "content" => "Hello. Is there something I can help you with, or would you like to chat?",
            "reasoning" => nil,
            "refusal" => nil,
            "role" => "assistant"
          },
          "native_finish_reason" => "stop"
        }])
      end
    end

    context "when the response format is json without a schema" do
      it "makes a request to the OpenRouter API and processes the json response", vcr: { cassette_name: "open_router/json_response" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Can you you tell me a joke? Respond in JSON format. Include nothing outside of the JSON." }],
          response_format: :json
        )

        expect(model_completion.raw_response).to eq("{\"joke\": \"A man walked into a library and asked the librarian, 'Do you have any books on Pavlov's dogs and Schrödinger's cat?' The librarian replied, 'It rings a bell, but I'm not sure if it's here or not.'\"}") # rubocop:disable Layout/LineLength
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.parsed_response).to eq({ "joke" => "A man walked into a library and asked the librarian, 'Do you have any books on Pavlov's dogs and Schrödinger's cat?' The librarian replied, 'It rings a bell, but I'm not sure if it's here or not.'" }) # rubocop:disable Layout/LineLength
        expect(model_completion.completion_tokens).to eq(60)
        expect(model_completion.prompt_tokens).to eq(55)
        expect(model_completion.response_array).to eq([{
          "logprobs" => nil,
          "finish_reason" => "stop",
          "native_finish_reason" => "stop",
          "index" => 0,
          "message" =>
         {
           "role" => "assistant",
           "content" => "{\"joke\": \"A man walked into a library and asked the librarian, 'Do you have any books on Pavlov's dogs and Schrödinger's cat?' The librarian replied, 'It rings a bell, but I'm not sure if it's here or not.'\"}", # rubocop:disable Layout/LineLength
           "refusal" => nil,
           "reasoning" => nil
         }
        }])
      end
    end

    context "when the response format is JSON and a json_response_schema is present" do
      # Under the documented `response_format: json_schema` mechanism (provider
      # enforces the schema), OpenRouter returns the JSON in `message.content`;
      # these specs cover that path without a live API.
      let(:llm){ Raif.llm(:open_router_llama_3_1_8b_instruct) }
      let(:json_payload){ '{"joke":"Why don\'t scientists trust atoms?","answer":"Because they make up everything."}' }
      let(:response_json) do
        {
          "id" => "gen-test-123",
          "choices" => [
            {
              "logprobs" => nil,
              "finish_reason" => "stop",
              "native_finish_reason" => "stop",
              "index" => 0,
              "message" => {
                "role" => "assistant",
                "content" => json_payload,
                "refusal" => nil,
                "reasoning" => nil,
              },
            },
          ],
          "usage" => { "completion_tokens" => 27, "prompt_tokens" => 55, "total_tokens" => 82 },
        }
      end

      it "extracts the JSON payload from message.content" do
        result = llm.send(:extract_json_response, response_json)
        expect(result).to eq(json_payload)
      end

      it "populates raw_response, parsed_response, response_array, and usage on the model_completion" do
        model_completion = Raif::ModelCompletion.create!(
          messages: [{ "role" => "user", "content" => "Tell me a joke" }],
          llm_model_key: "open_router_llama_3_1_8b_instruct",
          model_api_name: "meta-llama/llama-3.1-8b-instruct",
          response_format: "json",
        )

        llm.send(:update_model_completion, model_completion, response_json)
        model_completion.reload

        expect(model_completion.raw_response).to eq(json_payload)
        expect(model_completion.parsed_response).to eq({
          "joke" => "Why don't scientists trust atoms?",
          "answer" => "Because they make up everything.",
        })
        expect(model_completion.response_tool_calls).to be_nil
        expect(model_completion.completion_tokens).to eq(27)
        expect(model_completion.prompt_tokens).to eq(55)
        expect(model_completion.total_tokens).to eq(82)
        expect(model_completion.response_id).to eq("gen-test-123")
        expect(model_completion.response_array).to eq(response_json["choices"])
      end
    end

    context "when using developer-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "open_router/developer_managed_fetch_url" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        )

        expect(model_completion.raw_response).to eq(nil)
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_array).to eq([{
          "logprobs" => nil,
          "finish_reason" => "tool_calls",
          "native_finish_reason" => "tool_calls",
          "index" => 0,
          "message" => {
            "role" => "assistant",
            "content" => nil,
            "refusal" => nil,
            "reasoning" => nil,
            "tool_calls" => [{
              "index" => 0,
              "id" => "rhss4vm4a",
              "function" => { "arguments" => "{\"url\":\"https://www.wsj.com\"}", "name" => "fetch_url" },
              "type" => "function"
            }]
          }
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "rhss4vm4a",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])
      end
    end

    context "when using provider-managed tools" do
      it "raises Raif::Errors::UnsupportedFeatureError" do
        expect do
          llm.chat(
            messages: [{ role: "user", content: "What are the latest developments in Ruby on Rails?" }],
            available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
          )
        end.to raise_error(Raif::Errors::UnsupportedFeatureError)
      end
    end

    context "streaming" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(10)
      end

      it "streams a text response correctly", vcr: { cassette_name: "open_router/streaming_text" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Hello" }]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("How can I assist you today?")
        expect(model_completion.completion_tokens).to eq(8)
        expect(model_completion.prompt_tokens).to eq(36)
        expect(model_completion.total_tokens).to eq(44)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{
            "text" => "Hello",
            "type" => "text"
          }],
          "role" => "user"
        }])
        expect(model_completion.llm_model_key).to eq("open_router_llama_3_1_8b_instruct")
        expect(model_completion.model_api_name).to eq("meta-llama/llama-3.1-8b-instruct")

        expect(deltas).to eq(["How can I assist", " you today", "?"])
      end

      it "streams a json response correctly", vcr: { cassette_name: "open_router/streaming_json" } do
        system_prompt = "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength

        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Can you you tell me a joke? Respond in json." }],
          system_prompt: system_prompt,
          response_format: :json
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("{\n  \"joke\": \"I told my wife she was drawing her eyebrows too high. She looked surprised.\"\n}") # rubocop:disable Layout/LineLength
        expect(model_completion.parsed_response).to eq({ "joke" => "I told my wife she was drawing her eyebrows too high. She looked surprised." })
        expect(model_completion.completion_tokens).to eq(24)
        expect(model_completion.prompt_tokens).to eq(106)
        expect(model_completion.total_tokens).to eq(130)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([
          {
            "role" => "system",
            "content" => "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength
          },
          {
            "role" => "user",
            "content" => [{ "type" => "text", "text" => "Can you you tell me a joke? Respond in json." }]
          }
        ])
        expect(model_completion.llm_model_key).to eq("open_router_llama_3_1_8b_instruct")
        expect(model_completion.model_api_name).to eq("meta-llama/llama-3.1-8b-instruct")

        expect(deltas).to eq(["{\n  \"joke\": \"I told my wife she was drawing her eyebrows too high. She looked surprised.\"\n}"])
      end

      it "streams a response with tool calls correctly", vcr: { cassette_name: "open_router/streaming_tool_calls" } do
        llm = Raif.llm(:open_router_llama_3_3_70b_instruct)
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
          "index" => 0,
          "message" => {
            "role" => "assistant",
            "content" => nil,
            "tool_calls" => [{
              "id" => "call-ae7dee0d-f5bd-45a2-bf41-93f60cc12b23",
              "type" => "function",
              "function" => { "name" => "fetch_url", "arguments" => "{\"url\": \"https://www.wsj.com\"}" }
            }],
          },
          "finish_reason" => "tool_calls"
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "call-ae7dee0d-f5bd-45a2-bf41-93f60cc12b23",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])

        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{ "text" => "What's on the homepage of https://www.wsj.com today?", "type" => "text" }],
          "role" => "user"
        }])
        expect(model_completion.llm_model_key).to eq("open_router_llama_3_3_70b_instruct")
        expect(model_completion.model_api_name).to eq("meta-llama/llama-3.3-70b-instruct")
      end
    end

    context "when the API returns a nil response body" do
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

        stubs.post("chat/completions") do |_env|
          [200, { "Content-Type" => "application/json" }, nil]
        end
      end

      it "raises BlankResponseError so the task is marked as failed" do
        expect do
          llm.chat(
            messages: [{ role: "user", content: "Hello" }],
            response_format: :json
          )
        end.to raise_error(Raif::Errors::BlankResponseError)
      end
    end

    context "when the finish reason is content_filter" do
      let(:stubs) { Faraday::Adapter::Test::Stubs.new }
      let(:test_connection) do
        Faraday.new do |builder|
          builder.adapter :test, stubs
          builder.request :json
          builder.response :json
          builder.response :raise_error
        end
      end
      let(:request_count) { [0] }

      before do
        allow(llm).to receive(:connection).and_return(test_connection)
        allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
      end

      def stub_completion(content)
        stubs.post("chat/completions") do |_env|
          request_count[0] += 1
          [
            200,
            { "Content-Type" => "application/json" },
            {
              "id" => "gen-filtered",
              "choices" => [{
                "index" => 0,
                "message" => { "role" => "assistant", "content" => content },
                "finish_reason" => "content_filter",
                "native_finish_reason" => "SAFETY"
              }],
              "usage" => { "prompt_tokens" => 12, "completion_tokens" => 3, "total_tokens" => 15 }
            }
          ]
        end
      end

      it "raises RefusalError on the first attempt for a blank response" do
        stub_completion(nil)

        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }])
        end.to raise_error(Raif::Errors::RefusalError, /\(finish reason: content_filter\)\z/)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.retry_count).to eq(0)
      end

      it "raises RefusalError rather than completing with partial text" do
        stub_completion("Here is the first part of")

        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }])
        end.to raise_error(Raif::Errors::RefusalError)

        expect(request_count[0]).to eq(1)
        expect(Raif::ModelCompletion.last.raw_response).to eq("Here is the first part of")
      end

      it "raises RefusalError after the partial deltas of a streamed response" do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(5)
        events = [
          { "id" => "gen-filtered", "choices" => [{ "index" => 0, "delta" => { "content" => "Here is the first part of" } }] },
          { "id" => "gen-filtered", "choices" => [{ "index" => 0, "delta" => {}, "finish_reason" => "content_filter" }] }
        ]
        stubs.post("chat/completions") do |env|
          request_count[0] += 1
          sse = events.map { |event| "data: #{event.to_json}\r\n\r\n" }.join + "data: [DONE]\r\n\r\n"
          env.request.on_data.call(sse, sse.bytesize, env)
          [200, { "Content-Type" => "text/event-stream" }, ""]
        end
        deltas = []

        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_model_completion, delta, _event| deltas << delta }
        end.to raise_error(Raif::Errors::RefusalError)

        expect(request_count[0]).to eq(1)
        expect(deltas).to eq(["Here is the first part of"])
      end
    end

    context "errors" do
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
                "code": 429,
                "message": "Rate limited",
                "metadata": ""
              }
            }
          JSON
        end

        before do
          stubs.post("chat/completions") do |_env|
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
              "error": {
                "code": 500,
                "message": "Internal server error",
                "metadata": ""
              }
            }
          JSON
        end

        before do
          stubs.post("chat/completions") do |_env|
            raise Faraday::ServerError.new(
              "Internal server error",
              { status: 500, body: error_response_body }
            )
          end

          allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
        end

        it "raises a ServerError with the error message" do
          expect do
            llm.chat(message: "Hello")
          end.to raise_error(Faraday::ServerError)
        end
      end
    end
  end

  describe "#build_request_parameters" do
    describe "the provider data retention parameters" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5"
        )
      end

      let(:params) { llm.send(:build_request_parameters, model_completion) }

      it "sends data_collection: deny, so OpenRouter avoids providers that train on prompts" do
        expect(params[:provider]).to eq({ data_collection: "deny" })
      end

      it "sends the configured value when the host app opts in" do
        allow(Raif.config).to receive(:open_router_data_collection).and_return("allow")

        expect(params[:provider]).to eq({ data_collection: "allow" })
      end

      it "prefers a request-scoped override over the config value" do
        model_completion.open_router_data_collection = :allow

        expect(params[:provider]).to eq({ data_collection: "allow" })
      end

      # OpenRouter treats zdr: false and an absent zdr alike, so sending false
      # would add a parameter that cannot change the routing.
      it "omits zdr by default" do
        expect(params[:provider]).to_not have_key(:zdr)
      end

      it "sends zdr: true when the host app enables it" do
        allow(Raif.config).to receive(:open_router_zdr).and_return(true)

        expect(params[:provider]).to eq({ data_collection: "deny", zdr: true })
      end

      it "prefers a request-scoped zdr override over the config value" do
        allow(Raif.config).to receive(:open_router_zdr).and_return(true)
        model_completion.open_router_zdr = false

        expect(params[:provider]).to_not have_key(:zdr)
      end
    end

    context "with system prompt" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          system_prompt: "You are a helpful assistant.",
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5",
          temperature: 0.5
        )
      end

      it "builds the correct parameters with system prompt" do
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:model]).to eq("anthropic/claude-sonnet-5")
        expect(params[:temperature]).to eq(0.5)
        expect(params[:messages].first["role"]).to eq("system")
        expect(params[:messages].first["content"]).to eq("You are a helpful assistant.")
        expect(params[:messages].last["role"]).to eq("user")
        expect(params[:messages].last["content"]).to eq("Hello")
        expect(params[:stream]).to eq(nil)
      end
    end

    context "with model tools" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "I need information" }],
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5",
          available_model_tools: ["Raif::TestModelTool"]
        )
      end

      it "includes tools in the request parameters" do
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:tools]).to be_an(Array)
        expect(params[:tools].length).to eq(1)

        tool = params[:tools].first
        expect(tool[:type]).to eq("function")
        expect(tool[:function][:name]).to eq(Raif::TestModelTool.tool_name)
        expect(tool[:function][:description]).to eq("Mock Tool Description")
        expect(tool[:function][:parameters]).to eq(Raif::TestModelTool.tool_arguments_schema)
      end
    end

    context "when the model supports temperature" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_router_llama_3_1_8b_instruct",
          model_api_name: "meta-llama/llama-3.1-8b-instruct",
          temperature: 0.5
        )
      end

      it "includes temperature in the request parameters" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params[:temperature]).to eq(0.5)
      end
    end

    context "when the model does not support temperature" do
      # OpenRouter routes with provider.require_parameters: true on schema'd
      # JSON requests, so a request carrying an unsupported parameter matches
      # zero endpoints and 404s. Models that deprecate temperature (Claude 5
      # generation) must not receive it.
      let(:llm){ Raif.llm(:open_router_claude_5_sonnet) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5",
          temperature: 0.5
        )
      end

      it "omits temperature from the request parameters" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params).not_to have_key(:temperature)
      end
    end

    context "with a json_response_schema present" do
      let(:test_task){ Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5",
          response_format: "json",
          source: test_task
        )
      end

      it "sends response_format: json_schema with strict:true and the source's schema" do
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:response_format]).to eq({
          type: "json_schema",
          json_schema: {
            name: "json_response_schema",
            strict: true,
            schema: model_completion.json_response_schema,
          },
        })
      end

      it "adds provider.require_parameters: true so OpenRouter only routes to providers honoring the parameter" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params[:provider]).to eq({ data_collection: "deny", require_parameters: true })
      end

      it "does not add a json_response function tool to params[:tools]" do
        params = llm.send(:build_request_parameters, model_completion)

        if params[:tools].present?
          tool_names = params[:tools].map{|t| t.dig(:function, :name) }
          expect(tool_names).not_to include("json_response")
        else
          expect(params[:tools]).to be_blank
        end
      end

      it "sets model_completion.response_format_parameter to 'json_schema'" do
        llm.send(:build_request_parameters, model_completion)
        expect(model_completion.response_format_parameter).to eq("json_schema")
      end

      it "honors a caller-set tool_choice alongside the schema" do
        model_completion.tool_choice = "required"
        model_completion.available_model_tools = ["Raif::TestModelTool"]

        params = llm.send(:build_request_parameters, model_completion)
        expect(params[:tool_choice]).to eq("required")
        expect(params[:parallel_tool_calls]).to eq(false)
      end

      it "raises Raif::Errors::OpenAi::JsonSchemaError when the schema does not satisfy strict-mode constraints" do
        invalid_schema = { type: "object", properties: { joke: { type: "string" } } } # missing additionalProperties: false and required
        allow(model_completion).to receive(:json_response_schema).and_return(invalid_schema)

        expect do
          llm.send(:build_request_parameters, model_completion)
        end.to raise_error(Raif::Errors::OpenAi::JsonSchemaError)
      end
    end

    context "when response_format is :json but no json_response_schema is present (fallback)" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Tell me a joke" }],
          llm_model_key: "open_router_claude_5_sonnet",
          model_api_name: "anthropic/claude-sonnet-5",
          response_format: "json"
        )
      end

      it "sets response_format: json_object" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params[:response_format]).to eq({ type: "json_object" })
      end

      it "does not add provider.require_parameters" do
        params = llm.send(:build_request_parameters, model_completion)
        expect(params[:provider]).to eq({ data_collection: "deny" })
      end

      it "sets model_completion.response_format_parameter to 'json_object'" do
        llm.send(:build_request_parameters, model_completion)
        expect(model_completion.response_format_parameter).to eq("json_object")
      end
    end
  end

  describe "#extract_response_tool_calls" do
    context "when there are tool calls in the response" do
      let(:response_json) do
        {
          "choices" => [
            {
              "message" => {
                "tool_calls" => [
                  {
                    "id" => "call_123",
                    "type" => "function",
                    "function" => {
                      "name" => "test_tool",
                      "arguments" => "{\"query\":\"test query\"}"
                    }
                  }
                ]
              }
            }
          ]
        }
      end

      it "extracts tool calls correctly" do
        tool_calls = llm.send(:extract_response_tool_calls, response_json)

        expect(tool_calls).to be_an(Array)
        expect(tool_calls.length).to eq(1)

        tool_call = tool_calls.first
        expect(tool_call["name"]).to eq("test_tool")
        expect(tool_call["arguments"]).to eq({ "query" => "test query" })
      end
    end

    context "when there are no tool calls in the response" do
      let(:response_json) do
        {
          "choices" => [
            {
              "message" => {
                "content" => "Response content"
              }
            }
          ]
        }
      end

      it "returns nil" do
        tool_calls = llm.send(:extract_response_tool_calls, response_json)
        expect(tool_calls).to eq(nil)
      end
    end
  end

  describe "#build_forced_tool_choice" do
    it "returns the correct format for forcing a specific tool" do
      result = llm.build_forced_tool_choice("agent_final_answer")
      expect(result).to eq({ "type" => "function", "function" => { "name" => "agent_final_answer" } })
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
        llm_model_key: "open_router_anthropic_claude_4_sonnet",
        model_api_name: "anthropic/claude-sonnet-4-20250514",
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
        llm_model_key: "open_router_anthropic_claude_4_sonnet",
        model_api_name: "anthropic/claude-sonnet-4-20250514",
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
end
