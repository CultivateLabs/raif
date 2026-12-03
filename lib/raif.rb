# frozen_string_literal: true

require "raif/version"
require "raif/languages"
require "raif/engine"
require "raif/configuration"
require "raif/errors"
require "raif/reasoning_effort"
# Initializer-facing: hosts reference these while config/initializers run,
# before the engine's app/ autoload paths are available.
require "raif/archive_partition"
require "raif/archive_storage/file_system"
require "raif/utils"
require "raif/llm_registry"
require "raif/embedding_model_registry"
require "raif/default_models"
require "raif/json_schema_builder"
require "raif/migration_checker"
require "raif/evals_database"
require "raif/messages"
require "raif/prompt_diff"
require "raif/prompt_studio_comparison_builder"
require "raif/token_estimator"

require "faraday"
require "diff/lcs"
require "event_stream_parser"
require "json-schema"
require "loofah"
require "pagy"
require "reverse_markdown"
require "turbo-rails"

module Raif
  class << self
    attr_accessor :configuration

    attr_writer :logger
  end

  def self.config
    @configuration ||= Raif::Configuration.new
  end

  def self.configure
    yield(config)
  end

  def self.logger
    @logger ||= Rails.logger
  end

  def self.running_evals?
    ENV["RAIF_RUNNING_EVALS"] == "true"
  end

  def self.default_request_options
    {
      open_timeout: config.request_open_timeout,
      read_timeout: config.request_read_timeout,
      write_timeout: config.request_write_timeout
    }.compact
  end
end
