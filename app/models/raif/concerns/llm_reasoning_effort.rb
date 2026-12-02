# frozen_string_literal: true

# Per-class reasoning effort. The class resolves its own declaration and passes the
# result to Raif::Llm#chat as reasoning_effort:, where nil falls back to
# Raif.config.llm_reasoning_effort_defaults.
#
#   llm_reasoning_effort :low                                  # every model that accepts :low
#   llm_reasoning_effort google_gemini_4_carbon: :low          # named models only
#   llm_reasoning_effort :low, google_gemini_4_hydrogen: :high # both; the named entry wins
#   llm_reasoning_effort ->(model_key) { effort_for_this_run } # evaluated on the instance
#   llm_reasoning_effort nil                                   # clears an inherited declaration
#
# A named entry or a lambda result the model does not accept raises in Raif::Llm. The
# all-models level is instead skipped, with one warning, on a model that does not accept
# it, so one declaration can cover a roster that mixes providers.
module Raif::Concerns::LlmReasoningEffort
  extend ActiveSupport::Concern

  # Keyed by class rather than kept in a class_attribute, whose default every subclass
  # would share: each class gets its own warnings.
  WARNED = Concurrent::Set.new

  included do
    class_attribute :reasoning_effort_declaration, instance_writer: false, default: nil
  end

  class_methods do
    def llm_reasoning_effort(level = nil, per_key = nil, **keyword_per_key)
      if level.is_a?(Proc)
        raise ArgumentError, "llm_reasoning_effort takes a lambda on its own" if per_key || keyword_per_key.any?

        self.reasoning_effort_declaration = { lambda: level }.freeze
        return
      end

      if level.is_a?(Hash)
        raise ArgumentError, "llm_reasoning_effort takes either a level or a hash first, not both" if per_key

        level, per_key = nil, level
      end

      if per_key && keyword_per_key.any?
        raise ArgumentError, "llm_reasoning_effort takes the per-model levels either as a hash or as keywords, not both"
      end

      per_key = (per_key || keyword_per_key).to_h do |model_key, model_level|
        raise ArgumentError, "llm_reasoning_effort #{model_key}: nil is not a level" if model_level.nil?

        [Raif::ReasoningEffort.normalize_key(model_key), Raif::ReasoningEffort.normalize(model_level)]
      end
      level = Raif::ReasoningEffort.normalize(level)

      self.reasoning_effort_declaration = level.nil? && per_key.empty? ? nil : { all: level, per_key: per_key.freeze }.freeze
    end
  end

  def reasoning_effort_for(llm)
    declaration = reasoning_effort_declaration
    return if declaration.nil?

    if declaration[:lambda]
      lambda = declaration[:lambda]
      return Raif::ReasoningEffort.normalize(lambda.arity.zero? ? instance_exec(&lambda) : instance_exec(llm.key, &lambda))
    end

    check_reasoning_effort_declaration!(declaration)
    model_key = Raif::ReasoningEffort.normalize_key(llm.key)
    return declaration[:per_key][model_key] if declaration[:per_key].key?(model_key)

    level = declaration[:all]
    return if level.nil?
    return level if llm.accepts_reasoning_effort?(level)

    if WARNED.add?([self.class, model_key])
      Raif.logger.warn(
        "#{self.class.name || self.class.inspect}: #{model_key} does not accept reasoning effort #{level.inspect}, " \
          "so no level is sent from this class's declaration"
      )
    end
    nil
  end

private

  # Runs on the class's first resolve rather than at class load, because eager loading
  # happens before the registry is built. Checks every entry, so a bad one fails the
  # first run on any model instead of waiting for a run on the model it names. The
  # checked declaration is remembered in a plain class ivar, which subclasses do not
  # inherit, so a subclass or a later re-declaration is checked again.
  def check_reasoning_effort_declaration!(declaration)
    return if self.class.instance_variable_get(:@checked_reasoning_effort_declaration).equal?(declaration)

    declaration[:per_key].each do |model_key, level|
      accepted = Raif::ReasoningEffort.accepted_levels_for(model_key)
      if accepted.nil?
        raise ArgumentError, "#{self.class.name}.llm_reasoning_effort names #{model_key.inspect}, which is not a known model key"
      end

      next if accepted.include?(level)

      raise ArgumentError, "#{self.class.name}.llm_reasoning_effort: #{model_key} does not accept #{level.inspect}. " \
        "Accepted levels: #{accepted.any? ? accepted.join(", ") : "none declared"}"
    end

    self.class.instance_variable_set(:@checked_reasoning_effort_declaration, declaration)
  end
end
