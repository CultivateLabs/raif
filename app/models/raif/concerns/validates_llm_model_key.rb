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
      # A fragment, as full_messages puts the attribute name in front of it.
      details = Raif::Llm.retirement_details(retirement_date: config[:retirement_date], replacement_key: config[:replacement_key])
      errors.add(:llm_model_key, details.strip)
    else
      errors.add(:llm_model_key, :inclusion, value: llm_model_key)
    end
  end
end
