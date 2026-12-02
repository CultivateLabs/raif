# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Evals::CliJudges do
  let(:keys) { %i[claude_cli_opus_5_5 claude_cli_sonnet_5_5 codex_cli_gpt_6_2_sol] }

  after { keys.each { |key| Raif.llm_registry.delete(key) } }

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
end
