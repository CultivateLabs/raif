# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Evals::CliJudges do
  let(:keys) { %i[claude_cli_opus_5_5 claude_cli_sonnet_5_5 codex_cli_gpt_6_2_sol] }

  # Hold the real registry before the example runs: after hooks run while an example's stubs are
  # still active, so an example that stubs Raif.llm_registry would otherwise clean up a copy.
  around do |example|
    registry = Raif.llm_registry
    example.run
    keys.each { |key| registry.delete(key) }
  end

  it "does not register the CLI judge keys unless they are enabled" do
    expect(Raif.config.evals_cli_judges_enabled).to be(false)
    expect(Raif.available_llm_keys).not_to include(*keys)
  end

  it "registers one key per model, free and without temperature control" do
    described_class.register!

    expect(Raif.available_llm_keys).to include(*keys)
    llm = Raif.llm(:claude_cli_opus_5_5)
    expect(llm).to be_a(Raif::Evals::CliJudges::Claude)
    expect(llm.api_name).to eq("claude-opus-5-5")
    expect(llm.supports_temperature?).to be(false)
    expect(Raif.llm(:codex_cli_gpt_6_2_sol)).to be_a(Raif::Evals::CliJudges::Codex)
  end

  it "keeps the judge-only keys out of the model keys offered for ordinary tasks" do
    described_class.register!

    expect(Raif.available_llm_keys).to include(*keys)
    expect(Raif.available_llm_keys(eval_judges: false)).not_to include(*keys)
    expect(Raif.available_llm_keys(eval_judges: false)).to include(:raif_test_llm)
  end

  it "lists the judge-only keys only in a judge model picker" do
    described_class.register!
    helpers = Class.new do
      include ActionView::Helpers::FormOptionsHelper
      include Raif::ApplicationHelper
    end.new

    expect(helpers.llm_model_options).not_to include("claude_cli_sonnet_5_5")
    expect(helpers.llm_model_options(eval_judges: true)).to include("claude_cli_sonnet_5_5")
  end

  describe "configuration validation" do
    before { described_class.register! }

    it "still warns, rather than failing, when the CLI judges are the only keys registered" do
      allow(Raif).to receive(:llm_registry).and_return(Raif.llm_registry.slice(*keys))

      expect { Raif.config.validate! }.to output(/No LLMs are enabled/).to_stdout
    end

    it "refuses a judge-only key as the default model" do
      allow(Raif.config).to receive(:default_llm_model_key).and_return("claude_cli_sonnet_5_5")

      expect { Raif.config.validate! }.to raise_error(Raif::Errors::InvalidConfigError, /default_llm_model_key was set to claude_cli_sonnet_5_5/)
    end
  end
end
