# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Retired LLM lookups" do
  let(:retired_key) { :raif_test_llm }

  describe "Raif.llm" do
    it "raises RetiredModelError naming the retirement date, replacement and migration note" do
      retire_llm_key(retired_key, retirement_date: Date.new(2026, 11, 30), replacement_key: :raif_new_llm,
        migration_note: "Raif New LLM does not claim temperature.")

      expect { Raif.llm(retired_key) }.to raise_error(Raif::Errors::RetiredModelError) { |error|
        expect(error.message).to eq(
          "Raif model :raif_test_llm was retired on 2026-11-30. Use :raif_new_llm instead. " \
            "Raif New LLM does not claim temperature."
        )
        expect(error.key).to eq(:raif_test_llm)
        expect(error.retirement_date).to eq(Date.new(2026, 11, 30))
        expect(error.replacement_key).to eq(:raif_new_llm)
      }
    end

    it "says the model has been retired when no retirement date is recorded" do
      retire_llm_key(retired_key, retirement_date: nil)

      expect { Raif.llm(retired_key) }.to raise_error(Raif::Errors::RetiredModelError, "Raif model :raif_test_llm has been retired.")
    end

    it "raises an error that existing ArgumentError rescues still catch" do
      retire_llm_key(retired_key)

      expect { Raif.llm(retired_key) }.to raise_error(ArgumentError)
    end

    it "returns an instance built from the retired config with allow_retired: true" do
      retire_llm_key(retired_key)

      llm = Raif.llm(retired_key, allow_retired: true)
      expect(llm).to be_a(Raif::Llms::TestLlm)
      expect(llm.api_name).to eq("raif-test-llm")
    end

    it "raises the ordinary ArgumentError for an unknown key, with or without allow_retired" do
      expect { Raif.llm(:raif_unknown_llm) }.to raise_error(ArgumentError, /No LLM found/) { |error|
        expect(error).not_to be_a(Raif::Errors::RetiredModelError)
      }
      expect { Raif.llm(:raif_unknown_llm, allow_retired: true) }.to raise_error(ArgumentError, /No LLM found/)
    end

    it "resolves a key present in both registries to the main registry" do
      config = Raif.llm_registry.fetch(retired_key)
      allow(Raif).to receive(:retired_llm_registry).and_return(retired_key => config.merge(api_name: "old-api-name"))

      expect(Raif.llm(retired_key).api_name).to eq("raif-test-llm")
      expect(Raif.llm(retired_key, allow_retired: true).api_name).to eq("raif-test-llm")
      expect(Raif.retired_llm_key?(retired_key)).to be(false)
    end
  end

  describe "Raif.llm_config" do
    it "stays strict by default and reaches the retired config with allow_retired: true" do
      config = retire_llm_key(retired_key)

      expect(Raif.llm_config(retired_key)).to be_nil
      expect(Raif.llm_config(retired_key, allow_retired: true)).to eq(config)
      expect(Raif.llm_config(:raif_unknown_llm, allow_retired: true)).to be_nil
    end
  end

  describe "Raif.registered_llm_key?" do
    it "is true only for a key in the main registry" do
      expect(Raif.registered_llm_key?(:raif_test_llm)).to be(true)
      expect(Raif.registered_llm_key?("raif_test_llm")).to be(true)
      expect(Raif.registered_llm_key?(:raif_unknown_llm)).to be(false)
      expect(Raif.registered_llm_key?(nil)).to be(false)

      retire_llm_key(retired_key)
      expect(Raif.registered_llm_key?(retired_key)).to be(false)
    end
  end

  describe "Raif.retired_llm_key?" do
    it "is true only for a key that is retired and not registered" do
      retire_llm_key(retired_key)

      expect(Raif.retired_llm_key?(retired_key)).to be(true)
      expect(Raif.retired_llm_key?("raif_test_llm")).to be(true)
      expect(Raif.retired_llm_key?(:raif_unknown_llm)).to be(false)
      expect(Raif.available_llm_keys).not_to include(retired_key)
    end
  end
end
