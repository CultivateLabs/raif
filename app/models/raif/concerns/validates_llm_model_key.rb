# frozen_string_literal: true

# The key is checked only when it is set or changed, so a stored record whose
# model has since been retired or removed can still be saved; running it is what fails.
module Raif::Concerns::ValidatesLlmModelKey
  extend ActiveSupport::Concern

  included do
    validates :llm_model_key, presence: true
    validate :llm_model_key_registered, if: :llm_model_key_validation_needed?
  end

  def llm_model_key_validation_needed?
    new_record? || will_save_change_to_llm_model_key?
  end

private

  def llm_model_key_registered
    return if llm_model_key.blank? || Raif.available_llm_keys.map(&:to_s).include?(llm_model_key.to_s)

    if Raif.retired_llm_key?(llm_model_key)
      config = Raif.llm_config(llm_model_key, allow_retired: true)
      errors.add(:llm_model_key, Raif::Errors::RetiredModelError.sentence(llm_model_key, config, migration_note: false))
    else
      errors.add(:llm_model_key, :inclusion, value: llm_model_key)
    end
  end
end
