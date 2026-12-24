# frozen_string_literal: true

module Raif
  # The provider-neutral reasoning effort levels. Each model declares the subset it
  # accepts in its manifest capabilities (reasoning_effort_levels), and each adapter
  # maps a level to its own request field. nil means "no level from this source" and
  # is distinct from :none, which asks the provider to turn reasoning off.
  module ReasoningEffort
    LEVELS = [:none, :minimal, :low, :medium, :high, :xhigh, :max].freeze

    def self.normalize(value)
      return if value.nil?

      level = value.to_s.downcase.to_sym if value.is_a?(String) || value.is_a?(Symbol)
      return level if LEVELS.include?(level)

      raise ArgumentError, "Invalid reasoning effort #{value.inspect}. Must be one of: #{LEVELS.join(", ")}"
    end

    def self.normalize_key(key)
      key.to_s.to_sym
    end

    # The levels a model key accepts: the registered config when the key is registered,
    # else its manifest entry, so a key whose provider is not enabled on this machine still
    # validates. nil when the key is neither, which callers treat as a typo.
    def self.accepted_levels_for(model_key)
      key = normalize_key(model_key)
      capabilities = if (config = Raif.llm_config(key))
        config[:capabilities] || {}
      else
        Raif.model_manifest.llm_entries.find { |entry| entry.key == key }&.capabilities
      end
      return if capabilities.nil?

      Array(capabilities[:reasoning_effort_levels]).map { |level| level.to_s.downcase.to_sym }
    end

    # Levels for an error message, as symbols so that :none does not read as "no levels".
    def self.describe_levels(levels)
      levels.any? ? levels.map(&:inspect).join(", ") : "none declared"
    end

    # Hosts may write either string or symbol keys, so look up both.
    def self.lookup(hash, model_key)
      return if hash.blank?

      key = normalize_key(model_key)
      _, level = hash.find { |candidate, _| normalize_key(candidate) == key }
      normalize(level)
    end
  end
end
