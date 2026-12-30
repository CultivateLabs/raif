# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Configuration do
  describe "#bedrock_mantle_base_url" do
    let(:config){ described_class.new }

    it "uses the same region as Converse" do
      config.aws_bedrock_region = "us-east-2"

      expect(config.bedrock_mantle_base_url).to eq("https://bedrock-mantle.us-east-2.api.aws/openai/v1")
    end

    it "derives the URL from the current Bedrock region even after an earlier read" do
      config.bedrock_mantle_base_url
      config.aws_bedrock_region = "eu-west-1"

      expect(config.bedrock_mantle_base_url).to eq("https://bedrock-mantle.eu-west-1.api.aws/openai/v1")
    end

    it "preserves an explicit URL override until it is cleared" do
      config.bedrock_mantle_base_url = "https://mantle.example.com/openai/v1"
      config.aws_bedrock_region = "eu-west-1"

      expect(config.bedrock_mantle_base_url).to eq("https://mantle.example.com/openai/v1")

      config.bedrock_mantle_base_url = nil
      expect(config.bedrock_mantle_base_url).to eq("https://bedrock-mantle.eu-west-1.api.aws/openai/v1")
    end
  end

  describe "built-in default_llm_model_key" do
    it "is an active model in the manifest" do
      config = Raif.llm_config(described_class::DEFAULT_LLM_MODEL_KEY.to_sym)

      expect(config).to be_present
      expect(config[:lifecycle][:status]).to eq(:active)
    end

    it "is the default outside the test environment when RAIF_DEFAULT_LLM_MODEL_KEY is unset" do
      allow_any_instance_of(described_class).to receive(:default_disable_llm_api_requests?).and_return(false)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("RAIF_DEFAULT_LLM_MODEL_KEY").and_return(nil)

      expect(described_class.new.default_llm_model_key).to eq("open_ai_responses_gpt_6_1_terra")
    end
  end

  describe "Mistral settings" do
    def config_with_env(mistral_api_key)
      allow_any_instance_of(described_class).to receive(:default_disable_llm_api_requests?).and_return(false)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("MISTRAL_API_KEY").and_return(mistral_api_key)
      described_class.new
    end

    it "enables Mistral models from MISTRAL_API_KEY" do
      config = config_with_env("mistral-key")

      expect(config.mistral_api_key).to eq("mistral-key")
      expect(config.mistral_models_enabled).to be(true)
      expect(config.mistral_base_url).to eq("https://api.mistral.ai/v1")
    end

    it "leaves Mistral models disabled without a key" do
      expect(config_with_env(nil).mistral_models_enabled).to be(false)
    end

    it "uses a placeholder key in the test environment" do
      expect(described_class.new.mistral_api_key).to eq("placeholder-mistral-api-key")
    end

    it "requires a key when Mistral models are enabled" do
      config = config_with_env(nil)
      config.mistral_models_enabled = true

      expect { config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /mistral_api_key is required/)
    end
  end

  describe "#validate!" do
    describe "model_completion_batch_submission_timeout" do
      around do |example|
        original = Raif.config.model_completion_batch_submission_timeout
        example.run
      ensure
        Raif.config.model_completion_batch_submission_timeout = original
      end

      it "defaults to an hour and allows nil" do
        expect(Raif::Configuration.new.model_completion_batch_submission_timeout).to eq(1.hour)

        Raif.config.model_completion_batch_submission_timeout = nil
        expect { Raif.config.validate! }.to_not raise_error
      end

      it "raises for anything but a positive duration" do
        [0.minutes, -1.hour, 3600].each do |value|
          Raif.config.model_completion_batch_submission_timeout = value
          expect { Raif.config.validate! }.to raise_error(
            Raif::Errors::InvalidConfigError, /model_completion_batch_submission_timeout must be nil or a positive duration/
          )
        end
      end
    end

    describe "model_completion_authorizer" do
      around do |example|
        original = Raif.config.model_completion_authorizer
        example.run
      ensure
        Raif.config.model_completion_authorizer = original
      end

      it "allows nil" do
        Raif.config.model_completion_authorizer = nil
        expect { Raif.config.validate! }.to_not raise_error
      end

      it "allows and freezes a callable" do
        authorizer = ->(llm:, source:) {}
        Raif.config.model_completion_authorizer = authorizer

        expect { Raif.config.validate! }.to_not raise_error
        expect(authorizer).to be_frozen
      end

      it "raises for a non-callable value" do
        Raif.config.model_completion_authorizer = "not callable"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /model_completion_authorizer must be nil or respond to :call/
        )
      end
    end

    describe "model_tool_invocation_authorizer" do
      around do |example|
        original = Raif.config.model_tool_invocation_authorizer
        example.run
      ensure
        Raif.config.model_tool_invocation_authorizer = original
      end

      it "allows nil" do
        Raif.config.model_tool_invocation_authorizer = nil
        expect { Raif.config.validate! }.to_not raise_error
      end

      it "allows and freezes a callable" do
        authorizer = ->(invocation:) {}
        Raif.config.model_tool_invocation_authorizer = authorizer

        expect { Raif.config.validate! }.to_not raise_error
        expect(authorizer).to be_frozen
      end

      it "raises for a non-callable value" do
        Raif.config.model_tool_invocation_authorizer = "not callable"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /model_tool_invocation_authorizer must be nil or respond to :call/
        )
      end
    end

    describe "provider data retention settings" do
      around do |example|
        originals = {
          open_ai_store_responses: Raif.config.open_ai_store_responses,
          open_router_data_collection: Raif.config.open_router_data_collection,
          open_router_zdr: Raif.config.open_router_zdr
        }
        example.run
      ensure
        originals.each { |setting, value| Raif.config.public_send("#{setting}=", value) }
      end

      it "defaults to the restrictive value for each provider" do
        expect(Raif.config.open_ai_store_responses).to be(false)
        expect(Raif.config.open_router_data_collection).to eq("deny")
      end

      # ZDR routes to far fewer endpoints than data_collection filters out, so
      # a restrictive default would turn working models into no-endpoints
      # errors on upgrade.
      it "defaults open_router_zdr to false" do
        expect(Raif.config.open_router_zdr).to be(false)
      end

      it "allows an explicit opt-in" do
        Raif.config.open_ai_store_responses = true
        Raif.config.open_router_data_collection = "allow"
        Raif.config.open_router_zdr = true

        expect { Raif.config.validate! }.to_not raise_error
      end

      it "accepts a symbol for open_router_data_collection" do
        Raif.config.open_router_data_collection = :allow

        expect { Raif.config.validate! }.to_not raise_error
      end

      it "raises when open_ai_store_responses is not a boolean" do
        Raif.config.open_ai_store_responses = nil

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /open_ai_store_responses must be true or false/
        )
      end

      it "raises when open_router_zdr is not a boolean" do
        Raif.config.open_router_zdr = "yes"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /open_router_zdr must be true or false/
        )
      end

      it "raises when open_router_data_collection is not allow or deny" do
        Raif.config.open_router_data_collection = "sometimes"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /open_router_data_collection must be one of: allow, deny/
        )
      end
    end

    describe "default_llm_temperature" do
      around do |example|
        original = Raif.config.default_llm_temperature
        example.run
      ensure
        Raif.config.default_llm_temperature = original
      end

      it "defaults to nil" do
        expect(Raif::Configuration.new.default_llm_temperature).to be_nil
      end

      it "reads RAIF_DEFAULT_LLM_TEMPERATURE as a number" do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("RAIF_DEFAULT_LLM_TEMPERATURE").and_return("0.7")

        expect(Raif::Configuration.new.default_llm_temperature).to eq(0.7)
      end

      it "treats a blank RAIF_DEFAULT_LLM_TEMPERATURE as unset" do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("RAIF_DEFAULT_LLM_TEMPERATURE").and_return("")

        expect(Raif::Configuration.new.default_llm_temperature).to be_nil
      end

      it "accepts nil, 0, and 1" do
        [nil, 0, 1.0].each do |value|
          Raif.config.default_llm_temperature = value
          expect { Raif.config.validate! }.to_not raise_error
        end
      end

      it "raises for a number outside 0 to 1" do
        Raif.config.default_llm_temperature = 1.5
        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /default_llm_temperature must be nil or a number between 0 and 1 \(got 1.5\)/
        )
      end

      it "raises for an ENV value that is not a number" do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("RAIF_DEFAULT_LLM_TEMPERATURE").and_return("warm")
        Raif.config.default_llm_temperature = Raif::Configuration.new.default_llm_temperature

        expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /\(got "warm"\)/)
      end
    end

    describe "llm_reasoning_effort_defaults" do
      around do |example|
        original = Raif.config.llm_reasoning_effort_defaults
        example.run
      ensure
        Raif.config.llm_reasoning_effort_defaults = original
      end

      it "defaults to no levels" do
        expect(Raif::Configuration.new.llm_reasoning_effort_defaults).to eq({})
      end

      it "accepts a supported level under a string or symbol key" do
        Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbon: :low, "google_gemini_4_hydrogen" => "xhigh" }
        expect { Raif.config.validate! }.to_not raise_error
      end

      it "raises for a key that is neither registered nor in the manifest" do
        Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbn: :low }
        expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /google_gemini_4_carbn.*not a known model key/)
      end

      it "raises for a level outside the shared list" do
        Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbon: :extreme }
        expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /extreme/)
      end

      it "raises for a level the model does not accept" do
        Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbon: :xhigh }
        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /google_gemini_4_carbon does not accept :xhigh.*:low, :medium, :high/
        )
      end

      it "raises when it is not a hash" do
        Raif.config.llm_reasoning_effort_defaults = [:low]
        expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /must be a Hash/)
      end

      context "with no LLMs enabled" do
        before do
          allow(Raif).to receive(:llm_registry).and_return({})
          allow(Raif.config).to receive(:puts)
        end

        it "still raises for a misspelled key" do
          Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbn: :low }
          expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /not a known model key/)
        end

        it "still raises for a level the manifest entry does not accept" do
          Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbon: :none }
          expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /does not accept :none/)
        end

        it "allows a manifest key whose provider is not enabled" do
          Raif.config.llm_reasoning_effort_defaults = { google_gemini_4_carbon: :low }
          expect { Raif.config.validate! }.to_not raise_error
        end
      end
    end

    describe "default_llm_model_key deprecation" do
      around do |example|
        original_default_llm_model_key = Raif.config.default_llm_model_key
        example.run
      ensure
        Raif.config.default_llm_model_key = original_default_llm_model_key
        Raif.llm_registry.delete(:deprecated_default_test_llm)
      end

      it "warns when the default llm model key is deprecated" do
        Raif.register_llm(Raif::Llms::TestLlm, key: :deprecated_default_test_llm, api_name: "dep-default-test",
          deprecated: true, retirement_date: Date.new(2026, 12, 1), replacement_key: :anthropic_claude_5_sonnet)
        Raif.config.default_llm_model_key = :deprecated_default_test_llm

        expect(Raif.logger).to receive(:warn).with(
          "Raif.config.default_llm_model_key is set to :deprecated_default_test_llm, which is deprecated and will be removed " \
            "after 2026-12-01. Use :anthropic_claude_5_sonnet instead."
        )

        Raif.config.validate!
      end

      it "includes the migration note after the replacement" do
        Raif.register_llm(Raif::Llms::TestLlm, key: :deprecated_default_test_llm, api_name: "dep-default-test",
          deprecated: true, retirement_date: Date.new(2026, 12, 1), replacement_key: :anthropic_claude_5_sonnet,
          migration_note: "Use the Responses key for tool calls.")
        Raif.config.default_llm_model_key = :deprecated_default_test_llm

        expect(Raif.logger).to receive(:warn).with(
          "Raif.config.default_llm_model_key is set to :deprecated_default_test_llm, which is deprecated and will be removed " \
            "after 2026-12-01. Use :anthropic_claude_5_sonnet instead. Use the Responses key for tool calls."
        )

        Raif.config.validate!
      end

      it "includes the migration note when there is no replacement" do
        Raif.register_llm(Raif::Llms::TestLlm, key: :deprecated_default_test_llm, api_name: "dep-default-test",
          deprecated: true, retirement_date: Date.new(2026, 12, 1), migration_note: "No direct replacement.")
        Raif.config.default_llm_model_key = :deprecated_default_test_llm

        expect(Raif.logger).to receive(:warn).with(
          "Raif.config.default_llm_model_key is set to :deprecated_default_test_llm, which is deprecated and will be removed " \
            "after 2026-12-01. No direct replacement."
        )

        Raif.config.validate!
      end

      it "does not warn when the default llm model key is not deprecated" do
        expect(Raif.logger).not_to receive(:warn)
        Raif.config.validate!
      end
    end

    describe "archive settings" do
      around do |example|
        originals = {
          archive_enabled: Raif.config.archive_enabled,
          archive_storage: Raif.config.archive_storage,
          model_completion_retention_period: Raif.config.model_completion_retention_period,
          task_retention_period: Raif.config.task_retention_period
        }
        example.run
      ensure
        originals.each { |key, value| Raif.config.public_send("#{key}=", value) }
      end

      let(:storage) { Raif::ArchiveStorage::FileSystem.new(root: Dir.mktmpdir) }

      it "defaults to disabled with no storage and no retention period" do
        config = Raif::Configuration.new

        expect(config.archive_enabled).to be(false)
        expect(config.archive_storage).to be_nil
        expect(config.model_completion_retention_period).to be_nil
        expect(config.task_retention_period).to be_nil
      end

      it "allows a valid enabled configuration" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = storage
        Raif.config.model_completion_retention_period = 6.months

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "allows enabled with a nil retention period (culling disabled)" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = storage
        Raif.config.model_completion_retention_period = nil

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "requires archive_storage when archive_enabled is true" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = nil
        Raif.config.model_completion_retention_period = 6.months

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /archive_storage is required/
        )
      end

      it "requires the storage adapter to implement write" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = Object.new
        Raif.config.model_completion_retention_period = 6.months

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /must implement write/
        )
      end

      it "rejects retention periods below 1 month, even when archiving is disabled" do
        Raif.config.archive_enabled = false
        Raif.config.model_completion_retention_period = 3.weeks

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /must be at least 1 month/
        )
      end

      it "accepts a retention period of exactly 1 month" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = storage
        Raif.config.model_completion_retention_period = 1.month

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "rejects a task retention period below 1 month, even when archiving is disabled" do
        Raif.config.archive_enabled = false
        Raif.config.task_retention_period = 3.weeks

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /task_retention_period must be at least 1 month/
        )
      end

      it "accepts a task retention period of exactly 1 month" do
        Raif.config.archive_enabled = true
        Raif.config.archive_storage = storage
        Raif.config.task_retention_period = 1.month

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "validates archive settings even when no LLMs are registered" do
        # validate! returns early (with a console notice) when the LLM
        # registry is empty; archive validation guards a destructive path
        # and must run before that early return.
        allow(Raif).to receive(:llm_registry).and_return({})
        Raif.config.model_completion_retention_period = 1.day

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /must be at least 1 month/
        )
      end
    end

    describe "archive partitioning settings" do
      around do |example|
        originals = {
          archive_partition_column: Raif.config.archive_partition_column,
          archive_partition_fallback: Raif.config.archive_partition_fallback
        }
        example.run
      ensure
        originals.each { |key, value| Raif.config.public_send("#{key}=", value) }
      end

      it "defaults both partitioning options to nil" do
        config = Raif::Configuration.new

        expect(config.archive_partition_column).to be_nil
        expect(config.archive_partition_fallback).to be_nil
      end

      it "allows a symbol partition column" do
        Raif.config.archive_partition_column = :account_id

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "does not check the partition column against the database at boot" do
        # Column existence is validated lazily when the archive job or
        # dry_run executes; boot validation must stay usable on a blank
        # database (db:create, db:migrate, asset precompilation).
        Raif.config.archive_partition_column = :column_that_does_not_exist

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "rejects a non-symbol partition column" do
        Raif.config.archive_partition_column = "account_id"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /archive_partition_column must be a Symbol/
        )
      end

      it "allows the UNGROUPED sentinel as the partition fallback" do
        Raif.config.archive_partition_column = :account_id
        Raif.config.archive_partition_fallback = Raif::ArchivePartition::UNGROUPED

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "accepts the sentinel via its Raif::Archive::UNGROUPED alias" do
        Raif.config.archive_partition_column = :account_id
        Raif.config.archive_partition_fallback = Raif::Archive::UNGROUPED

        expect { Raif.config.validate! }.not_to raise_error
      end

      it "rejects any fallback other than nil or the UNGROUPED sentinel" do
        Raif.config.archive_partition_column = :account_id
        Raif.config.archive_partition_fallback = "_ungrouped"

        expect { Raif.config.validate! }.to raise_error(
          Raif::Errors::InvalidConfigError,
          /archive_partition_fallback must be nil \(fail closed\) or Raif::ArchivePartition::UNGROUPED/
        )
      end
    end
  end
end
