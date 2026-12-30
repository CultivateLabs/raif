# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ReasoningEffort do
  describe "LEVELS" do
    it "lists the shared levels from lowest to highest" do
      expect(described_class::LEVELS).to eq(%i[none minimal low medium high xhigh max])
    end
  end

  describe "max" do
    it "accepts max as the highest level" do
      expect(described_class::LEVELS.last).to eq(:max)
      expect(described_class.normalize("MAX")).to eq(:max)
    end
  end

  describe ".normalize" do
    it "accepts symbols and strings" do
      expect(described_class.normalize(:low)).to eq(:low)
      expect(described_class.normalize("xhigh")).to eq(:xhigh)
      expect(described_class.normalize("None")).to eq(:none)
    end

    it "keeps nil as nil, since nil means no level from this source" do
      expect(described_class.normalize(nil)).to be_nil
    end

    it "raises for an unknown level, naming the valid ones" do
      expect { described_class.normalize(:extreme) }
        .to raise_error(ArgumentError, /extreme.*none, minimal, low, medium, high, xhigh/)
    end

    it "raises for a value that is not a string or symbol" do
      expect { described_class.normalize(3) }.to raise_error(ArgumentError, /3/)
    end
  end

  describe ".normalize_key" do
    it "turns a string or symbol model key into a symbol" do
      expect(described_class.normalize_key("google_gemini_4_carbon")).to eq(:google_gemini_4_carbon)
      expect(described_class.normalize_key(:google_gemini_4_carbon)).to eq(:google_gemini_4_carbon)
    end
  end

  describe ".accepted_levels_for" do
    it "reads a registered model's levels" do
      expect(described_class.accepted_levels_for("google_gemini_4_carbon")).to eq([:low, :medium, :high])
      expect(described_class.accepted_levels_for(:anthropic_claude_4_5_haiku)).to eq([])
    end

    it "falls back to the manifest for a key whose provider is not enabled" do
      allow(Raif).to receive(:llm_registry).and_return({})
      expect(described_class.accepted_levels_for(:google_gemini_4_neon)).to eq([:low, :medium, :high, :xhigh])
    end

    it "returns nil for a key that is neither registered nor in the manifest" do
      expect(described_class.accepted_levels_for(:google_gemini_4_carbn)).to be_nil
    end
  end

  describe ".lookup" do
    it "finds a level under a symbol or string key and normalizes it" do
      expect(described_class.lookup({ google_gemini_4_carbon: "low" }, :google_gemini_4_carbon)).to eq(:low)
      expect(described_class.lookup({ "google_gemini_4_carbon" => :low }, :google_gemini_4_carbon)).to eq(:low)
      expect(described_class.lookup({ "google_gemini_4_carbon" => :low }, "google_gemini_4_carbon")).to eq(:low)
    end

    it "returns nil for a missing key or a nil hash" do
      expect(described_class.lookup({ google_gemini_4_hydrogen: :low }, :google_gemini_4_carbon)).to be_nil
      expect(described_class.lookup(nil, :google_gemini_4_carbon)).to be_nil
    end
  end
end
