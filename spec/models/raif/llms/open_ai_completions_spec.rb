# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::OpenAiCompletions, type: :model do
  it_behaves_like "an LLM that uses OpenAI's Completions API message formatting"
  it_behaves_like "an LLM that uses OpenAI's Completions API tool formatting"

  let(:llm){ Raif.llm(:open_ai_gpt_4o) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
  end

  describe "#update_model_completion" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "open_ai_gpt_4o",
        model_api_name: "gpt-4o"
      )
    end

    def response_json_with_finish_reason(finish_reason)
      {
        "id" => "chatcmpl-123",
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
      it "makes a request to the OpenAI API and processes the response", vcr: { cassette_name: "open_ai_completions/format_text" } do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant")

        expect(model_completion.raw_response).to eq("Hello! How can I assist you today?")
        expect(model_completion.completion_tokens).to eq(9)
        expect(model_completion.prompt_tokens).to eq(17)
        expect(model_completion.total_tokens).to eq(26)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
        expect(model_completion.system_prompt).to eq("You are a helpful assistant")
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(nil)
        expect(model_completion.response_format).to eq("text")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("open_ai_gpt_4o")
        expect(model_completion.model_api_name).to eq("gpt-4o")
        expect(model_completion.response_format_parameter).to be_nil
        expect(model_completion.response_id).to eq("chatcmpl-abc123")
        expect(model_completion.response_array).to eq([{
          "finish_reason" => "stop",
          "index" => 0,
          "logprobs" => nil,
          "message" => {
            "annotations" => [],
            "content" => "Hello! How can I assist you today?",
            "refusal" => nil,
            "role" => "assistant"
          }
        }])
      end

      context "when using a model without temperature support" do
        let(:llm) { Raif.llm(:open_ai_gpt_5_6_terra) }

        it "makes a request to the OpenAI API and processes the response", vcr: { cassette_name: "open_ai_completions/format_text_gpt_5_6_terra" } do
          model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant")

          expect(model_completion.raw_response).to eq("Hello! How can I assist you today?")
          expect(model_completion.completion_tokens).to eq(27)
          expect(model_completion.prompt_tokens).to eq(16)
          expect(model_completion.total_tokens).to eq(43)
          expect(model_completion).to be_persisted
          expect(model_completion.temperature).to eq(nil) # the model does not support temperature
        end
      end
    end

    context "when the response format is json" do
      it "makes a request to the OpenAI API and processes the response", vcr: { cassette_name: "open_ai_completions/format_json" } do
        messages = [
          { role: "user", content: "Hello" },
          { role: "assistant", content: "Hello! How can I assist you today?" },
          { role: "user", content: "Can you you tell me a joke? Respond in json." },
        ]

        system_prompt = "You are a helpful assistant who specializes in telling jokes. Your response should be a properly formatted JSON object containing a single `joke` key. Do not include any other text in your response outside the JSON object." # rubocop:disable Layout/LineLength

        model_completion = llm.chat(messages: messages, response_format: :json, system_prompt: system_prompt)

        expect(model_completion.raw_response).to eq("{\n  \"joke\": \"Why did the scarecrow win an award? Because he was outstanding in his field!\"\n}") # rubocop:disable Layout/LineLength
        expect(model_completion.parsed_response).to eq({ "joke" => "Why did the scarecrow win an award? Because he was outstanding in his field!" })
        expect(model_completion.completion_tokens).to eq(25)
        expect(model_completion.prompt_tokens).to eq(90)
        expect(model_completion.total_tokens).to eq(115)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([
          { "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] },
          { "role" => "assistant", "content" => [{ "text" => "Hello! How can I assist you today?", "type" => "text" }] },
          { "role" => "user", "content" => [{ "text" => "Can you you tell me a joke? Respond in json.", "type" => "text" }] }
        ])
        expect(model_completion.system_prompt).to eq(system_prompt)
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(nil)
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("open_ai_gpt_4o")
        expect(model_completion.model_api_name).to eq("gpt-4o")
        expect(model_completion.response_format_parameter).to eq("json_object")
        expect(model_completion.response_id).to eq("chatcmpl-abc123")
        expect(model_completion.response_array).to eq([
          {
            "index" => 0,
            "message" => {
              "role" => "assistant",
              "content" => "{\n  \"joke\": \"Why did the scarecrow win an award? Because he was outstanding in his field!\"\n}",
              "refusal" => nil,
              "annotations" => []
            },
            "logprobs" => nil,
            "finish_reason" => "stop"
          }
        ])
      end
    end

    context "when using developer-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "open_ai_completions/developer_managed_fetch_url" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        )

        expect(model_completion.raw_response).to eq(nil)
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_array).to eq([{
          "index" => 0,
          "message" => {
            "role" => "assistant",
            "content" => nil,
            "tool_calls" => [{
              "id" => "call_abc123",
              "type" => "function",
              "function" => { "name" => "fetch_url", "arguments" => "{\"url\":\"https://www.wsj.com\"}" }
            }],
            "refusal" => nil,
            "annotations" => []
          },
          "logprobs" => nil,
          "finish_reason" => "tool_calls"
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "call_abc123",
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

      it "streams a text response correctly", vcr: { cassette_name: "open_ai_completions/streaming_text" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Hello" }]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq("Hello! How can I assist you today?")
        expect(model_completion.completion_tokens).to eq(9)
        expect(model_completion.prompt_tokens).to eq(8)
        expect(model_completion.total_tokens).to eq(17)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{
            "text" => "Hello",
            "type" => "text"
          }],
          "role" => "user"
        }])

        expect(deltas).to eq(["Hello! How", " can I assist", " you today", "?"])
      end

      it "streams a json response correctly", vcr: { cassette_name: "open_ai_completions/streaming_json" } do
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
        expect(model_completion.completion_tokens).to eq(20)
        expect(model_completion.prompt_tokens).to eq(72)
        expect(model_completion.total_tokens).to eq(92)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{ "text" => "Can you you tell me a joke? Respond in json.", "type" => "text" }],
          "role" => "user"
        }])

        expect(deltas).to eq(["{\n \"joke\":", " \"Why don't", " scientists", " trust atoms", "? Because they", " make up everything", "!\"\n}"])
      end

      it "streams a response with tool calls correctly", vcr: { cassette_name: "open_ai_completions/streaming_tool_calls" } do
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
              "id" => "call_abc123",
              "type" => "function",
              "function" => { "name" => "fetch_url", "arguments" => "{\"url\":\"https://www.wsj.com\"}" }
            }],
          },
          "finish_reason" => "tool_calls"
        }])

        expect(model_completion.response_tool_calls).to eq([{
          "provider_tool_call_id" => "call_abc123",
          "name" => "fetch_url",
          "arguments" => { "url" => "https://www.wsj.com" }
        }])

        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "content" => [{ "text" => "What's on the homepage of https://www.wsj.com today?", "type" => "text" }],
          "role" => "user"
        }])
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
          stubs.post("chat/completions") do |_env|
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

      context "when the API returns a 429 for exhausted quota" do
        let(:requests) { [] }

        before do
          body = {
            error: { message: "You exceeded your current quota", type: "insufficient_quota", param: nil, code: "insufficient_quota" }
          }.to_json

          stubs.post("chat/completions") do |env|
            requests << env
            [429, { "Content-Type" => "application/json" }, body]
          end

          allow(Raif::Utils::TransientRetry).to receive(:sleep_for)
        end

        it "fails without retrying and records the provider's body" do
          expect do
            llm.chat(messages: [{ role: "user", content: "Hello" }])
          end.to raise_error(Faraday::TooManyRequestsError)

          expect(requests.size).to eq(1)

          model_completion = Raif::ModelCompletion.last
          expect(model_completion.retry_count).to eq(0)
          expect(model_completion.failure_error).to eq("Faraday::TooManyRequestsError")
          expect(model_completion.failure_response_status).to eq(429)
          expect(model_completion.failure_response_body).to include("insufficient_quota")
        end
      end
    end
  end

  describe "#validate_json_schema!" do
    it "requires all objects to have additionalProperties set to false" do
      schema = {
        type: "object",
        properties: {
          foo: { type: "string" }
        }
      }
      expect { llm.validate_json_schema!(schema) }.to raise_error(Raif::Errors::OpenAi::JsonSchemaError)
    end

    it "requires top level type to be object" do
      schema = {
        type: "array",
        items: { type: "string" }
      }
      expect { llm.validate_json_schema!(schema) }.to raise_error(Raif::Errors::OpenAi::JsonSchemaError)
    end

    it "requires that all fields must be required" do
      schema = {
        type: "object",
        additionalProperties: false,
        properties: {
          foo: { type: "string" }
        }
      }
      expect { llm.validate_json_schema!(schema) }.to raise_error(Raif::Errors::OpenAi::JsonSchemaError)
    end

    it "returns true for a valid schema" do
      schema = {
        type: "object",
        additionalProperties: false,
        required: ["foo"],
        properties: {
          foo: { type: "string" }
        }
      }
      expect(llm.validate_json_schema!(schema)).to eq(true)
    end
  end

  describe "reasoning effort" do
    def completion_for(**attrs)
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "open_ai_gpt_4o",
        model_api_name: "gpt-4o",
        response_format: "text",
        **attrs
      )
    end

    it "is supported by the Chat Completions adapter but not by XAi or BedrockMantle" do
      expect(described_class.supports_reasoning_effort?).to be(true)
      expect(Raif::Llms::XAi.supports_reasoning_effort?).to be(false)
      expect(Raif::Llms::BedrockMantle.supports_reasoning_effort?).to be(false)
    end

    it "sends reasoning_effort as a top-level parameter" do
      model_completion = completion_for
      model_completion.reasoning_effort = "low"

      expect(llm.send(:build_request_parameters, model_completion)[:reasoning_effort]).to eq("low")
    end

    it "sends it on a streaming request" do
      model_completion = completion_for(stream_response: true)
      model_completion.reasoning_effort = "high"
      parameters = llm.send(:build_request_parameters, model_completion)

      expect(parameters[:stream]).to be(true)
      expect(parameters[:reasoning_effort]).to eq("high")
    end

    it "omits reasoning_effort when no level is set" do
      expect(llm.send(:build_request_parameters, completion_for)).not_to have_key(:reasoning_effort)
    end
  end

  describe "#build_request_parameters" do
    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    context "for text response format" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "open_ai_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.8,
          response_format: "text",
          system_prompt: system_prompt
        )
      end

      context "with system prompt" do
        let(:system_prompt) { "You are a helpful assistant" }

        it "includes system prompt in the parameters" do
          expect(parameters[:model]).to eq("gpt-4o")
          expect(parameters[:temperature]).to eq(0.8)
          expect(parameters[:messages]).to contain_exactly(
            { "role" => "system", "content" => "You are a helpful assistant" },
            { "role" => "user", "content" => "Hello" }
          )
          expect(parameters[:response_format]).to be_nil
        end
      end

      context "without system prompt" do
        let(:system_prompt) { nil }

        it "builds parameters without system prompt" do
          expect(parameters[:model]).to eq("gpt-4o")
          expect(parameters[:temperature]).to eq(0.8)
          expect(parameters[:messages]).to eq([{ "role" => "user", "content" => "Hello" }])
          expect(parameters[:response_format]).to be_nil
        end
      end
    end

    context "for JSON response format" do
      let(:system_prompt) { "You are a helpful assistant" }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          system_prompt: system_prompt,
          llm_model_key: "open_ai_gpt_4o",
          model_api_name: "gpt-4o",
          temperature: 0.5,
          response_format: "json"
        )
      end

      context "with existing system prompt" do
        it "appends 'Return your response as json.' to the system prompt" do
          message = parameters[:messages].first
          expect(message["role"]).to eq("system")
          expect(message["content"]).to eq("You are a helpful assistant. Return your response as JSON.")
        end
      end

      context "with no existing system prompt" do
        let(:system_prompt) { nil }

        it "Sets the system prompt to 'Return your response as JSON.'" do
          message = parameters[:messages].first
          expect(message["role"]).to eq("system")
          expect(message["content"]).to eq("Return your response as JSON.")
        end
      end

      context "when the model completion has a json_response_schema" do
        before do
          model_completion.source = Raif::TestJsonTask.new
        end

        it "sets the response_format to json_schema" do
          expect(parameters[:response_format]).to eq({
            type: "json_schema",
            json_schema: {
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
          expect(parameters[:response_format]).to eq({ type: "json_object" })
        end
      end
    end
  end

  describe "#determine_response_format" do
    context "with text response format" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          response_format: "text",
          llm_model_key: "open_ai_gpt_4o"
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
          llm_model_key: "open_ai_gpt_4o",
          model_api_name: "gpt-4o"
        )
      end

      it "returns the default json_schema format" do
        expect(model_completion.json_response_schema).to eq(nil)
        expect(llm.send(:determine_response_format, model_completion)).to eq({ type: "json_object" })
      end
    end

    context "with json response format and a model that doesn't support structured outputs" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          response_format: "json",
          llm_model_key: "open_ai_gpt_6_luna",
          model_api_name: "gpt-6-luna",
          source: Raif::TestJsonTask.new
        )
      end

      it "returns json_object type when structured outputs are not supported" do
        llm = Raif.llm(:open_ai_gpt_6_luna)
        expect(llm).to receive(:supports_structured_outputs?).and_return(false)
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
          llm_model_key: "open_ai_gpt_4o",
          model_api_name: "gpt-4o"
        )
        allow(mc).to receive(:source).and_return(source)
        mc
      end

      it "returns json_schema format with schema" do
        result = llm.send(:determine_response_format, model_completion)
        expect(result).to eq({
          type: "json_schema",
          json_schema: {
            name: "json_response_schema",
            strict: true,
            schema: schema
          }
        })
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
        llm_model_key: "open_ai_gpt_4_1",
        model_api_name: "gpt-4.1",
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
        llm_model_key: "open_ai_gpt_4_1",
        model_api_name: "gpt-4.1",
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
