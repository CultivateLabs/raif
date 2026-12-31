# frozen_string_literal: true

module Raif
  class << self
    attr_accessor :embedding_model_registry
  end

  def self.generate_embedding!(input, dimensions: nil)
    embedding_model = embedding_model(default_embedding_model_key.to_sym)
    embedding_model.generate_embedding!(input, dimensions:)
  end

  # The test model returns random vectors, so an eval that searches by embedding needs the configured one.
  def self.default_embedding_model_key
    Rails.env.test? && !running_evals? ? :raif_test_embedding_model : Raif.config.default_embedding_model_key
  end

  def self.register_embedding_model(embedding_model_class, embedding_model_config)
    embedding_model = embedding_model_class.new(**embedding_model_config)

    unless embedding_model.valid?
      raise ArgumentError, "The embedding model you tried to register is invalid: #{embedding_model.errors.full_messages.join(", ")}"
    end

    key = embedding_model.key.to_sym
    @embedding_model_registry ||= {}
    @embedding_model_registry[key] = embedding_model_config.merge(embedding_model_class: embedding_model_class, key: key)
  end

  def self.embedding_model(model_key)
    embedding_model_config = embedding_model_registry[model_key&.to_sym]

    if embedding_model_config.nil?
      raise ArgumentError, "No embedding model found for model key: #{model_key}. Available models: #{available_embedding_model_keys.join(", ")}"
    end

    embedding_model_class = embedding_model_config[:embedding_model_class]
    embedding_model_class.new(**embedding_model_config.except(:embedding_model_class))
  end

  def self.available_embedding_models
    embedding_model_registry.values
  end

  def self.available_embedding_model_keys
    embedding_model_registry.keys
  end

  def self.embedding_model_config(model_key)
    embedding_model_registry[model_key&.to_sym]
  end
end
