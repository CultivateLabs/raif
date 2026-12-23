# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Llm, type: :model do
  describe "#supports_parallel_tool_calls?" do
    it "is true by default" do
      llm = Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api")
      expect(llm.supports_parallel_tool_calls?).to be(true)
    end
  end

  describe "#supports_long_decode?" do
    it "reports long decode support only for the Google Gemini 4 and Helium entries" do
      keys = Raif.available_llm_keys.select { |key| Raif.llm(key).supports_long_decode? }

      expect(keys.sort).to eq(
        %i[google_gemini_4_carbon google_gemini_4_hydrogen google_gemini_4_neon google_gemini_helium]
      )
    end
  end

  describe "tool choice capabilities" do
    let(:llm){ described_class.new(key: :custom, api_name: "custom-model", display_name: "Custom Model") }
    let(:tools){ [Raif::ModelTools::WikipediaSearch] }

    it "preserves tool-choice support for manually registered models with no settings" do
      expect(llm.supports_forced_tool_choice?).to be(true)
      expect(llm.supports_required_tool_choice?).to be(true)
      expect(llm.supports_faithful_required_tool_choice?(tools)).to be(true)
      expect(llm.supports_faithful_required_tool_choice?([])).to be(false)
    end

    it "allows requiring any tool independently of forcing a specific tool" do
      llm.provider_settings[:supports_forced_tool_choice] = false
      expect(llm.supports_forced_tool_choice?).to be(false)
      expect(llm.supports_faithful_required_tool_choice?(tools)).to be(true)
      expect { llm.validate_tool_choice_support!(:forced) }
        .to raise_error(Raif::Errors::UnsupportedFeatureError, "Custom Model does not support forced tool choice.")
      expect { llm.validate_tool_choice_support!(:required) }.not_to raise_error
    end

    it "allows forcing a specific tool independently of requiring any tool" do
      llm.provider_settings[:supports_required_tool_choice] = false
      expect(llm.supports_forced_tool_choice?).to be(true)
      expect(llm.supports_faithful_required_tool_choice?(tools)).to be(false)
      expect { llm.validate_tool_choice_support!(:required) }
        .to raise_error(Raif::Errors::UnsupportedFeatureError, "Custom Model does not support required tool choice.")
    end

    it "disables both choices when native tool use is unavailable" do
      llm.supports_native_tool_use = false
      expect(llm.supports_forced_tool_choice?).to be(false)
      expect(llm.supports_required_tool_choice?).to be(false)
    end
  end

  describe "deprecation" do
    let(:llm) do
      Raif::Llms::TestLlm.new(
        key: :raif_test_llm, api_name: "raif-test-llm",
        deprecated: true, retirement_date: Date.new(2026, 12, 1),
        replacement_key: :anthropic_claude_5_sonnet
      )
    end

    it "builds the full message with a replacement" do
      expect(llm.deprecation_message).to eq(
        "Raif model :raif_test_llm is deprecated and will be removed after 2026-12-01. Use :anthropic_claude_5_sonnet instead."
      )
    end

    it "appends the migration note after the replacement when both are set" do
      llm = Raif::Llms::TestLlm.new(
        key: :raif_test_llm, api_name: "raif-test-llm",
        deprecated: true, retirement_date: Date.new(2026, 12, 1),
        replacement_key: :anthropic_claude_5_sonnet,
        migration_note: "Use the Responses key for tool calls."
      )
      expect(llm.deprecation_message).to eq(
        "Raif model :raif_test_llm is deprecated and will be removed after 2026-12-01. " \
          "Use :anthropic_claude_5_sonnet instead. Use the Responses key for tool calls."
      )
    end

    it "uses the migration note when there is no replacement" do
      llm = Raif::Llms::TestLlm.new(
        key: :raif_test_llm, api_name: "raif-test-llm",
        deprecated: true, retirement_date: Date.new(2026, 12, 1),
        migration_note: "No direct replacement."
      )
      expect(llm.deprecation_message).to eq(
        "Raif model :raif_test_llm is deprecated and will be removed after 2026-12-01. No direct replacement."
      )
    end

    it "warns once per process per key when instantiated through Raif.llm" do
      Raif.register_llm(Raif::Llms::TestLlm, key: :deprecated_test_llm, api_name: "dep-test",
        deprecated: true, retirement_date: Date.new(2026, 12, 1))
      Raif.reset_deprecation_warnings!
      expect(Raif.logger).to receive(:warn).with(/deprecated_test_llm is deprecated/).once
      2.times { Raif.llm(:deprecated_test_llm) }
    ensure
      Raif.llm_registry.delete(:deprecated_test_llm)
    end

    it "does not warn for active models" do
      Raif.reset_deprecation_warnings!
      expect(Raif.logger).not_to receive(:warn)
      Raif.llm(:raif_test_llm)
    end
  end

  describe "OpenAI reasoning effort levels" do
    it "declares OpenAI reasoning effort levels per endpoint" do
      expect(Raif.llm(:open_ai_gpt_6_sol).reasoning_effort_levels).to eq(%i[none low medium high xhigh])
      expect(Raif.llm(:open_ai_responses_gpt_6_sol).reasoning_effort_levels).to eq(%i[none low medium high xhigh max])
      expect(Raif.llm(:open_ai_responses_gpt_6_astra).reasoning_effort_levels).to eq(%i[low medium high xhigh max])
      expect(Raif.llm(:open_ai_gpt_6_3_astra).reasoning_effort_levels).to eq(%i[low medium high xhigh])
      expect(Raif.llm(:open_ai_responses_gpt_6_3_astra).reasoning_effort_levels).to eq(%i[low medium high xhigh max])
      expect(Raif.llm(:open_ai_responses_gpt_5_5_pro).reasoning_effort_levels).to eq(%i[medium high xhigh])
      expect(Raif.llm(:open_ai_gpt_4o).reasoning_effort_levels).to eq([])
    end

    it "raises for a level the OpenAI model does not accept" do
      expect { Raif.llm(:open_ai_gpt_5_5).chat(message: "hi", reasoning_effort: :low) }.to raise_error(ArgumentError, /does not accept/)
      expect { Raif.llm(:open_ai_responses_gpt_5_5).chat(message: "hi", reasoning_effort: :max) }.to raise_error(ArgumentError, /does not accept/)
      expect { Raif.llm(:open_ai_gpt_6_astra).chat(message: "hi", reasoning_effort: :none) }.to raise_error(ArgumentError)
      expect { Raif.llm(:open_ai_gpt_6_sol).chat(message: "hi", reasoning_effort: :max) }.to raise_error(ArgumentError, /does not accept/)
    end
  end

  describe ".llm" do
    it "accepts a String key as well as a Symbol" do
      expect(Raif.llm("raif_test_llm").key).to eq(:raif_test_llm)
      expect(Raif.llm(:raif_test_llm).key).to eq(:raif_test_llm)
    end

    it "finds a model registered with a String key via String or Symbol lookup" do
      Raif.register_llm(Raif::Llms::TestLlm, key: "raif_string_key_test_llm", api_name: "raif-string-key-test-llm")

      expect(Raif.llm("raif_string_key_test_llm").key).to eq(:raif_string_key_test_llm)
      expect(Raif.llm(:raif_string_key_test_llm).key).to eq(:raif_string_key_test_llm)
    ensure
      Raif.llm_registry.delete(:raif_string_key_test_llm)
      Raif.llm_registry.delete("raif_string_key_test_llm")
    end
  end

  describe "#chat" do
    let(:messages) { [{ role: "user", content: "Hello" }] }
    let(:system_prompt) { "You are a helpful assistant." }

    let(:test_llm) do
      Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api")
    end

    context "when llm_api_requests_enabled is false" do
      before do
        allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(false)
      end

      it "does not create a ModelCompletion" do
        expect(Raif::ModelCompletion).to_not receive(:new)
        result = test_llm.chat(messages: messages)
        expect(result).to be_nil
      end
    end

    context "when model_completion_authorizer is configured" do
      before do
        stub_raif_llm(test_llm) do |_messages|
          "Test response"
        end
      end

      it "raises the authorizer's error and does not create a ModelCompletion" do
        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(**) { raise "Usage limit exceeded" })

        expect do
          expect { test_llm.chat(messages: messages) }.to raise_error("Usage limit exceeded")
        end.to_not change(Raif::ModelCompletion, :count)
      end

      it "tags the raised error with ModelCompletionAuthorizationError so wrapped flows can re-raise it" do
        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(**) { raise "Usage limit exceeded" })

        expect { test_llm.chat(messages: messages) }.to raise_error do |error|
          expect(error).to be_a(Raif::Errors::ModelCompletionAuthorizationError)
          expect(error.message).to eq("Usage limit exceeded")
        end
      end

      it "receives the llm and source" do
        received_args = nil
        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(llm:, source:) { received_args = { llm: llm, source: source } })

        user = FB.create(:raif_test_user)
        test_llm.chat(messages: messages, source: user)

        expect(received_args[:llm]).to eq(test_llm)
        expect(received_args[:source]).to eq(user)
      end

      it "does not block the request when the authorizer returns a falsey value" do
        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(**) { false })

        result = test_llm.chat(messages: messages)
        expect(result).to be_a(Raif::ModelCompletion)
        expect(result).to be_persisted
      end

      it "runs even when llm_api_requests_enabled is false" do
        allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(false)
        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(**) { raise "Usage limit exceeded" })

        expect { test_llm.chat(messages: messages) }.to raise_error("Usage limit exceeded")
      end
    end

    context "when llm_api_requests_enabled is true" do
      before do
        allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)

        stub_raif_llm(test_llm) do |messages|
          "This is a test response for: #{messages[0]["content"][0]["text"]}"
        end
      end

      it "creates a ModelCompletion" do
        result = test_llm.chat(messages: messages, system_prompt: system_prompt)

        expect(result).to be_a(Raif::ModelCompletion)
        expect(result).to be_persisted
        expect(result.llm_model_key).to eq("raif_test_llm")
        expect(result.response_format).to eq("text")
        expect(result.raw_response).to eq("This is a test response for: Hello")
        expect(result.source).to eq(nil)
        expect(result.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
        expect(result.system_prompt).to eq("You are a helpful assistant.")
        expect(result.completion_tokens).to be_present
        expect(result.prompt_tokens).to be_present
        expect(result.total_tokens).to be_present
      end

      it "defers to Raif.config for the provider data retention settings" do
        result = test_llm.chat(messages: messages, system_prompt: system_prompt)

        expect(result.open_ai_store_responses).to be(false)
        expect(result.open_router_data_collection).to eq("deny")
        expect(result.open_router_zdr).to be(false)
      end

      it "accepts a per-call override of the provider data retention settings" do
        result = test_llm.chat(
          messages: messages,
          system_prompt: system_prompt,
          open_ai_store_responses: true,
          open_router_data_collection: "allow",
          open_router_zdr: true
        )

        expect(result.open_ai_store_responses).to be(true)
        expect(result.open_router_data_collection).to eq("allow")
        expect(result.open_router_zdr).to be(true)
      end

      it "sets the source if provided" do
        user = FB.create(:raif_test_user)
        result = test_llm.chat(messages: messages, system_prompt: system_prompt, source: user)

        expect(result).to be_a(Raif::ModelCompletion)
        expect(result).to be_persisted
        expect(result.llm_model_key).to eq("raif_test_llm")
        expect(result.response_format).to eq("text")
        expect(result.raw_response).to eq("This is a test response for: Hello")
        expect(result.source).to eq(user)
        expect(result.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
        expect(result.system_prompt).to eq("You are a helpful assistant.")
        expect(result.completion_tokens).to be_present
        expect(result.prompt_tokens).to be_present
        expect(result.total_tokens).to be_present
      end

      it "persists the model completion even if the LLM API request fails" do
        allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([])
        allow(test_llm).to receive(:perform_model_completion!).and_raise(Faraday::ConnectionFailed.new("Connection failed"))

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(Faraday::ConnectionFailed).and change(Raif::ModelCompletion, :count).by(1)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
        expect(mc.raw_response).to eq(nil)
        expect(mc.retry_count).to eq(0)
      end

      it "records failure when Faraday::Error occurs" do
        allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([])
        allow(test_llm).to receive(:perform_model_completion!).and_raise(Faraday::ConnectionFailed.new("Connection failed"))

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(Faraday::ConnectionFailed)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.failed?).to be true
        expect(mc.failure_error).to eq("Faraday::ConnectionFailed")
        expect(mc.failure_reason).to eq("Connection failed")
      end

      it "persists upstream HTTP status and response body when a Faraday::Error carries a response" do
        allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([])
        body = '{"error":{"message":"input tokens exceed maximum","type":"invalid_request_error"}}'
        faraday_error = Faraday::BadRequestError.new(
          "the server responded with status 400",
          { status: 400, headers: {}, body: body }
        )
        allow(test_llm).to receive(:perform_model_completion!).and_raise(faraday_error)

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(Faraday::BadRequestError)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.failed?).to be true
        expect(mc.failure_response_status).to eq(400)
        expect(mc.failure_response_body).to eq(body)
      end

      it "records failure when StandardError occurs" do
        allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([])
        allow(test_llm).to receive(:perform_model_completion!).and_raise(StandardError.new("Unexpected error"))

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(StandardError)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.failed?).to be true
        expect(mc.failure_error).to eq("StandardError")
        expect(mc.failure_reason).to eq("Unexpected error")
      end

      it "does not record failure on success" do
        result = test_llm.chat(messages: messages, system_prompt: system_prompt)

        expect(result.failed?).to be false
        expect(result.failure_error).to be_nil
        expect(result.failure_reason).to be_nil
      end

      it "marks completion as started" do
        result = test_llm.chat(messages: messages, system_prompt: system_prompt)

        expect(result.started?).to be true
        expect(result.started_at).to be_present
      end

      it "marks completion as completed on success" do
        result = test_llm.chat(messages: messages, system_prompt: system_prompt)

        expect(result.completed?).to be true
        expect(result.completed_at).to be_present
      end

      it "does not mark completion as completed on failure" do
        allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([])
        allow(test_llm).to receive(:perform_model_completion!).and_raise(StandardError.new("Unexpected error"))

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(StandardError)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.completed?).to be false
        expect(mc.completed_at).to be_nil
      end

      it "records failure when the model returns no text and no tool calls" do
        allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)

        allow(test_llm).to receive(:perform_model_completion!) do |model_completion|
          model_completion.response_array = [{ "text" => "" }]
          model_completion.prompt_tokens = 100
          model_completion.completion_tokens = 0
          model_completion.total_tokens = 100
          model_completion.save!
        end

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(Raif::Errors::BlankResponseError)

        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.failed?).to be true
        expect(mc.completed?).to be false
        expect(mc.failure_error).to eq("Raif::Errors::BlankResponseError")
        expect(mc.failure_reason).to eq("Model completion #{mc.id} returned no text response and no tool calls (finish reason: none)")
        expect(mc.response_array).to eq([{ "text" => "" }])
      end

      it "fails without retrying when the model reaches the output limit before producing a response" do
        allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)

        allow(test_llm).to receive(:perform_model_completion!) do |model_completion|
          model_completion.response_array = [{ "reasoning_content" => "..." }]
          model_completion.response_finish_reason = "max_tokens"
          model_completion.completion_tokens = 100
          model_completion.save!
        end

        expect do
          test_llm.chat(messages: messages, system_prompt: system_prompt)
        end.to raise_error(Raif::Errors::TruncatedResponseError)

        expect(test_llm).to have_received(:perform_model_completion!).once
        mc = Raif::ModelCompletion.newest_first.first
        expect(mc.failed?).to be true
        expect(mc.retry_count).to eq(0)
        expect(mc.failure_error).to eq("Raif::Errors::TruncatedResponseError")
        expect(mc.failure_reason).to eq(
          "Model completion #{mc.id} reached its output limit before producing a response (finish reason: max_tokens)"
        )
      end
    end

    context "with tool_choice: :required" do
      before do
        allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)

        stub_raif_llm(test_llm) do |_messages|
          "This is a test response"
        end
      end

      it "raises an error when no available model tools are provided" do
        expect do
          test_llm.chat(messages: messages, tool_choice: :required)
        end.to raise_error(ArgumentError, /tool_choice: :required requires at least one available model tool/)
      end

      it "accepts the symbol :required with tools present" do
        result = test_llm.chat(
          messages: messages,
          tool_choice: :required,
          available_model_tools: [Raif::ModelTools::WikipediaSearch]
        )

        expect(result).to be_a(Raif::ModelCompletion)
        expect(result.tool_choice).to eq("required")
      end

      it "accepts the string 'required' with tools present" do
        result = test_llm.chat(
          messages: messages,
          tool_choice: "required",
          available_model_tools: [Raif::ModelTools::WikipediaSearch]
        )

        expect(result).to be_a(Raif::ModelCompletion)
        expect(result.tool_choice).to eq("required")
      end

      it "raises an error when string 'required' is passed without tools" do
        expect do
          test_llm.chat(messages: messages, tool_choice: "required")
        end.to raise_error(ArgumentError, /tool_choice: :required requires at least one available model tool/)
      end
    end

    context "with available model tools on an LLM without native tool use" do
      before do
        allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)

        stub_raif_llm(test_llm) do |_messages|
          "This is a test response"
        end
      end

      it "warns that the tools are not sent" do
        allow(test_llm).to receive(:supports_native_tool_use?).and_return(false)
        allow(Raif.logger).to receive(:warn)

        test_llm.chat(messages: messages, available_model_tools: [Raif::ModelTools::WikipediaSearch])

        expect(Raif.logger).to have_received(:warn).with(
          "Raif::Llm - #{test_llm.key} does not support native tool use, so these tools are not sent: " \
            "Raif::ModelTools::WikipediaSearch"
        )
      end

      it "does not warn when the LLM supports native tool use" do
        allow(test_llm).to receive(:supports_native_tool_use?).and_return(true)
        allow(Raif.logger).to receive(:warn)

        test_llm.chat(messages: messages, available_model_tools: [Raif::ModelTools::WikipediaSearch])

        expect(Raif.logger).not_to have_received(:warn).with(/does not support native tool use/)
      end
    end

    context "with invalid response_format" do
      it "raises an error when response_format is not a symbol" do
        expect do
          test_llm.chat(messages: messages, response_format: "text")
        end.to raise_error(ArgumentError, /Invalid response format/)
      end

      it "raises an error when response_format is not valid" do
        expect do
          test_llm.chat(messages: messages, response_format: :invalid)
        end.to raise_error(ArgumentError, /Invalid response format/)
      end
    end
  end

  describe "retry functionality" do
    let(:messages) { [{ role: "user", content: "Hello" }] }
    let(:retry_exception) { Faraday::ConnectionFailed.new("Connection failed") }
    let(:non_retry_exception) { StandardError.new("Standard error") }

    let(:retriable_llm_class) do
      Class.new(Raif::Llm) do
        def initialize(failures_before_success: 0, exception_to_raise: nil, **args)
          @failures_before_success = failures_before_success
          @exception_to_raise = exception_to_raise
          @attempts = 0
          super(**args)
        end

        def perform_model_completion!(model_completion)
          @attempts += 1

          if @attempts <= @failures_before_success
            raise @exception_to_raise
          end

          model_completion.raw_response = "Success after #{@attempts} attempts"
          model_completion.completion_tokens = 100
          model_completion.prompt_tokens = 100
          model_completion.total_tokens = 200
          model_completion.save!

          model_completion
        end
      end
    end

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
      allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_return([Faraday::ConnectionFailed])

      # Register a test LLM in the registry for validation
      Raif.register_llm(retriable_llm_class, {
        key: :test_retry_llm,
        api_name: "test_retry_api"
      })
    end

    after do
      Raif.llm_registry.delete(:test_retry_llm)
    end

    context "when exceptions are retriable" do
      it "retries the specified number of times and succeeds" do
        llm = retriable_llm_class.new(
          failures_before_success: 2,
          exception_to_raise: retry_exception,
          key: :test_retry_llm,
          api_name: "test_retry_api"
        )

        result = llm.chat(messages: messages)

        expect(result).to be_a(Raif::ModelCompletion)
        expect(result.raw_response).to eq("Success after 3 attempts")
        expect(result.retry_count).to eq(2)
        expect(result).to be_persisted
      end

      it "retries the specified number of times and fails if max retries exceeded" do
        llm = retriable_llm_class.new(
          failures_before_success: 3, # more than max retries (2) so that this fails before succeeding
          exception_to_raise: retry_exception,
          key: :test_retry_llm,
          api_name: "test_retry_api"
        )

        expect(Raif::ModelCompletion.count).to eq(0)
        expect do
          llm.chat(messages: messages)
        end.to raise_error(Faraday::ConnectionFailed)

        expect(Raif::ModelCompletion.count).to eq(1)
        mc = Raif::ModelCompletion.last
        expect(mc.messages).to eq([{ "role" => "user", "content" => [{ "text" => "Hello", "type" => "text" }] }])
        expect(mc.raw_response).to eq(nil)
        expect(mc.retry_count).to eq(2)
      end

      it "records failure after retries exhausted" do
        llm = retriable_llm_class.new(
          failures_before_success: 3, # more than max retries (2) so that this fails before succeeding
          exception_to_raise: retry_exception,
          key: :test_retry_llm,
          api_name: "test_retry_api"
        )

        expect do
          llm.chat(messages: messages)
        end.to raise_error(Faraday::ConnectionFailed)

        mc = Raif::ModelCompletion.last
        expect(mc.failed?).to be true
        expect(mc.failure_error).to eq("Faraday::ConnectionFailed")
        expect(mc.failure_reason).to eq("Connection failed")
      end
    end

    context "when exceptions are not retriable" do
      it "does not retry for non-retriable exceptions" do
        llm = retriable_llm_class.new(
          failures_before_success: 1,
          exception_to_raise: non_retry_exception,
          key: :test_retry_llm,
          api_name: "test_retry_api"
        )

        expect do
          llm.chat(messages: messages)
        end.to raise_error(StandardError)
      end
    end

    context "when Raif.config.llm_request_max_retries is 0" do
      before do
        allow(Raif.config).to receive(:llm_request_max_retries).and_return(0)
      end

      it "does not retry" do
        llm = retriable_llm_class.new(
          failures_before_success: 1,
          exception_to_raise: retry_exception,
          key: :test_retry_llm,
          api_name: "test_retry_api"
        )

        expect do
          llm.chat(messages: messages)
        end.to raise_error(Faraday::ConnectionFailed)
      end
    end
  end

  describe "non-retriable finish reasons" do
    let(:halting_llm_class) do
      Class.new(Raif::Llm) do
        attr_reader :attempts

        def perform_model_completion!(model_completion)
          @attempts = @attempts.to_i + 1
          model_completion.update!(raw_response: "Partial answer", response_finish_reason: "HALTED")
          model_completion
        end

      private

        def non_retriable_finish_reasons
          ["HALTED"]
        end
      end
    end

    let(:llm) { halting_llm_class.new(key: :test_halting_llm, api_name: "test_halting_api") }

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      allow(Raif.config).to receive(:llm_request_max_retries).and_return(2)
      allow(Raif.config).to receive(:llm_request_retriable_exceptions).and_call_original
      Raif.register_llm(halting_llm_class, { key: :test_halting_llm, api_name: "test_halting_api" })
    end

    after do
      Raif.llm_registry.delete(:test_halting_llm)
    end

    it "raises AbortedResponseError without retrying, even when the response has text" do
      expect do
        llm.chat(messages: [{ role: "user", content: "Hello" }])
      end.to raise_error(Raif::Errors::AbortedResponseError, /\(finish reason: HALTED\)\z/)

      expect(llm.attempts).to eq(1)
      model_completion = Raif::ModelCompletion.last
      expect(model_completion).to be_failed
      expect(model_completion.raw_response).to eq("Partial answer")
    end

    it "is not a default retriable exception" do
      expect(Raif::Configuration.new.llm_request_retriable_exceptions).not_to include(Raif::Errors::AbortedResponseError)
    end
  end

  describe "#retriable_exceptions" do
    it "returns the configured retriable exceptions by default" do
      llm = Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api")
      expect(llm.send(:retriable_exceptions)).to eq(Raif.config.llm_request_retriable_exceptions)
    end
  end

  it "names every built in LLM from its manifest display_name" do
    Raif.default_llms.values.flatten.each do |llm_config|
      llm = Raif.llm(llm_config[:key])
      expect(llm.name).to eq(llm_config[:display_name])
      expect(llm.name).to_not include("Translation missing")
    end
  end

  describe "#name" do
    context "when a host app provides an I18n translation" do
      it "prefers the translation over display_name" do
        llm = Raif::Llms::TestLlm.new(
          key: :open_ai_gpt_4o,
          api_name: "gpt-4o",
          display_name: "Custom Display Name"
        )

        I18n.with_locale(:en) do
          I18n.backend.store_translations(:en, raif: { model_names: { open_ai_gpt_4o: "Host App Name" } })
          expect(llm.name).to eq("Host App Name")
        ensure
          I18n.backend.reload!
        end
      end
    end

    context "when I18n translation does not exist" do
      it "falls back to display_name when provided" do
        llm = Raif::Llms::TestLlm.new(
          key: :custom_model_key,
          api_name: "custom-model",
          display_name: "My Custom Model"
        )

        expect(llm.name).to eq("My Custom Model")
      end

      it "falls back to humanized key when display_name is not provided" do
        llm = Raif::Llms::TestLlm.new(
          key: :my_custom_model,
          api_name: "custom-model"
        )

        expect(llm.name).to eq("My custom model")
      end
    end
  end

  describe ".streaming_supported_for_key?" do
    it "returns false for model keys matching any configured regex" do
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([/\Abedrock_gpt_oss_/])
      expect(described_class.streaming_supported_for_key?(:bedrock_gpt_oss_120b)).to eq(false)
      expect(described_class.streaming_supported_for_key?("bedrock_gpt_oss_20b")).to eq(false)
    end

    it "returns false for model keys matching a configured String or Symbol entry" do
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([:some_model, "another_model"])
      expect(described_class.streaming_supported_for_key?(:some_model)).to eq(false)
      expect(described_class.streaming_supported_for_key?("another_model")).to eq(false)
    end

    it "returns true for model keys that do not match any configured entry" do
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([/\Abedrock_gpt_oss_/])
      expect(described_class.streaming_supported_for_key?(:open_ai_gpt_4o)).to eq(true)
      expect(described_class.streaming_supported_for_key?("anthropic_claude_sonnet_4")).to eq(true)
    end

    it "returns true for every model key when the config list is empty" do
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([])
      expect(described_class.streaming_supported_for_key?(:bedrock_gpt_oss_120b)).to eq(true)
    end
  end

  describe "reasoning effort levels" do
    it "defaults to no levels, so the model accepts none" do
      llm = described_class.new(key: :custom, api_name: "custom-model")
      expect(llm.reasoning_effort_levels).to eq([])
      expect(llm.accepts_reasoning_effort?(:low)).to be(false)
    end

    it "reads and normalizes the levels from capabilities" do
      llm = Raif::Llms::Google.new(key: :custom, api_name: "custom-model", capabilities: { reasoning_effort_levels: ["low", :high] })
      expect(llm.reasoning_effort_levels).to eq([:low, :high])
      expect(llm.accepts_reasoning_effort?("low")).to be(true)
      expect(llm.accepts_reasoning_effort?(:medium)).to be(false)
      expect(llm.accepts_reasoning_effort?(nil)).to be(false)
    end

    it "carries the Gemini 4 and Helium levels from the manifest" do
      expect(Raif.llm(:google_gemini_4_carbon).reasoning_effort_levels).to eq([:low, :medium, :high])
      expect(Raif.llm(:google_gemini_4_neon).reasoning_effort_levels).to eq([:low, :medium, :high, :xhigh])
      expect(Raif.llm(:google_gemini_4_hydrogen).reasoning_effort_levels).to eq([:low, :medium, :high, :xhigh])
      expect(Raif.llm(:google_gemini_helium).reasoning_effort_levels).to eq([:minimal, :low, :medium, :high, :xhigh])
    end

    it "is supported only by adapters that send a level" do
      expect(described_class.supports_reasoning_effort?).to be(false)
      expect(Raif::Llms::Anthropic.supports_reasoning_effort?).to be(false)
      expect(Raif::Llms::Google.supports_reasoning_effort?).to be(true)
      expect(Raif::Llms::OpenAiCompletions.supports_reasoning_effort?).to be(true)
      expect(Raif::Llms::OpenAiResponses.supports_reasoning_effort?).to be(true)
      expect(Raif::Llms::OpenAiBase.supports_reasoning_effort?).to be(false)
    end

    it "is invalid on a host subclass of Raif::Llms::OpenAiBase, which inherits no request builder that sends a level" do
      stub_const("HostOpenAiAdapter", Class.new(Raif::Llms::OpenAiBase))
      llm = HostOpenAiAdapter.new(key: :custom, api_name: "custom-model", capabilities: { reasoning_effort_levels: [:low] })
      expect(llm).not_to be_valid
      expect(llm.errors.full_messages.join).to include("does not send a reasoning effort")
    end

    it "is invalid when an adapter that would drop the level declares one" do
      llm = Raif::Llms::Anthropic.new(key: :custom, api_name: "custom-model", capabilities: { reasoning_effort_levels: [:low] })
      expect(llm).not_to be_valid
      expect(llm.errors.full_messages.join).to include("does not send a reasoning effort")
    end

    it "is invalid with an unknown level" do
      llm = Raif::Llms::Google.new(key: :custom, api_name: "custom-model", capabilities: { reasoning_effort_levels: [:extreme] })
      expect(llm).not_to be_valid
      expect(llm.errors.full_messages.join).to include("extreme")
    end

    it "makes Raif.register_llm raise for a custom registration whose adapter would drop the level" do
      expect do
        Raif.register_llm(
          Raif::Llms::Anthropic,
          key: :custom_reasoning_claude,
          api_name: "custom-model",
          capabilities: { reasoning_effort_levels: [:low] }
        )
      end.to raise_error(ArgumentError, /does not send a reasoning effort/)
      expect(Raif.llm_registry).not_to have_key(:custom_reasoning_claude)
    end
  end

  describe "reasoning effort resolution" do
    let(:llm) { Raif.llm(:google_gemini_4_carbon) }

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      allow(llm).to receive(:perform_model_completion!) do |model_completion|
        model_completion.raw_response = "ok"
        model_completion
      end
    end

    def saved_level(**args)
      llm.chat(message: "Hi", **args).reasoning_effort
    end

    it "saves an explicit level, given as a symbol or a string" do
      expect(saved_level(reasoning_effort: :low)).to eq(:low)
      expect(saved_level(reasoning_effort: "HIGH")).to eq(:high)
    end

    it "uses the host default when the argument is nil, under a string or symbol key" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ "google_gemini_4_carbon" => "low" })
      expect(saved_level).to eq(:low)

      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :medium })
      expect(saved_level).to eq(:medium)
    end

    it "lets the argument win over the host default" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })
      expect(saved_level(reasoning_effort: :high)).to eq(:high)
    end

    it "saves no level when there is no argument and no host default" do
      model_completion = llm.chat(message: "Hi")
      expect(model_completion.reasoning_effort).to be_nil
      expect(model_completion.request_settings).not_to have_key("reasoning_effort")
    end

    it "names :none as a level when it is the only one the model accepts" do
      expect { Raif.llm(:open_ai_gpt_5_5).chat(message: "Hi", reasoning_effort: :high) }
        .to raise_error(ArgumentError, "open_ai_gpt_5_5 does not accept reasoning effort :high. Accepted levels: :none")
    end

    it "says a model that declares no levels has none declared" do
      expect { Raif.llm(:open_ai_gpt_4o).chat(message: "Hi", reasoning_effort: :high) }
        .to raise_error(ArgumentError, "open_ai_gpt_4o does not accept reasoning effort :high. Accepted levels: none declared")
    end

    it "raises before creating a completion for a level the model does not accept" do
      expect do
        expect { llm.chat(message: "Hi", reasoning_effort: :none) }
          .to raise_error(ArgumentError, /google_gemini_4_carbon does not accept reasoning effort :none.*:low, :medium, :high/)
      end.not_to change(Raif::ModelCompletion, :count)
    end

    it "raises for an unknown level" do
      expect { llm.chat(message: "Hi", reasoning_effort: :extreme) }.to raise_error(ArgumentError, /extreme/)
    end

    it "raises for an unsupported host default too" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :xhigh })
      expect { llm.chat(message: "Hi") }.to raise_error(ArgumentError, /does not accept reasoning effort :xhigh/)
    end

    it "raises even when API requests are disabled" do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(false)
      expect { llm.chat(message: "Hi", reasoning_effort: :none) }.to raise_error(ArgumentError, /does not accept/)
    end

    it "applies to completions built for later submission" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })
      model_completion = llm.build_pending_model_completion(messages: [{ "role" => "user", "content" => "Hi" }])
      expect(model_completion.reasoning_effort).to eq(:low)

      expect { llm.build_pending_model_completion(messages: [{ "role" => "user", "content" => "Hi" }], reasoning_effort: :none) }
        .to raise_error(ArgumentError, /does not accept/)
    end
  end

  describe "manifest metadata readers" do
    it "does not expose writers for lifecycle, pricing, or capabilities" do
      llm = Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "t")
      expect(llm).to_not respond_to(:lifecycle=)
      expect(llm).to_not respond_to(:pricing=)
      expect(llm).to_not respond_to(:capabilities=)
    end

    it "default to empty hashes and nil conveniences" do
      llm = Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api")
      expect(llm.lifecycle).to eq({})
      expect(llm.pricing).to eq({})
      expect(llm.capabilities).to eq({})
      expect(llm.lifecycle_status).to be_nil
      expect(llm.added_on).to be_nil
      expect(llm.deprecated_on).to be_nil
    end

    it "expose what the registry config passed in" do
      lifecycle = {
        status: :deprecated, added_on: Date.new(2026, 1, 5), deprecated_on: Date.new(2026, 6, 1),
        retirement_date: Date.new(2026, 12, 1), replacement_key: :other, migration_note: nil
      }
      pricing = { input_per_million: 1.0, output_per_million: 4.0, note: "promo", valid_until: Date.new(2026, 11, 21) }
      capabilities = { streaming: true, images: false }

      llm = Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api", lifecycle: lifecycle, pricing: pricing, capabilities: capabilities)

      expect(llm.lifecycle).to eq(lifecycle)
      expect(llm.pricing).to eq(pricing)
      expect(llm.capabilities).to eq(capabilities)
      expect(llm.lifecycle_status).to eq(:deprecated)
      expect(llm.added_on).to eq(Date.new(2026, 1, 5))
      expect(llm.deprecated_on).to eq(Date.new(2026, 6, 1))
    end

    it "are populated for every registered built in model" do
      Raif.default_llms.values.flatten.each do |llm_config|
        llm = Raif.llm(llm_config[:key])
        expect(llm.lifecycle_status).to eq(:active).or eq(:deprecated)
        expect(llm.pricing[:input_per_million]).to be > 0
        expect(llm.capabilities).to include(:streaming)
      end
    end
  end

  describe "#chat streaming fallback" do
    let(:test_llm){ Raif::Llms::TestLlm.new(key: :raif_test_llm, api_name: "test_api") }

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      stub_raif_llm(test_llm) { |_messages| "hi" }
    end

    context "when the model key is in streaming_unsupported_model_keys" do
      before do
        allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([:raif_test_llm])
      end

      it "creates the ModelCompletion with stream_response: false even when a block is given" do
        model_completion = test_llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
        expect(model_completion.stream_response).to eq(false)
      end

      it "does not invoke the provided block" do
        calls = 0
        test_llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| calls += 1 }
        expect(calls).to eq(0)
      end
    end

    context "when the model key is not in streaming_unsupported_model_keys" do
      before do
        allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([])
      end

      it "creates the ModelCompletion with stream_response: true when a block is given" do
        model_completion = test_llm.chat(messages: [{ role: "user", content: "Hello" }]) { |_mc, _delta, _event| nil }
        expect(model_completion.stream_response).to eq(true)
      end

      it "creates the ModelCompletion with stream_response: false when no block is given" do
        model_completion = test_llm.chat(messages: [{ role: "user", content: "Hello" }])
        expect(model_completion.stream_response).to eq(false)
      end
    end
  end

  describe "#chat non_streaming_max_completion_tokens" do
    let(:messages) { [{ role: "user", content: "Hello" }] }
    let(:test_llm) do
      Raif::Llms::TestLlm.new(
        key: :raif_test_llm,
        api_name: "test_api",
        max_completion_tokens: 65_536,
        non_streaming_max_completion_tokens: 32_768
      )
    end

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([])
      stub_raif_llm(test_llm) { |_messages| "hi" }
    end

    it "lowers the default limit of a non-streaming request to the cap" do
      expect(test_llm.chat(messages: messages).max_completion_tokens).to eq(32_768)
    end

    it "lowers a caller limit above the cap on a non-streaming request" do
      expect(test_llm.chat(messages: messages, max_completion_tokens: 60_000).max_completion_tokens).to eq(32_768)
    end

    it "keeps a caller limit below the cap" do
      expect(test_llm.chat(messages: messages, max_completion_tokens: 1_000).max_completion_tokens).to eq(1_000)
    end

    it "leaves a streamed request at the full limit" do
      model_completion = test_llm.chat(messages: messages) { |_mc, _delta, _event| nil }

      expect(model_completion.stream_response).to be(true)
      expect(model_completion.max_completion_tokens).to eq(65_536)
    end

    it "applies the cap when streaming falls back to non-streaming" do
      allow(Raif.config).to receive(:streaming_unsupported_model_keys).and_return([:raif_test_llm])
      model_completion = test_llm.chat(messages: messages) { |_mc, _delta, _event| nil }

      expect(model_completion.stream_response).to be(false)
      expect(model_completion.max_completion_tokens).to eq(32_768)
    end

    context "with long decode" do
      let(:long_decode_llm) do
        Raif::Llms::TestLlm.new(
          key: :raif_test_llm,
          api_name: "test_api",
          max_completion_tokens: 65_536,
          non_streaming_max_completion_tokens: 32_768,
          model_provider_settings: { supports_long_decode: true }
        )
      end

      before { stub_raif_llm(long_decode_llm) { |_messages| "hi" } }

      it "skips the non-streaming cap when long decode applies" do
        model_completion = long_decode_llm.chat(messages: messages, max_completion_tokens: 40_000, long_decode: true)

        expect(model_completion.max_completion_tokens).to eq(40_000)
        expect(model_completion.long_decode?).to be(true)
        expect(model_completion.request_settings).to eq({ "long_decode" => true })
      end

      it "keeps the non-streaming cap without long decode" do
        model_completion = long_decode_llm.chat(messages: messages, max_completion_tokens: 40_000)

        expect(model_completion.max_completion_tokens).to eq(32_768)
        expect(model_completion.request_settings).not_to have_key("long_decode")
      end

      it "ignores long_decode on a model without the capability" do
        model_completion = test_llm.chat(messages: messages, max_completion_tokens: 40_000, long_decode: true)

        expect(model_completion.max_completion_tokens).to eq(32_768)
        expect(model_completion.request_settings).not_to have_key("long_decode")
      end

      it "warns once per model when long_decode is ignored" do
        stub_const("Raif::Llm::UNSUPPORTED_LONG_DECODE_WARNINGS", Concurrent::Set.new)
        allow(Raif.logger).to receive(:warn)

        long_decode_llm.chat(messages: messages, long_decode: true)
        expect(Raif.logger).not_to have_received(:warn).with(/long decode/)

        2.times { test_llm.chat(messages: messages, long_decode: true) }
        expect(Raif.logger).to have_received(:warn).with(/#{test_llm.key}.*long decode/).once
      end
    end

    it "reads the cap from the manifest" do
      %i[google_gemini_4_carbon open_router_gemini_4_carbon].each do |key|
        llm = Raif.llm(key)
        expect([llm.default_max_completion_tokens, llm.non_streaming_max_completion_tokens]).to eq([65_536, 32_768])
      end
    end
  end

  describe "saved temperature" do
    let(:messages) { [{ role: "user", content: "Hello" }] }
    let(:supports_temperature) { true }
    let(:registered_temperature) { nil }
    let(:test_llm) do
      Raif::Llms::TestLlm.new(
        key: :raif_test_llm,
        api_name: "test_api",
        temperature: registered_temperature,
        model_provider_settings: { supports_temperature: supports_temperature }
      )
    end

    before do
      stub_raif_llm(test_llm) { |_messages| "hi" }
      allow(Raif.logger).to receive(:warn)
      Raif::Llm::UNSENT_TEMPERATURE_WARNINGS.clear
    end

    context "when the model accepts a temperature" do
      it "saves no temperature when nothing sets one" do
        expect(test_llm.chat(messages: messages).reload.temperature).to be_nil
      end

      it "saves the caller's temperature" do
        expect(test_llm.chat(messages: messages, temperature: 0.2).temperature).to eq(0.2)
      end

      it "saves a caller's 0.0" do
        expect(test_llm.chat(messages: messages, temperature: 0.0).reload.temperature).to eq(0.0)
      end

      it "saves Raif.config.default_llm_temperature when nothing else sets one" do
        allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

        expect(test_llm.chat(messages: messages).reload.temperature).to eq(0.3)
      end

      it "saves no temperature on a completion built for later submission when nothing sets one" do
        expect(test_llm.build_pending_model_completion(messages: messages).reload.temperature).to be_nil
      end

      context "when the registration sets a temperature" do
        let(:registered_temperature) { 0.4 }

        it "saves the registration's temperature over the config default" do
          allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

          expect(test_llm.chat(messages: messages).reload.temperature).to eq(0.4)
        end

        it "saves the caller's temperature over the registration's" do
          expect(test_llm.chat(messages: messages, temperature: 0.1).reload.temperature).to eq(0.1)
        end
      end
    end

    context "when the model does not accept a temperature" do
      let(:supports_temperature) { false }

      it "saves no temperature when the caller passes none" do
        expect(test_llm.chat(messages: messages).reload.temperature).to be_nil
      end

      it "saves no temperature when the caller passes one" do
        expect(test_llm.chat(messages: messages, temperature: 0.2).reload.temperature).to be_nil
      end

      it "saves no temperature on a completion built for later submission" do
        model_completion = test_llm.build_pending_model_completion(messages: messages, temperature: 0.2)

        expect(model_completion.reload.temperature).to be_nil
      end

      it "warns when the caller asks for a temperature other than the default" do
        test_llm.chat(messages: messages, temperature: 0.2)

        expect(Raif.logger).to have_received(:warn).with(
          "Raif::Llm - #{test_llm.key} does not accept a temperature, so the requested temperature (0.2) is not sent"
        )
      end

      it "warns once per process for each temperature" do
        2.times { test_llm.chat(messages: messages, temperature: 0.0) }
        test_llm.chat(messages: messages, temperature: 0.2)

        expect(Raif.logger).to have_received(:warn).with(/requested temperature \(0\.0\)/).once
        expect(Raif.logger).to have_received(:warn).with(/requested temperature \(0\.2\)/).once
      end

      it "does not warn when nothing sets a temperature, including the config default" do
        allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)
        test_llm.chat(messages: messages)

        expect(Raif.logger).not_to have_received(:warn).with(/does not accept a temperature/)
      end

      it "treats a false temperature as unset" do
        expect(test_llm.chat(messages: messages, temperature: false).reload.temperature).to be_nil
        expect(Raif.logger).not_to have_received(:warn).with(/does not accept a temperature/)
      end

      context "when the registration sets a temperature" do
        let(:registered_temperature) { 0.7 }

        it "does not warn when the caller passes the registered temperature" do
          test_llm.chat(messages: messages, temperature: 0.7)

          expect(Raif.logger).not_to have_received(:warn).with(/does not accept a temperature/)
        end

        it "warns when the caller passes 0.0" do
          test_llm.chat(messages: messages, temperature: 0.0)

          expect(Raif.logger).to have_received(:warn).with(/requested temperature \(0\.0\)/)
        end
      end

      context "when the registration sets its temperature as a string" do
        let(:registered_temperature) { "0.7" }

        it "does not warn when the caller passes the same value as a number" do
          test_llm.chat(messages: messages, temperature: 0.7)

          expect(Raif.logger).not_to have_received(:warn).with(/does not accept a temperature/)
        end
      end
    end
  end
end
