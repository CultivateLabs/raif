# frozen_string_literal: true

require "rails_helper"
require "raif/model_manifest"

RSpec.describe "model manifest definitions validity" do
  manifest = Raif::ModelManifest.load
  entries = manifest.llm_entries
  all_keys = entries.map(&:key)

  it "has unique keys" do
    expect(all_keys).to eq(all_keys.uniq)
  end

  # These guard against the whole file going vacuously green: every describe block below is
  # built by iterating these three collections at load time, so an empty manifest directory (or
  # a loader regression that returns no entries) would otherwise produce zero per-entry examples
  # and this spec would still report success.
  it "loaded a nonempty set of llm entries" do
    expect(entries).not_to be_empty
  end

  it "loaded a nonempty set of embedding entries" do
    expect(manifest.embedding_entries).not_to be_empty
  end

  it "has no Chat Completions key for a Pro model" do
    expect(all_keys.grep(/\Aopen_ai_gpt_5_\d_pro\z/)).to be_empty
  end

  it "loaded a nonempty set of provider files" do
    expect(manifest.provider_files).not_to be_empty
  end

  manifest.provider_files.each_key do |provider_name|
    describe "#{provider_name} references" do
      it "declares HTTPS URLs" do
        refs = manifest.references_for(provider_name)
        expect(refs).not_to be_empty

        refs.each_value do |url|
          expect(url).to start_with("https://")
        end
      end
    end
  end

  entries.each do |entry|
    describe entry.key.to_s do
      it "prefixes the key with its provider" do
        prefix = if entry.provider_name == :open_ai
          Raif::ModelManifest::OPEN_AI_ENDPOINT_KEY_PREFIXES.fetch(entry.endpoint)
        else
          "#{entry.provider_name}_"
        end
        expect(entry.key.to_s).to start_with(prefix)
      end

      it "has required fields" do
        expect(entry.api_name).to be_present
        expect(entry.display_name).to be_present
      end

      if entry.batch_max_completion_tokens
        it "declares batch_max_completion_tokens only on a batch model, at or below max_completion_tokens" do
          expect(entry.batch_max_completion_tokens).to be_a(Integer).and be_positive
          expect(entry.capabilities.fetch(:batch_inference)).to be(true)
          expect(entry.batch_max_completion_tokens).to be <= entry.max_completion_tokens if entry.max_completion_tokens
        end
      end

      if entry.non_streaming_max_completion_tokens
        it "declares non_streaming_max_completion_tokens as a positive integer at or below max_completion_tokens" do
          expect(entry.non_streaming_max_completion_tokens).to be_a(Integer).and be_positive
          expect(entry.non_streaming_max_completion_tokens).to be <= entry.max_completion_tokens if entry.max_completion_tokens
        end
      end

      it "has exactly the known capability keys, each a known boolean or tool list, and a recognized lifecycle status" do
        expect(entry.capabilities.keys.sort).to eq(Raif::ModelManifest::CAPABILITY_KEYS.sort)
        entry.capabilities.except(:provider_managed_tools, :reasoning_effort_levels).each_value do |value|
          expect(value).to be(true).or be(false)
        end
        expect(Raif::ModelManifest::LIFECYCLE_STATUSES).to include(entry.lifecycle.fetch(:status))
      end

      it "declares reasoning effort levels as known, unique symbols, only on an adapter that sends them" do
        levels = entry.capabilities.fetch(:reasoning_effort_levels)
        expect(levels).to all(be_a(Symbol))
        expect(levels - Raif::ReasoningEffort::LEVELS).to be_empty
        expect(levels.uniq).to eq(levels)
        expect(entry.adapter_class_name.constantize.supports_reasoning_effort?).to be(true) if levels.any?
      end

      it "declares only known provider-managed tools, as symbols" do
        tools = entry.capabilities.fetch(:provider_managed_tools)
        tools.each { |tool| expect(tool).to be_a(Symbol) }

        unknown = tools.map(&:to_s) - Raif::ModelManifest::PROVIDER_MANAGED_TOOL_CLASSES.keys
        expect(unknown).to be_empty
      end

      if entry.capabilities.fetch(:strict_structured_outputs)
        it "declares strict_structured_outputs only on a Bedrock Converse entry that claims structured outputs" do
          expect(entry.adapter_class_name).to eq("Raif::Llms::Bedrock")
          expect(entry.capabilities.fetch(:structured_outputs)).to be(true)
        end
      end

      it "has positive numeric pricing unless retired" do
        next if entry.retired?

        expect(entry.pricing.fetch(:input_per_million)).to be_a(Numeric)
        expect(entry.pricing.fetch(:input_per_million)).to be > 0
        expect(entry.pricing.fetch(:output_per_million)).to be_a(Numeric)
        expect(entry.pricing.fetch(:output_per_million)).to be > 0
      end

      # note documents promotional or otherwise unusual pricing; valid_until records when a
      # documented rate is scheduled to end. A past valid_until is deliberately NOT a failure
      # here: it is a /model-check finding for a human to re-verify, not a build break.
      it "has well-typed optional pricing annotations" do
        unknown = entry.pricing.keys - %i[input_per_million output_per_million cache_read_per_million note valid_until followed_by]
        expect(unknown).to be_empty, "unknown pricing keys: #{unknown.inspect}"

        note = entry.pricing[:note]
        expect(note).to be_a(String).and be_present if note

        valid_until = entry.pricing[:valid_until]
        expect(valid_until).to be_a(Date) if valid_until

        cache_read_rate = entry.pricing[:cache_read_per_million]
        expect(cache_read_rate).to be_a(Numeric).and be >= 0 if cache_read_rate
      end

      # Costs switch to followed_by after valid_until, so it needs the date, and
      # it declares a cached input rate exactly when the base rate does: otherwise
      # cached tokens would silently fall back to the adapter multiplier after the date.
      it "declares a complete follow-on rate when it declares one" do
        followed_by = entry.pricing[:followed_by]
        next unless followed_by

        expect(entry.pricing[:valid_until]).to be_a(Date)

        unknown = followed_by.keys - %i[input_per_million output_per_million cache_read_per_million]
        expect(unknown).to be_empty, "unknown followed_by keys: #{unknown.inspect}"

        expect(followed_by.fetch(:input_per_million)).to be_a(Numeric).and be > 0
        expect(followed_by.fetch(:output_per_million)).to be_a(Numeric).and be > 0
        expect(followed_by.key?(:cache_read_per_million)).to eq(entry.pricing.key?(:cache_read_per_million))
        expect(followed_by[:cache_read_per_million]).to be_a(Numeric).and be >= 0 if followed_by.key?(:cache_read_per_million)
      end

      it "has Date objects for whichever lifecycle dates it declares" do
        %i[added_on deprecated_on retirement_date].each do |field|
          value = entry.lifecycle.fetch(field)
          expect(value).to be_a(Date) if value
        end
      end

      it "has coherent lifecycle fields" do
        if entry.deprecated?
          retirement_date = entry.lifecycle.fetch(:retirement_date)
          expect(retirement_date).to be_present

          deprecated_on = entry.lifecycle.fetch(:deprecated_on)
          if deprecated_on
            expect(retirement_date).to be >= deprecated_on, "retirement_date #{retirement_date} precedes deprecated_on #{deprecated_on}"
          end
        end

        replacement = entry.lifecycle.fetch(:replacement_key)
        if replacement
          target = entries.find { |e| e.key == replacement }
          expect(target).to be_present, "replacement_key #{replacement} not found in manifest"
          expect(target).to be_active, "replacement for a deprecated model must be active" if entry.deprecated?

          # Raif::Llm#deprecation_message leads with "Use :<replacement_key> instead.", so a
          # cross-endpoint replacement would point a host app at the other OpenAI API, and a
          # migration note after it is easy to miss. Each endpoint of a dual-endpoint model
          # points at a replacement on its own API via an endpoint lifecycle override; see
          # gpt_5 in definitions/open_ai.rb.
          if entry.endpoint && target&.endpoint
            expect(target.endpoint).to eq(entry.endpoint),
              "#{entry.key} (#{entry.endpoint}) points replacement_key at #{replacement} (#{target.endpoint}); " \
              "override the endpoint lifecycle so each endpoint replaces onto its own API"
          end
        end
      end
    end
  end

  manifest.embedding_entries.each do |entry|
    describe entry.key.to_s do
      it "has required fields" do
        expect(entry.api_name).to be_present
        expect(entry.display_name).to be_present
        expect(entry.default_output_vector_size).to be_a(Integer)
        expect(Raif::ModelManifest::LIFECYCLE_STATUSES).to include(entry.lifecycle.fetch(:status))
      end

      it "has positive numeric pricing unless retired" do
        next if entry.retired?

        expect(entry.input_per_million).to be_a(Numeric)
        expect(entry.input_per_million).to be > 0
      end

      it "has Date objects for whichever lifecycle dates it declares" do
        %i[added_on deprecated_on retirement_date].each do |field|
          value = entry.lifecycle.fetch(field)
          expect(value).to be_a(Date) if value
        end
      end
    end
  end
end
