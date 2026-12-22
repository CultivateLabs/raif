# frozen_string_literal: true

module Raif
  def self.llm_registry
    @llm_registry ||= {}
  end

  # Retired manifest models, kept out of llm_registry so nothing offers or
  # validates them. Reached only through the allow_retired: lookups.
  def self.retired_llm_registry
    @retired_llm_registry ||= {}
  end

  # Registration order follows Raif::ModelManifest::ADAPTER_ORDER, so the registry
  # keeps the same key order whichever providers are enabled.
  def self.register_default_llms!
    require "aws-sdk-bedrockruntime" if Raif.config.bedrock_models_enabled

    Raif::ModelManifest::ADAPTER_ORDER.each do |adapter_name|
      provider = Raif::ModelManifest::ADAPTER_PROVIDERS.fetch(adapter_name)
      next unless Raif.config.public_send("#{provider}_models_enabled")

      adapter = adapter_name.constantize
      Raif.default_llms.fetch(adapter, []).each do |llm_config|
        Raif.register_llm(adapter, **llm_config)
      end
      Raif.default_retired_llms.fetch(adapter, []).each do |llm_config|
        Raif.register_retired_llm(adapter, **llm_config)
      end
    end
  end

  def self.register_llm(llm_class, llm_config)
    key, config = validated_llm_config(llm_class, llm_config)
    @llm_registry ||= {}
    @llm_registry[key] = config
  end

  def self.register_retired_llm(llm_class, llm_config)
    key, config = validated_llm_config(llm_class, llm_config)
    @retired_llm_registry ||= {}
    @retired_llm_registry[key] = config
  end

  def self.validated_llm_config(llm_class, llm_config)
    llm = llm_class.new(**llm_config)

    unless llm.valid?
      raise ArgumentError, "The LLM you tried to register is invalid: #{llm.errors.full_messages.join(", ")}"
    end

    key = llm.key.to_sym
    [key, llm_config.merge(llm_class: llm_class, key: key)]
  end
  private_class_method :validated_llm_config

  # @param model_key [Symbol, String]
  # @param allow_retired [Boolean] also resolve a key that is only in Raif.retired_llm_registry.
  #   The instance is for collecting and costing batches and completions made before the
  #   model's retirement, not for new requests: the provider may no longer serve the model.
  # @raise [Raif::Errors::RetiredModelError] when the key is retired and allow_retired is false
  # @raise [ArgumentError] when the key is in neither registry
  def self.llm(model_key, allow_retired: false)
    llm_config = llm_registry[model_key&.to_sym]

    if llm_config.nil?
      retired_config = retired_llm_registry[model_key&.to_sym]
      raise Raif::Errors::RetiredModelError.for(model_key, retired_config) if retired_config && !allow_retired

      llm_config = retired_config
    end

    if llm_config.nil?
      raise ArgumentError, "No LLM found for model key: #{model_key}. Available models: #{available_llm_keys.join(", ")}"
    end

    llm_class = llm_config[:llm_class]
    llm = llm_class.new(**llm_config.except(:llm_class))
    warn_if_deprecated(llm)
    llm
  end

  def self.registered_llm_key?(model_key)
    llm_registry.key?(model_key&.to_sym)
  end

  def self.retired_llm_key?(model_key)
    !registered_llm_key?(model_key) && retired_llm_registry.key?(model_key&.to_sym)
  end

  # @raise [Raif::Errors::RetiredModelError] when the key is retired
  def self.ensure_llm_key_not_retired!(model_key)
    return unless retired_llm_key?(model_key)

    raise Raif::Errors::RetiredModelError.for(model_key, llm_config(model_key, allow_retired: true))
  end

  def self.warn_if_deprecated(llm)
    return unless llm.deprecated?

    @deprecation_warnings_issued ||= {}
    return if @deprecation_warnings_issued[llm.key]

    @deprecation_warnings_issued[llm.key] = true
    Raif.logger.warn(llm.deprecation_message)
  end

  def self.reset_deprecation_warnings!
    @deprecation_warnings_issued = {}
  end

  def self.available_llms
    llm_registry.values
  end

  # eval_judges: false leaves out keys that serve only Raif::Evals::LlmJudge tasks (see
  # Raif::Llm.eval_judge_only?): pass it wherever a key is offered or validated as a model for
  # ordinary tasks. The default stays inclusive because task and completion validations use it.
  def self.available_llm_keys(eval_judges: true)
    return llm_registry.keys if eval_judges

    llm_registry.reject { |_key, config| config[:llm_class].eval_judge_only? }.keys
  end

  # @param allow_retired [Boolean] fall back to Raif.retired_llm_registry, for readers of
  #   past work such as cost calculation. Off by default, so retired keys stay unusable.
  def self.llm_config(model_key, allow_retired: false)
    key = model_key&.to_sym
    llm_registry[key] || (retired_llm_registry[key] if allow_retired)
  end
end
