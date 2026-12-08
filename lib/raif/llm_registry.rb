# frozen_string_literal: true

module Raif
  def self.llm_registry
    @llm_registry ||= {}
  end

  # Registers each provider's default LLMs, in Raif::ModelManifest::ADAPTER_ORDER,
  # when Raif.config.<provider>_models_enabled is true. The engine calls it at boot.
  # A new provider needs a manifest file, its adapter in Raif::ModelManifest, and
  # its config switch; nothing in the engine.
  def self.register_default_llms!
    require "aws-sdk-bedrockruntime" if Raif.config.bedrock_models_enabled

    Raif::ModelManifest::ADAPTER_ORDER.each do |adapter_name|
      provider = Raif::ModelManifest::ADAPTER_PROVIDERS.fetch(adapter_name)
      next unless Raif.config.public_send("#{provider}_models_enabled")

      adapter = adapter_name.constantize
      Raif.default_llms.fetch(adapter, []).each do |llm_config|
        Raif.register_llm(adapter, **llm_config)
      end
    end
  end

  def self.register_llm(llm_class, llm_config)
    llm = llm_class.new(**llm_config)

    unless llm.valid?
      raise ArgumentError, "The LLM you tried to register is invalid: #{llm.errors.full_messages.join(", ")}"
    end

    key = llm.key.to_sym
    @llm_registry ||= {}
    @llm_registry[key] = llm_config.merge(llm_class: llm_class, key: key)
  end

  def self.llm(model_key)
    llm_config = llm_registry[model_key&.to_sym]

    if llm_config.nil?
      raise ArgumentError, "No LLM found for model key: #{model_key}. Available models: #{available_llm_keys.join(", ")}"
    end

    llm_class = llm_config[:llm_class]
    llm = llm_class.new(**llm_config.except(:llm_class))
    warn_if_deprecated(llm)
    llm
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

  def self.llm_config(model_key)
    llm_registry[model_key&.to_sym]
  end
end
