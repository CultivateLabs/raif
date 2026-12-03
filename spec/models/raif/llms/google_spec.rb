# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llms::Google, type: :model do
  let(:llm) { Raif.llm(:google_gemini_3_8_flash) }

  before do
    allow(Raif.config).to receive(:llm_api_requests_enabled) { true }
    allow(Raif.config).to receive(:google_models_enabled) { true }
    allow(Raif.config).to receive(:google_api_key) { ENV["GOOGLE_AI_API_KEY"] }
  end

  describe "#update_model_completion" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        llm_model_key: "google_gemini_3_8_flash",
        model_api_name: "gemini-3.8-flash"
      )
    end

    def response_json_with_finish_reason(finish_reason)
      {
        "candidates" => [
          {
            "content" => { "parts" => [{ "text" => "Hello" }] },
            "finishReason" => finish_reason
          }
        ],
        "usageMetadata" => { "promptTokenCount" => 10, "candidatesTokenCount" => 5, "totalTokenCount" => 15 }
      }
    end

    it "stores the finish reason and flags a MAX_TOKENS response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_finish_reason("MAX_TOKENS"))

      expect(model_completion.response_finish_reason).to eq("MAX_TOKENS")
      expect(model_completion).to be_truncated
    end

    # Gemini 4 reports this when a non-streaming request reaches Google's per-request output cap.
    it "flags a CONTINUATION response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_finish_reason("CONTINUATION"))

      expect(model_completion.response_finish_reason).to eq("CONTINUATION")
      expect(model_completion).to be_truncated
    end

    it "does not flag a normally completed response as truncated" do
      llm.send(:update_model_completion, model_completion, response_json_with_finish_reason("STOP"))

      expect(model_completion.response_finish_reason).to eq("STOP")
      expect(model_completion).not_to be_truncated
    end
  end

  describe "#chat" do
    context "when the response format is text" do
      it "makes a request to the Google API and processes the response", vcr: { cassette_name: "google/format_text" } do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], system_prompt: "You are a helpful assistant")

        expect(model_completion.raw_response).to eq("Hello! How can I help you today?")
        # candidatesTokenCount (9) + thoughtsTokenCount (32) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(41)
        expect(model_completion.prompt_tokens).to eq(7)
        expect(model_completion.total_tokens).to eq(48)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{ "role" => "user", "parts" => [{ "text" => "Hello" }] }])
        expect(model_completion.system_prompt).to eq("You are a helpful assistant")
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(65_536)
        expect(model_completion.response_format).to eq("text")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("google_gemini_3_8_flash")
        expect(model_completion.model_api_name).to eq("gemini-3.8-flash")
        expect(model_completion.response_format_parameter).to be_nil
        expect(model_completion.response_array).to eq([
          { "text" => "Hello! How can I help you today?", "thoughtSignature" => "<GOOGLE_THOUGHT_SIGNATURE>" }
        ])
      end
    end

    context "on a model that does not claim temperature" do
      let(:llm) { Raif.llm(:google_gemini_4_hydrogen) }
      let(:stubs) { Faraday::Adapter::Test::Stubs.new }
      let(:sent_bodies) { [] }

      before do
        stubs.post("models/gemini-4-hydrogen:generateContent") do |env|
          sent_bodies << JSON.parse(env.request_body)
          [
            200,
            { "Content-Type" => "application/json" },
            {
              candidates: [{ content: { role: "model", parts: [{ text: "Hi" }] }, finishReason: "STOP" }],
              usageMetadata: { promptTokenCount: 3, candidatesTokenCount: 1, totalTokenCount: 4 }
            }.to_json
          ]
        end

        allow(llm).to receive(:connection).and_return(
          Faraday.new do |builder|
            builder.adapter :test, stubs
            builder.request :json
            builder.response :json
            builder.response :raise_error
          end
        )
      end

      it "neither sends nor saves a temperature, even when the caller sets one" do
        model_completion = llm.chat(messages: [{ role: "user", content: "Hello" }], temperature: 0.4)

        expect(sent_bodies.size).to eq(1)
        expect(sent_bodies.first["generationConfig"]).not_to have_key("temperature")
        expect(model_completion.raw_response).to eq("Hi")
        expect(model_completion.reload.temperature).to be_nil
      end
    end

    context "when the response format is json" do
      it "makes a request to the Google API and processes the response", vcr: { cassette_name: "google/format_json" } do
        messages = [
          { role: "user", content: "Hello" },
          { role: "assistant", content: "Hello! How can I assist you today?" },
          { role: "user", content: "Can you tell me a joke? Respond in json." }
        ]

        system_prompt = <<~PROMPT.squish
          You are a helpful assistant who specializes in telling jokes. Your response should be a properly
          formatted JSON object containing a single `joke` key. Do not include any other text in your
          response outside the JSON object.
        PROMPT

        model_completion = llm.chat(messages: messages, response_format: :json, system_prompt: system_prompt)

        expect(model_completion.raw_response).to eq(
          %({"joke": "Why do we tell actors to 'break a leg'? Because every play has a cast."})
        )
        expect(model_completion.parsed_response).to eq({
          "joke" => "Why do we tell actors to 'break a leg'? Because every play has a cast."
        })
        # candidatesTokenCount (23) + thoughtsTokenCount (328) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(351)
        expect(model_completion.prompt_tokens).to eq(66)
        expect(model_completion.total_tokens).to eq(417)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([
          { "role" => "user", "parts" => [{ "text" => "Hello" }] },
          { "role" => "model", "parts" => [{ "text" => "Hello! How can I assist you today?" }] },
          { "role" => "user", "parts" => [{ "text" => "Can you tell me a joke? Respond in json." }] }
        ])
        expect(model_completion.system_prompt).to eq(system_prompt)
        expect(model_completion.temperature).to be_nil
        expect(model_completion.max_completion_tokens).to eq(65_536)
        expect(model_completion.response_format).to eq("json")
        expect(model_completion.source).to be_nil
        expect(model_completion.llm_model_key).to eq("google_gemini_3_8_flash")
        expect(model_completion.model_api_name).to eq("gemini-3.8-flash")
      end
    end

    context "when using developer-managed tools" do
      it "extracts tool calls correctly", vcr: { cassette_name: "google/developer_managed_fetch_url" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        )

        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_tool_calls.length).to eq(1)
        expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
        expect(model_completion.response_tool_calls.first["arguments"]).to eq({ "url" => "https://www.wsj.com" })
        expect(model_completion.response_tool_calls.first["provider_tool_call_id"]).to be_present
        # candidatesTokenCount (23) + thoughtsTokenCount (52) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(75)
        expect(model_completion.prompt_tokens).to eq(76)
        # total_tokens = prompt + candidates + thoughts
        expect(model_completion.total_tokens).to eq(151)
        # raw_response should be blank when only tool calls are returned
        expect(model_completion.raw_response).to be_blank
      end

      it "forces tool use with tool_choice", vcr: { cassette_name: "google/forced_tool_choice" } do
        # Use a prompt that wouldn't naturally trigger fetch_url, but force it anyway
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Tell me about the Ruby programming language" }],
          available_model_tools: [Raif::ModelTools::FetchUrl],
          tool_choice: "Raif::ModelTools::FetchUrl"
        )

        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.tool_choice).to eq("Raif::ModelTools::FetchUrl")
        # The model should be forced to call the tool even though the prompt doesn't naturally suggest it
        expect(model_completion.response_tool_calls.length).to eq(1)
        expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
        expect(model_completion.response_tool_calls.first["arguments"]).to have_key("url")
        expect(model_completion.response_tool_calls.first["provider_tool_call_id"]).to be_present
      end
    end

    context "when using provider-managed tools" do
      it "extracts web search results correctly", vcr: { cassette_name: "google/provider_managed_web_search" } do
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What are the latest developments in Ruby on Rails?" }],
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]
        )

        expect(model_completion.raw_response).to be_present
        expect(model_completion.raw_response).to include("Ruby on Rails")
        expect(model_completion.raw_response).to include("Rails 8.0")
        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::ProviderManaged::WebSearch"])
        # candidatesTokenCount (1155) + thoughtsTokenCount (748) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(1903)
        # promptTokenCount (158); this recording reports no separate toolUsePromptTokenCount.
        expect(model_completion.prompt_tokens).to eq(158)
        # total_tokens = prompt + candidates + thoughts
        expect(model_completion.total_tokens).to eq(2061)

        # Test that citations are extracted from grounding metadata
        expect(model_completion.citations).to be_an(Array)
        expect(model_completion.citations.length).to eq(6)
        expect(model_completion.citations.first).to have_key("url")
        expect(model_completion.citations.first).to have_key("title")
        expect(model_completion.citations.first["title"]).to eq("avohq.io")

        # Verify citation sources include expected domains
        citation_titles = model_completion.citations.map { |c| c["title"] }
        expect(citation_titles).to include("rubyonrails.org")
      end
    end

    context "streaming" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(10)
      end

      it "streams a text response correctly", vcr: { cassette_name: "google/streaming_text" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Please write me a poem" }]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(deltas).to eq([
          "The quiet sits upon the sill,\nIn folds of slate and morning blue;\nThe waking world is standing",
          " still,\nAnd keeps its heavy news from you.\n\nThe streetlights blink their weary eyes,\nA lone bird",
          " tests the silver air;\nBefore the sun reclaims the skies,\nThere is no burden left to bear.\n\nThe kettle sighs with",
          " rising steam,\nA warmth against the fading chill;\nYou hold the remnants of a dream,\nWhile shadows linger",
          " on the hill.\n\nSo breathe it in, this unmade day,\nBefore the clock begins to run—\nThe night has washed the",
          " slate away,\nAnd life waits softly for the sun."
        ])

        expect(model_completion.raw_response).to eq("The quiet sits upon the sill,\nIn folds of slate and morning blue;\nThe waking world is standing still,\nAnd keeps its heavy news from you.\n\nThe streetlights blink their weary eyes,\nA lone bird tests the silver air;\nBefore the sun reclaims the skies,\nThere is no burden left to bear.\n\nThe kettle sighs with rising steam,\nA warmth against the fading chill;\nYou hold the remnants of a dream,\nWhile shadows linger on the hill.\n\nSo breathe it in, this unmade day,\nBefore the clock begins to run—\nThe night has washed the slate away,\nAnd life waits softly for the sun.") # rubocop:disable Layout/LineLength
        # candidatesTokenCount (139) + thoughtsTokenCount (896) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(1035)
        expect(model_completion.prompt_tokens).to eq(6)
        # total_tokens includes thoughtsTokenCount (896) in addition to prompt + completion
        expect(model_completion.total_tokens).to eq(1041)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{ "role" => "user", "parts" => [{ "text" => "Please write me a poem" }] }])
      end

      it "streams a json response correctly", vcr: { cassette_name: "google/streaming_json" } do
        system_prompt = <<~PROMPT.squish
          You are a helpful assistant who specializes in telling jokes. Your response should be a properly
          formatted JSON object containing a single `joke` key. Do not include any other text in your
          response outside the JSON object.
        PROMPT

        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "Can you tell me a joke? Respond in json." }],
          system_prompt: system_prompt,
          response_format: :json
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.raw_response).to eq(
          %({"joke": "Why do programmers prefer dark mode? Because light attracts bugs."})
        )
        expect(model_completion.parsed_response).to eq({
          "joke" => "Why do programmers prefer dark mode? Because light attracts bugs."
        })
        # candidatesTokenCount (17) + thoughtsTokenCount (208) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(225)
        expect(model_completion.prompt_tokens).to eq(54)
        # total_tokens includes thoughtsTokenCount (208) in addition to prompt + completion
        expect(model_completion.total_tokens).to eq(279)
        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "role" => "user",
          "parts" => [{ "text" => "Can you tell me a joke? Respond in json." }]
        }])

        expect(deltas).not_to be_empty
      end

      it "streams a response with tool calls correctly", vcr: { cassette_name: "google/streaming_tool_calls" } do
        deltas = []
        model_completion = llm.chat(
          messages: [{ role: "user", content: "What's on the homepage of https://www.wsj.com today?" }],
          available_model_tools: [Raif::ModelTools::FetchUrl]
        ) do |_model_completion, delta, _sse_event|
          deltas << delta
        end

        expect(model_completion.available_model_tools).to eq(["Raif::ModelTools::FetchUrl"])
        expect(model_completion.response_tool_calls.length).to eq(1)
        expect(model_completion.response_tool_calls.first["name"]).to eq("fetch_url")
        expect(model_completion.response_tool_calls.first["arguments"]).to eq({ "url" => "https://www.wsj.com" })
        expect(model_completion.response_tool_calls.first["provider_tool_call_id"]).to be_present
        # candidatesTokenCount (23) + thoughtsTokenCount (47) -- Gemini reports
        # thinking tokens separately but bills them at the output rate.
        expect(model_completion.completion_tokens).to eq(70)
        expect(model_completion.prompt_tokens).to eq(76)
        # total_tokens = prompt + candidates + thoughts
        expect(model_completion.total_tokens).to eq(146)
        # raw_response should be blank when only tool calls are returned
        expect(model_completion.raw_response).to be_blank

        expect(model_completion).to be_persisted
        expect(model_completion.messages).to eq([{
          "role" => "user",
          "parts" => [{ "text" => "What's on the homepage of https://www.wsj.com today?" }]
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
                "code": 429
              }
            }
          JSON
        end

        before do
          stubs.post(%r{models/.*:generateContent}) do |_env|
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
                "code": 500
              }
            }
          JSON
        end

        before do
          stubs.post(%r{models/.*:generateContent}) do |_env|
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

  describe "#build_request_parameters" do
    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    context "with a reasoning effort" do
      let(:llm) { Raif.llm(:google_gemini_4_carbon) }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_4_carbon",
          model_api_name: "gemini-4-carbon",
          response_format: "text"
        )
      end

      it "sends the saved level as thinkingConfig.thinkingLevel" do
        model_completion.reasoning_effort = :low
        expect(parameters[:generationConfig][:thinkingConfig]).to eq({ thinkingLevel: "LOW" })
      end

      it "sends no thinkingConfig when the completion has no level" do
        expect(parameters[:generationConfig]).not_to have_key(:thinkingConfig)
      end

      it "reads only the completion, never the host default" do
        allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :high })
        expect(parameters[:generationConfig]).not_to have_key(:thinkingConfig)
      end
    end

    context "for text response format" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          system_prompt: system_prompt
        )
      end

      context "with system prompt" do
        let(:system_prompt) { "You are a helpful assistant" }

        it "includes system_instruction in the parameters" do
          expect(parameters[:contents]).to eq([{ "role" => "user", "content" => "Hello" }])
          expect(parameters[:system_instruction]).to eq({ parts: [{ text: "You are a helpful assistant" }] })
        end
      end

      context "without system prompt" do
        let(:system_prompt) { nil }

        it "builds parameters without system_instruction" do
          expect(parameters[:contents]).to eq([{ "role" => "user", "content" => "Hello" }])
          expect(parameters).not_to have_key(:system_instruction)
        end
      end

      context "on a model that claims temperature" do
        let(:llm) { Raif.llm(:google_gemini_3_1_pro) }
        let(:system_prompt) { nil }
        let(:model_completion) do
          Raif::ModelCompletion.new(
            messages: [{ role: "user", content: "Hello" }],
            llm_model_key: "google_gemini_3_1_pro",
            model_api_name: "gemini-3.1-pro-preview",
            temperature: 0.8,
            response_format: "text"
          )
        end

        it "sends the completion's temperature" do
          expect(parameters[:generationConfig][:temperature]).to eq(0.8)
        end
      end

      context "on a model that does not claim temperature" do
        let(:llm) { Raif.llm(:google_gemini_4_hydrogen) }
        let(:system_prompt) { nil }
        let(:model_completion) do
          Raif::ModelCompletion.new(
            messages: [{ role: "user", content: "Hello" }],
            llm_model_key: "google_gemini_4_hydrogen",
            model_api_name: "gemini-4-hydrogen",
            temperature: 0.8,
            response_format: "text"
          )
        end

        it "omits temperature even when the completion sets one" do
          expect(parameters[:generationConfig]).not_to have_key(:temperature)
          expect(parameters[:generationConfig][:maxOutputTokens]).to eq(65_536)
        end
      end
    end

    context "for JSON response format" do
      let(:system_prompt) { "You are a helpful assistant" }
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          system_prompt: system_prompt,
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.5,
          response_format: "json"
        )
      end

      context "when the model completion has a json_response_schema" do
        before do
          model_completion.source = Raif::TestJsonTask.new
        end

        it "includes responseSchema in generationConfig" do
          expect(parameters[:generationConfig][:responseMimeType]).to eq("application/json")
          expect(parameters[:generationConfig][:responseSchema]).to be_present
          expect(model_completion.response_format_parameter).to eq("json_schema")
        end

        it "sanitizes additionalProperties from responseSchema" do
          # Verify the original schema has additionalProperties
          expect(model_completion.json_response_schema).to have_key(:additionalProperties)

          # Verify the sanitized schema does not
          response_schema = parameters[:generationConfig][:responseSchema]
          expect(response_schema).not_to have_key(:additionalProperties)
        end
      end

      context "when the model completion does not have a json_response_schema" do
        it "does not include responseSchema" do
          expect(model_completion.json_response_schema).to be_nil
          expect(parameters[:generationConfig]).not_to have_key(:responseSchema)
          expect(model_completion.response_format_parameter).to be_nil
        end

        it "does not include responseMimeType in generationConfig" do
          expect(parameters[:generationConfig]).not_to have_key(:responseMimeType)
        end
      end
    end

    context "with max_completion_tokens" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          max_completion_tokens: 1000
        )
      end

      it "includes maxOutputTokens in generationConfig" do
        expect(parameters[:generationConfig][:maxOutputTokens]).to eq(1000)
      end
    end

    context "with tools" do
      let(:model_completion) do
        mc = Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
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
          functionDeclarations: [{
            name: "test_model_tool",
            description: "Mock Tool Description",
            parameters: {
              type: "object",
              required: ["items"],
              properties: {
                items: {
                  type: "array",
                  items: {
                    type: "object",
                    properties: {
                      title: { type: "string", description: "The title of the item" },
                      description: { type: "string" }
                    },
                    required: ["title", "description"]
                  }
                }
              }
            }
          }]
        })
      end
    end

    context "with tool_choice (forced tool calling)" do
      let(:model_completion) do
        mc = Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          tool_choice: "Raif::TestModelTool"
        )
        allow(mc).to receive(:available_model_tools).and_return(["Raif::TestModelTool"])
        mc
      end

      before do
        allow(llm).to receive(:supports_native_tool_use?).and_return(true)
      end

      it "includes toolConfig with functionCallingConfig to force the specified tool" do
        expect(parameters[:toolConfig]).to eq({
          functionCallingConfig: {
            mode: "ANY",
            allowedFunctionNames: ["test_model_tool"]
          }
        })
      end

      it "still includes the tools in the parameters" do
        expect(parameters[:tools]).to be_present
        expect(parameters[:tools].first[:functionDeclarations].first[:name]).to eq("test_model_tool")
      end
    end
  end

  describe "#build_tools_parameter" do
    let(:model_completion) do
      Raif::ModelCompletion.new(
        messages: [{ role: "user", content: "Hello" }],
        llm_model_key: "google_gemini_3_8_flash",
        model_api_name: "gemini-3.8-flash",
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
          functionDeclarations: [{
            name: "test_model_tool",
            description: "Mock Tool Description",
            parameters: {
              type: "object",
              required: ["items"],
              properties: {
                items: {
                  type: "array",
                  items: {
                    type: "object",
                    properties: {
                      title: { type: "string", description: "The title of the item" },
                      description: { type: "string" }
                    },
                    required: ["title", "description"]
                  }
                }
              }
            }
          }]
        }])
      end
    end

    context "with provider-managed tools" do
      context "with WebSearch tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::WebSearch] }

        it "formats WebSearch tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{ google_search: {} }])
        end
      end

      context "with CodeExecution tool" do
        let(:available_model_tools) { [Raif::ModelTools::ProviderManaged::CodeExecution] }

        it "formats CodeExecution tool correctly" do
          result = llm.send(:build_tools_parameter, model_completion)

          expect(result).to eq([{ code_execution: {} }])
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

    context "with mixed tool types" do
      let(:available_model_tools) { [Raif::TestModelTool, Raif::ModelTools::ProviderManaged::WebSearch] }

      it "formats all tools correctly" do
        result = llm.send(:build_tools_parameter, model_completion)

        expect(result).to contain_exactly(
          { google_search: {} },
          {
            functionDeclarations: [{
              name: "test_model_tool",
              description: "Mock Tool Description",
              parameters: {
                type: "object",
                required: ["items"],
                properties: {
                  items: {
                    type: "array",
                    items: {
                      type: "object",
                      properties: {
                        title: { type: "string", description: "The title of the item" },
                        description: { type: "string" }
                      },
                      required: ["title", "description"]
                    }
                  }
                }
              }
            }]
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
    it "formats an interleaved multi-tool-call turn, preserving each call's thoughtSignature" do
      # Same tool called twice in one turn, each carrying its own thoughtSignature. Google
      # matches functionResponse by name/order, so interleaving must be preserved and the
      # per-call thoughtSignature must round-trip (required for Gemini 2.5+ thinking models).
      messages = [
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "uuid-1",
          "name" => "wikipedia_search",
          "arguments" => { "query" => "France" },
          "assistant_message" => "Searching twice.",
          "provider_metadata" => { "thought_signature" => "sig-1" }
        },
        { "type" => "tool_call_result", "provider_tool_call_id" => "uuid-1", "name" => "wikipedia_search", "result" => { "ok" => 1 } },
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "uuid-2",
          "name" => "wikipedia_search",
          "arguments" => { "query" => "Germany" },
          "provider_metadata" => { "thought_signature" => "sig-2" }
        },
        { "type" => "tool_call_result", "provider_tool_call_id" => "uuid-2", "name" => "wikipedia_search", "result" => { "ok" => 2 } }
      ]

      expect(llm.format_messages(messages)).to eq([
        {
          "role" => "model",
          "parts" => [
            { "text" => "Searching twice." },
            { "functionCall" => { "name" => "wikipedia_search", "args" => { "query" => "France" } }, "thoughtSignature" => "sig-1" }
          ]
        },
        {
          "role" => "user",
          "parts" => [{ "functionResponse" => { "name" => "wikipedia_search", "response" => { "ok" => 1 } } }]
        },
        {
          "role" => "model",
          "parts" => [{ "functionCall" => { "name" => "wikipedia_search", "args" => { "query" => "Germany" } }, "thoughtSignature" => "sig-2" }]
        },
        {
          "role" => "user",
          "parts" => [{ "functionResponse" => { "name" => "wikipedia_search", "response" => { "ok" => 2 } } }]
        }
      ])
    end

    it "formats the messages correctly with a string as the content" do
      messages = [{ "role" => "user", "content" => "Hello" }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([{ "role" => "user", "parts" => [{ "text" => "Hello" }] }])
    end

    it "formats the messages correctly with an array as the content" do
      messages = [{ "role" => "user", "content" => ["Hello", "World"] }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "parts" => [
            { "text" => "Hello" },
            { "text" => "World" }
          ]
        }
      ])
    end

    it "converts assistant role to model" do
      messages = [{ "role" => "assistant", "content" => "Hello" }]
      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([{ "role" => "model", "parts" => [{ "text" => "Hello" }] }])
    end

    it "formats the messages correctly with an image from file" do
      image_path = Raif::Engine.root.join("spec/fixtures/files/cultivate.png")
      image = Raif::ModelImageInput.new(input: image_path)
      messages = [{
        "role" => "user",
        "content" => [
          "What is in this image?",
          image
        ]
      }]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "parts" => [
            { "text" => "What is in this image?" },
            {
              "inlineData" => {
                "mimeType" => "image/png",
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
          "parts" => [
            {
              "fileData" => {
                "mimeType" => nil,
                "fileUri" => image_url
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
          "parts" => [
            { "text" => "What's in this file?" },
            {
              "inlineData" => {
                "mimeType" => "application/pdf",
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
          "parts" => [
            {
              "fileData" => {
                "mimeType" => nil,
                "fileUri" => file_url
              }
            }
          ]
        }
      ])
    end

    it "formats tool call messages correctly" do
      tool_call = {
        "type" => "tool_call",
        "provider_tool_call_id" => "call_123",
        "name" => "fetch_url",
        "arguments" => { "url" => "https://example.com" },
        "assistant_message" => "I'll fetch that for you."
      }
      messages = [tool_call]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "model",
          "parts" => [
            { "text" => "I'll fetch that for you." },
            {
              "functionCall" => {
                "name" => "fetch_url",
                "args" => { "url" => "https://example.com" }
              }
            }
          ]
        }
      ])
    end

    it "formats tool call result messages correctly" do
      tool_call_result = {
        "type" => "tool_call_result",
        "provider_tool_call_id" => "call_123",
        "name" => "fetch_url",
        "result" => { "content" => "Page content here" }
      }
      messages = [tool_call_result]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "parts" => [{
            "functionResponse" => {
              "name" => "fetch_url",
              "response" => { "content" => "Page content here" }
            }
          }]
        }
      ])
    end

    it "formats tool call result messages with string result correctly" do
      tool_call_result = {
        "type" => "tool_call_result",
        "provider_tool_call_id" => "call_123",
        "name" => "fetch_url",
        "result" => "Page content here"
      }
      messages = [tool_call_result]

      formatted_messages = llm.format_messages(messages)
      expect(formatted_messages).to eq([
        {
          "role" => "user",
          "parts" => [{
            "functionResponse" => {
              "name" => "fetch_url",
              "response" => { "output" => "Page content here" }
            }
          }]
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
          "parts" => [
            {
              "functionResponse" => {
                "name" => "fetch_url",
                "response" => { "content" => "Page content here" }
              }
            },
            { "text" => "Summarize it" }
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
        { "role" => "user", "parts" => [{ "text" => "First" }] },
        { "role" => "model", "parts" => [{ "text" => "Second" }] },
        { "role" => "user", "parts" => [{ "text" => "Third" }] }
      ])
    end
  end

  describe "#build_forced_tool_choice" do
    it "returns the correct format for forcing a specific tool" do
      result = llm.build_forced_tool_choice("agent_final_answer")
      expect(result).to eq({ mode: "ANY", allowedFunctionNames: ["agent_final_answer"] })
    end
  end

  describe "#build_required_tool_choice" do
    it "returns the correct format for requiring any tool" do
      expect(llm.build_required_tool_choice).to eq({ mode: "ANY" })
    end
  end

  describe "#build_request_parameters with required tool_choice" do
    let(:parameters) { llm.send(:build_request_parameters, model_completion) }

    context "with only developer-managed tools" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          system_prompt: "You are a helpful assistant",
          available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::AgentFinalAnswer],
          tool_choice: "required"
        )
      end

      it "sets toolConfig to the required format" do
        expect(parameters[:toolConfig]).to eq({ functionCallingConfig: { mode: "ANY" } })
      end

      it "does not include parallel_tool_calls" do
        expect(parameters).not_to have_key(:parallel_tool_calls)
      end
    end

    context "with only provider-managed tools" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          system_prompt: "You are a helpful assistant",
          available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch],
          tool_choice: "required"
        )
      end

      it "omits toolConfig and logs a fallback warning" do
        allow(Raif.logger).to receive(:warn)

        expect(parameters).not_to have_key(:toolConfig)
        expect(Raif.logger).to have_received(:warn).with(/cannot faithfully enforce tool_choice: :required/)
      end
    end

    context "with mixed tool types" do
      let(:model_completion) do
        Raif::ModelCompletion.new(
          messages: [{ role: "user", content: "Hello" }],
          llm_model_key: "google_gemini_3_8_flash",
          model_api_name: "gemini-3.8-flash",
          temperature: 0.8,
          response_format: "text",
          system_prompt: "You are a helpful assistant",
          available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::ProviderManaged::WebSearch],
          tool_choice: "required"
        )
      end

      it "omits toolConfig and logs a fallback warning" do
        allow(Raif.logger).to receive(:warn)

        expect(parameters).not_to have_key(:toolConfig)
        expect(Raif.logger).to have_received(:warn).with(/cannot faithfully enforce tool_choice: :required/)
      end
    end
  end

  describe "#extract_citations" do
    context "with grounding metadata in response" do
      it "extracts citations from grounding chunks" do
        response_json = {
          "candidates" => [{
            "content" => {
              "parts" => [{ "text" => "Based on the search results..." }],
              "role" => "model"
            },
            "groundingMetadata" => {
              "groundingChunks" => [
                {
                  "web" => {
                    "uri" => "https://example.com/page1",
                    "title" => "Example Page 1"
                  }
                },
                {
                  "web" => {
                    "uri" => "https://example.com/page2",
                    "title" => "Example Page 2"
                  }
                }
              ]
            }
          }]
        }

        citations = llm.send(:extract_citations, response_json)

        expect(citations).to contain_exactly(
          { "url" => "https://example.com/page1", "title" => "Example Page 1" },
          { "url" => "https://example.com/page2", "title" => "Example Page 2" }
        )
      end

      it "removes duplicate citations by URL" do
        response_json = {
          "candidates" => [{
            "content" => {
              "parts" => [{ "text" => "Response text" }],
              "role" => "model"
            },
            "groundingMetadata" => {
              "groundingChunks" => [
                {
                  "web" => {
                    "uri" => "https://example.com/same-url",
                    "title" => "First Title"
                  }
                },
                {
                  "web" => {
                    "uri" => "https://example.com/same-url",
                    "title" => "Second Title"
                  }
                }
              ]
            }
          }]
        }

        citations = llm.send(:extract_citations, response_json)

        expect(citations).to eq([
          { "url" => "https://example.com/same-url", "title" => "First Title" }
        ])
      end
    end

    context "without grounding metadata in response" do
      it "returns empty array when no grounding metadata" do
        response_json = {
          "candidates" => [{
            "content" => {
              "parts" => [{ "text" => "Response without grounding" }],
              "role" => "model"
            }
          }]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end

      it "returns empty array when grounding chunks are empty" do
        response_json = {
          "candidates" => [{
            "content" => {
              "parts" => [{ "text" => "Response" }],
              "role" => "model"
            },
            "groundingMetadata" => {
              "groundingChunks" => []
            }
          }]
        }

        citations = llm.send(:extract_citations, response_json)
        expect(citations).to eq([])
      end
    end
  end

  describe "#extract_response_tool_calls" do
    context "when response has no candidates" do
      let(:response) { { "candidates" => nil } }

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end

    context "when response has empty candidates" do
      let(:response) { { "candidates" => [] } }

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end

    context "when response has only text parts" do
      let(:response) do
        {
          "candidates" => [{
            "content" => {
              "parts" => [{ "text" => "Hello" }],
              "role" => "model"
            }
          }]
        }
      end

      it "returns nil" do
        expect(llm.send(:extract_response_tool_calls, response)).to be_nil
      end
    end

    context "when response has function call parts" do
      let(:response) do
        {
          "candidates" => [{
            "content" => {
              "parts" => [
                { "text" => "I'll help you with that." },
                {
                  "functionCall" => {
                    "name" => "get_weather",
                    "args" => { "location" => "San Francisco" }
                  }
                }
              ],
              "role" => "model"
            }
          }]
        }
      end

      it "extracts function calls correctly" do
        result = llm.send(:extract_response_tool_calls, response)
        expect(result.length).to eq(1)
        expect(result.first["name"]).to eq("get_weather")
        expect(result.first["arguments"]).to eq({ "location" => "San Francisco" })
        expect(result.first["provider_tool_call_id"]).to be_present
      end
    end
  end

  describe "#extract_raw_response" do
    context "when response has no candidates" do
      let(:response) { { "candidates" => nil } }

      it "returns nil" do
        expect(llm.send(:extract_text_response, response)).to be_nil
      end
    end

    context "when response has empty candidates" do
      let(:response) { { "candidates" => [] } }

      it "returns nil" do
        expect(llm.send(:extract_text_response, response)).to be_nil
      end
    end

    context "when response has only function calls" do
      let(:response) do
        {
          "candidates" => [{
            "content" => {
              "parts" => [{
                "functionCall" => {
                  "name" => "get_weather",
                  "args" => { "location" => "San Francisco" }
                }
              }],
              "role" => "model"
            }
          }]
        }
      end

      it "returns nil" do
        expect(llm.send(:extract_text_response, response)).to be_blank
      end
    end

    context "when response has text parts" do
      let(:response) do
        {
          "candidates" => [{
            "content" => {
              "parts" => [
                { "text" => "Hello" },
                { "text" => "World" }
              ],
              "role" => "model"
            }
          }]
        }
      end

      it "extracts and joins text content" do
        result = llm.send(:extract_text_response, response)
        expect(result).to eq("HelloWorld")
      end
    end

    context "when response has mixed content types" do
      let(:response) do
        {
          "candidates" => [{
            "content" => {
              "parts" => [
                { "text" => "Text content" },
                {
                  "functionCall" => {
                    "name" => "some_function",
                    "args" => {}
                  }
                }
              ],
              "role" => "model"
            }
          }]
        }
      end

      it "only extracts text content" do
        result = llm.send(:extract_text_response, response)
        expect(result).to eq("Text content")
      end
    end
  end

  describe "finish reason handling" do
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
    let(:usage) { { "promptTokenCount" => 12, "candidatesTokenCount" => 4, "totalTokenCount" => 16 } }
    let(:text_parts) { [{ "text" => "Here is the first part of" }] }
    let(:tool_call_parts) { [{ "functionCall" => { "name" => "fetch_url", "args" => { "url" => "https://example.com" } } }] }

    before do
      allow(llm).to receive(:connection).and_return(test_connection)
      allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
    end

    def stub_generate_content(body)
      stubs.post(%r{models/.*:generateContent}) do |_env|
        request_count[0] += 1
        [200, { "Content-Type" => "application/json" }, body]
      end
    end

    # The Faraday test adapter does not invoke on_data for a streamed body, so the stub feeds
    # the SSE events to the request's on_data callback itself.
    def stub_stream_generate_content(*events)
      stubs.post(%r{models/.*:streamGenerateContent}) do |env|
        request_count[0] += 1
        sse = events.map { |event| "data: #{event.to_json}\r\n\r\n" }.join
        env.request.on_data.call(sse, sse.bytesize, env)
        [200, { "Content-Type" => "text/event-stream" }, ""]
      end
    end

    def candidate_body(finish_reason, parts: nil, usage_metadata: usage)
      candidate = { "finishReason" => finish_reason }
      candidate["content"] = { "parts" => parts, "role" => "model" } if parts
      { "candidates" => [candidate], "usageMetadata" => usage_metadata }
    end

    def chat
      llm.chat(messages: [{ role: "user", content: "Hello" }])
    end

    context "with a safety or policy finish reason" do
      it "raises RefusalError on the first attempt for a blank response" do
        stub_generate_content(candidate_body("SAFETY"))

        expect { chat }.to raise_error(Raif::Errors::RefusalError, /\(finish reason: SAFETY\)\z/)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.retry_count).to eq(0)
        expect(model_completion.failure_error).to eq("Raif::Errors::RefusalError")
        expect(model_completion.response_finish_reason).to eq("SAFETY")
      end

      it "raises RefusalError rather than completing with partial text" do
        stub_generate_content(candidate_body("PROHIBITED_CONTENT", parts: text_parts))

        expect { chat }.to raise_error(Raif::Errors::RefusalError, /\(finish reason: PROHIBITED_CONTENT\)\z/)

        expect(Raif::ModelCompletion.last).to be_failed
      end

      it "raises RefusalError for a response holding only tool calls" do
        stub_generate_content(candidate_body("SAFETY", parts: tool_call_parts))

        expect { chat }.to raise_error(Raif::Errors::RefusalError)
        expect(Raif::ModelCompletion.last.response_tool_calls).to be_present
      end

      %w[BLOCKLIST SPII ESCALATION PUP_LIMITED_DISABLED].each do |finish_reason|
        it "raises RefusalError for #{finish_reason}" do
          stub_generate_content(candidate_body(finish_reason))

          expect { chat }.to raise_error(Raif::Errors::RefusalError, /\(finish reason: #{finish_reason}\)\z/)
          expect(request_count[0]).to eq(1)
        end
      end
    end

    context "when the prompt is blocked before generation" do
      it "raises RefusalError naming the block reason and leaves the finish reason blank" do
        stub_generate_content({ "promptFeedback" => { "blockReason" => "OTHER" }, "usageMetadata" => { "promptTokenCount" => 12 } })

        expect { chat }.to raise_error(Raif::Errors::RefusalError, /\(prompt blocked: OTHER\)\z/)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.response_finish_reason).to be_nil
        expect(model_completion.prompt_tokens).to eq(12)
      end

      it "keeps each completion's block reason separate on a shared adapter" do
        blocked = Raif::ModelCompletion.new(llm_model_key: "google_gemini_3_8_flash", model_api_name: "gemini-3.8-flash")
        answered = Raif::ModelCompletion.new(llm_model_key: "google_gemini_3_8_flash", model_api_name: "gemini-3.8-flash")

        llm.send(:update_model_completion, blocked, { "promptFeedback" => { "blockReason" => "SAFETY" } })
        llm.send(:update_model_completion, answered, candidate_body("STOP", parts: text_parts))

        expect { llm.send(:ensure_model_completion_present!, answered) }.not_to raise_error
        expect { llm.send(:ensure_model_completion_present!, blocked) }
          .to raise_error(Raif::Errors::RefusalError, /\(prompt blocked: SAFETY\)\z/)
      end

      it "raises RefusalError for a streamed block" do
        stub_stream_generate_content({ "promptFeedback" => { "blockReason" => "OTHER" }, "usageMetadata" => { "promptTokenCount" => 12 } })

        expect { llm.chat(messages: [{ role: "user", content: "Hello" }]) { |*| } }
          .to raise_error(Raif::Errors::RefusalError, /\(prompt blocked: OTHER\)\z/)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.response_finish_reason).to be_nil
      end
    end

    context "with a finish reason a retry will not change" do
      it "raises AbortedResponseError and keeps the partial output" do
        stub_generate_content(candidate_body("RECITATION", parts: text_parts))

        expect { chat }.to raise_error(Raif::Errors::AbortedResponseError, /\(finish reason: RECITATION\)\z/)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.failure_error).to eq("Raif::Errors::AbortedResponseError")
        expect(model_completion.response_finish_reason).to eq("RECITATION")
        expect(model_completion.raw_response).to eq("Here is the first part of")
        expect(model_completion.response_array).to eq(text_parts)
      end

      it "raises AbortedResponseError for a response holding only tool calls" do
        stub_generate_content(candidate_body("TOO_MANY_TOOL_CALLS", parts: tool_call_parts))

        expect { chat }.to raise_error(Raif::Errors::AbortedResponseError)
        expect(Raif::ModelCompletion.last.response_tool_calls).to be_present
      end

      %w[TOO_MANY_TOOL_CALLS MISSING_THOUGHT_SIGNATURE LANGUAGE].each do |finish_reason|
        it "raises AbortedResponseError for a blank #{finish_reason} on the first attempt" do
          stub_generate_content(candidate_body(finish_reason))

          expect { chat }.to raise_error(Raif::Errors::AbortedResponseError, /\(finish reason: #{finish_reason}\)\z/)

          expect(request_count[0]).to eq(1)
          expect(Raif::ModelCompletion.last.retry_count).to eq(0)
        end
      end

      it "keeps the finish reason and thinking tokens of a blank streamed TOO_MANY_TOOL_CALLS" do
        stub_stream_generate_content(
          candidate_body(
            "TOO_MANY_TOOL_CALLS",
            parts: [{ "text" => "" }],
            usage_metadata: { "promptTokenCount" => 30, "thoughtsTokenCount" => 250, "totalTokenCount" => 280 }
          )
        )

        expect { llm.chat(messages: [{ role: "user", content: "Hello" }]) { |*| } }
          .to raise_error(Raif::Errors::AbortedResponseError)

        expect(request_count[0]).to eq(1)
        model_completion = Raif::ModelCompletion.last
        expect(model_completion).to be_failed
        expect(model_completion.retry_count).to eq(0)
        expect(model_completion.response_finish_reason).to eq("TOO_MANY_TOOL_CALLS")
        expect(model_completion.prompt_tokens).to eq(30)
        expect(model_completion.completion_tokens).to eq(250)
      end
    end

    context "when a stream ends in a refusal after partial text" do
      before do
        allow(Raif.config).to receive(:streaming_update_chunk_size_threshold).and_return(5)
      end

      it "passes the partial deltas to the block before raising RefusalError" do
        stub_stream_generate_content(
          { "candidates" => [{ "content" => { "parts" => [{ "text" => "Here is the first part of" }], "role" => "model" } }] },
          candidate_body("SAFETY", parts: [{ "text" => "" }])
        )
        deltas = []

        expect do
          llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_model_completion, delta, _event| deltas << delta }
        end.to raise_error(Raif::Errors::RefusalError)

        expect(deltas).to eq(["Here is the first part of"])
        expect(Raif::ModelCompletion.last.raw_response).to eq("Here is the first part of")
      end
    end

    context "with finish reasons that are unchanged" do
      it "retries a blank OTHER as a blank response" do
        stub_generate_content(candidate_body("OTHER"))

        expect { chat }.to raise_error(Raif::Errors::BlankResponseError, /\(finish reason: OTHER\)\z/)
        expect(request_count[0]).to eq(3)
      end

      it "completes partial text with OTHER" do
        stub_generate_content(candidate_body("OTHER", parts: text_parts))

        model_completion = chat

        expect(model_completion).to be_completed
        expect(model_completion.raw_response).to eq("Here is the first part of")
        expect(model_completion.response_finish_reason).to eq("OTHER")
      end

      it "retries a blank MALFORMED_FUNCTION_CALL as a blank response" do
        stub_generate_content(candidate_body("MALFORMED_FUNCTION_CALL"))

        expect { chat }.to raise_error(Raif::Errors::BlankResponseError)
        expect(request_count[0]).to eq(3)
      end
    end
  end

  describe "#derive_completion_tokens" do
    it "counts thinking tokens when Google reports no visible output tokens" do
      response_json = { "usageMetadata" => { "promptTokenCount" => 30, "thoughtsTokenCount" => 250 } }

      expect(llm.send(:derive_completion_tokens, response_json)).to eq(250)
    end

    it "returns nil when Google reports neither count" do
      expect(llm.send(:derive_completion_tokens, { "usageMetadata" => { "promptTokenCount" => 30 } })).to be_nil
    end
  end
end
