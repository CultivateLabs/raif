# frozen_string_literal: true

# Per-class temperature, passed to Raif::Llm#chat as temperature:. nil (the default)
# falls back to the model's registered temperature:, then to
# Raif.config.default_llm_temperature, and otherwise leaves the field out of the request.
#
#   llm_temperature 0.2 # every model that accepts a temperature
#   llm_temperature nil # clears an inherited value
module Raif::Concerns::LlmTemperature
  extend ActiveSupport::Concern

  included do
    class_attribute :temperature, instance_writer: false, default: nil
  end

  class_methods do
    def llm_temperature(temperature)
      unless temperature.nil? || (temperature.is_a?(Numeric) && temperature.between?(0, 1))
        raise ArgumentError, "temperature must be nil or a number between 0 and 1"
      end

      self.temperature = temperature
    end
  end
end
