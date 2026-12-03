# frozen_string_literal: true

module Raif::Concerns::HasLlm
  extend ActiveSupport::Concern

  included do
    validates :llm_model_key, presence: true, inclusion: { in: ->{ Raif.available_llm_keys.map(&:to_s) } }

    before_validation -> do
      next unless llm_model_key.nil?

      self.llm_model_key = default_llm_model_key
      @llm_model_key_defaulted = true
    end
  end

  def default_llm_model_key
    Raif.config.default_llm_model_key
  end

  def llm_model_key=(value)
    @llm_model_key_defaulted = false
    super
  end

  # Whether validation filled llm_model_key in from #default_llm_model_key, rather than the caller setting it.
  def llm_model_key_defaulted?
    @llm_model_key_defaulted == true
  end

  def llm
    @llm = nil if @llm && @llm.key.to_s != llm_model_key.to_s
    @llm ||= Raif.llm(llm_model_key.to_sym)
  end
end
