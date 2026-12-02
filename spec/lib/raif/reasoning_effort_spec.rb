# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ReasoningEffort do
  describe "LEVELS" do
    it "lists the shared levels from lowest to highest" do
      expect(described_class::LEVELS).to eq(%i[none minimal low medium high xhigh])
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

  describe ".lookup" do
    it "finds a level under a symbol or string key and normalizes it" do
      expect(described_class.lookup({ google_gemini_4_carbon: "low" }, :google_gemini_4_carbon)).to eq(:low)
      expect(described_class.lookup({ "google_gemini_4_carbon" => :low }, :google_gemini_4_carbon)).to eq(:low)
      expect(described_class.lookup({ "google_gemini_4_carbon" => :low }, "google_gemini_4_carbon")).to eq(:low)
    end

    it "returns nil for a missing key or a nil hash" do
      expect(described_class.lookup({ google_gemini_4_argon: :low }, :google_gemini_4_carbon)).to be_nil
      expect(described_class.lookup(nil, :google_gemini_4_carbon)).to be_nil
    end
  end
end
