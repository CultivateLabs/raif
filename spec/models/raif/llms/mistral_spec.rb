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
    keys = %i[mistral_large_4 mistral_small_4 mistral_ministral_3_14b mistral_ministral_3_8b mistral_ministral_3_3b]

    keys.each do |key|
      expect(Raif.llm(key)).to be_a(described_class)
    end
  end

  it "has no batch support" do
    expect(llm.supports_batch_inference?).to eq(false)
    expect(llm).not_to respond_to(:submit_batch!)
  end

  describe "#chat" do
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
      end
    end
  end

  describe "#build_request_parameters" do
    let(:params) { llm.send(:build_request_parameters, model_completion) }

    context "with a system prompt" do
      let(:model_completion) { build_completion(system_prompt: "You are a helpful assistant.", temperature: 0.5) }

      it "sends the base Responses parameters" do
        expect(params[:model]).to eq("mistral-large-4-0")
        expect(params[:input]).to eq([{ "role" => "user", "content" => "Hello" }])
        expect(params[:instructions]).to eq("You are a helpful assistant.")
        expect(params[:temperature]).to eq(0.5)
        expect(params[:store]).to eq(false)
        expect(params).not_to have_key(:stream)
        expect(params).not_to have_key(:include)
        expect(params).not_to have_key(:reasoning)
      end

      it "sends the default temperature when the completion has none" do
        model_completion.temperature = nil

        expect(params[:temperature]).to eq(llm.default_temperature)
      end

      it "sends max_output_tokens when the completion sets a cap" do
        model_completion.max_completion_tokens = 321

        expect(params[:max_output_tokens]).to eq(321)
      end

      it "always sends store: false, whatever the OpenAI store setting is" do
        model_completion.open_ai_store_responses = true

        expect(params[:store]).to eq(false)
      end
    end

    context "with a JSON response format and no schema" do
      let(:model_completion) { build_completion(system_prompt: "Reply in JSON", response_format: "json") }

      it "sends the system prompt unchanged and asks for a JSON object" do
        expect(params[:instructions]).to eq("Reply in JSON")
        expect(params[:text]).to eq({ format: { type: "json_object" } })
      end
    end

    context "with a json_response_schema" do
      let(:model_completion) do
        build_completion(response_format: "json", source: Raif::TestJsonTask.new(creator: FB.build(:raif_test_user)))
      end

      it "sends a strict json_schema text format" do
        expect(params[:text]).to eq({
          format: {
            type: "json_schema",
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

      it "sends Responses function tools and no include" do
        expect(params[:tools].map { |tool| tool[:type] }).to eq(%w[function function])
        expect(params[:tools].map { |tool| tool[:name] }).to eq(%w[wikipedia_search agent_final_answer])
        expect(params).not_to have_key(:include)
        expect(params).not_to have_key(:tool_choice)
      end

      it "forces a tool and disables parallel tool calls" do
        model_completion.tool_choice = "Raif::ModelTools::AgentFinalAnswer"

        expect(params[:tool_choice]).to eq({ "type" => "function", "name" => "agent_final_answer" })
        expect(params[:parallel_tool_calls]).to eq(false)
      end

      it "requires a tool call" do
        model_completion.tool_choice = "required"

        expect(params[:tool_choice]).to eq("required")
        expect(params[:parallel_tool_calls]).to eq(false)
      end
    end

    context "with a provider-managed tool" do
      let(:model_completion) { build_completion(available_model_tools: [Raif::ModelTools::ProviderManaged::WebSearch]) }

      it "raises because no Mistral model declares provider-managed tools" do
        expect { params }.to raise_error(Raif::Errors::UnsupportedFeatureError)
      end
    end

    context "with a reasoning effort" do
      it "sends reasoning.effort as the last parameter" do
        model_completion = build_completion
        model_completion.reasoning_effort = "low"
        params = llm.send(:build_request_parameters, model_completion)

        expect(params[:reasoning]).to eq({ effort: "low" })
        expect(params.keys.last).to eq(:reasoning)
      end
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
    let(:model_completion) { build_completion }

    let(:response_json) do
      {
        "id" => "resp_123",
        "status" => "completed",
        "output" => [
          { "type" => "reasoning", "id" => "rs_1", "summary" => [], "content" => [{ "type" => "reasoning_text", "text" => "Thinking" }] },
          { "type" => "message", "content" => [{ "type" => "output_text", "text" => "Hi there", "annotations" => [] }] },
          { "type" => "function_call", "call_id" => "call_1", "name" => "wikipedia_search", "arguments" => "{\"query\":\"Paris\"}" }
        ],
        "usage" => { "input_tokens" => 12, "output_tokens" => 30, "total_tokens" => 42, "input_tokens_details" => { "cached_tokens" => 4 } }
      }
    end

    it "records the text, tool calls and usage" do
      llm.send(:update_model_completion, model_completion, response_json)

      expect(model_completion.raw_response).to eq("Hi there")
      expect(model_completion.response_finish_reason).to eq("completed")
      expect(model_completion.prompt_tokens).to eq(12)
      expect(model_completion.completion_tokens).to eq(30)
      expect(model_completion.total_tokens).to eq(42)
      expect(model_completion.cache_read_input_tokens).to eq(4)
    end

    it "drops plaintext reasoning from the tool call it preceded" do
      llm.send(:update_model_completion, model_completion, response_json)

      expect(model_completion.response_tool_calls).to eq([
        { "provider_tool_call_id" => "call_1", "name" => "wikipedia_search", "arguments" => { "query" => "Paris" } }
      ])
    end

    it "records the incomplete reason as the finish reason" do
      response_json["status"] = "incomplete"
      response_json["incomplete_details"] = { "reason" => "max_output_tokens" }

      llm.send(:update_model_completion, model_completion, response_json)

      expect(model_completion.response_finish_reason).to eq("max_output_tokens")
      expect(model_completion).to be_truncated
    end
  end
end
