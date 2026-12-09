# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Raif.register_default_llms!" do
  providers = Raif::ModelManifest::ADAPTER_PROVIDERS.values.uniq

  around do |example|
    saved_registry = Raif.llm_registry.dup
    saved_switches = providers.to_h { |provider| [provider, Raif.config.public_send("#{provider}_models_enabled")] }

    example.run
  ensure
    Raif.instance_variable_set(:@llm_registry, saved_registry)
    saved_switches.each { |provider, value| Raif.config.public_send("#{provider}_models_enabled=", value) }
  end

  def register_with(enabled_providers)
    Raif::ModelManifest::ADAPTER_PROVIDERS.values.uniq.each do |provider|
      Raif.config.public_send("#{provider}_models_enabled=", enabled_providers.include?(provider))
    end
    Raif.instance_variable_set(:@llm_registry, {})
    Raif.register_default_llms!
    Raif.llm_registry.keys
  end

  def default_keys_for(adapter_names)
    adapter_names.flat_map do |adapter_name|
      Raif.default_llms.fetch(adapter_name.constantize, []).map { |config| config[:key] }
    end
  end

  def adapters_for(provider)
    Raif::ModelManifest::ADAPTER_ORDER.select { |name| Raif::ModelManifest::ADAPTER_PROVIDERS.fetch(name) == provider }
  end

  it "maps every adapter in ADAPTER_ORDER to a provider" do
    expect(Raif::ModelManifest::ADAPTER_PROVIDERS.keys).to match_array(Raif::ModelManifest::ADAPTER_ORDER)
  end

  providers.each do |provider|
    it "registers only the #{provider} models when only #{provider} is enabled" do
      keys = register_with([provider])

      expect(keys).to eq(default_keys_for(adapters_for(provider)))
      expect(keys).not_to be_empty
    end
  end

  it "registers every provider's models in ADAPTER_ORDER when all are enabled" do
    keys = register_with(providers)

    expect(keys).to eq(default_keys_for(Raif::ModelManifest::ADAPTER_ORDER))
  end

  it "registers nothing when no provider is enabled" do
    expect(register_with([])).to be_empty
  end

  it "gives each registered key the adapter class from the manifest" do
    register_with(providers)

    Raif::ModelManifest::ADAPTER_ORDER.each do |adapter_name|
      default_keys_for([adapter_name]).each do |key|
        expect(Raif.llm_registry.fetch(key)[:llm_class].name).to eq(adapter_name)
      end
    end
  end
end
