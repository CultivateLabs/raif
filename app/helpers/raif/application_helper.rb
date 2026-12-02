# frozen_string_literal: true

module Raif
  module ApplicationHelper
    include Pagy::Frontend if defined?(Pagy::Frontend)

    def raif_pagy_nav(pagy)
      html = if pagy.respond_to?(:series_nav)
        pagy.series_nav(:bootstrap)
      else
        pagy_bootstrap_nav(pagy)
      end

      html.respond_to?(:html_safe) ? html.html_safe : html
    end

    def format_task_response(task)
      if task.response_format_json? && task.raw_response.present?
        JSON.pretty_generate(JSON.parse(task.raw_response))
      else
        task.raw_response
      end
    rescue JSON::ParserError
      task.raw_response
    end

    def pretty_json(value)
      JSON.pretty_generate(JSON.parse(value))
    rescue StandardError
      value
    end

    # eval_judges: true for a judge model picker; other pickers leave out judge-only keys.
    def llm_model_options(selected: nil, eval_judges: false)
      options = Raif.available_llm_keys(eval_judges:).map do |key|
        config = Raif.llm_config(key)
        llm = config[:llm_class].new(**config.except(:llm_class))
        [llm.name, key.to_s]
      end.sort_by(&:first)

      options_for_select(options, selected&.to_s)
    end

    def llm_pricing_json
      pricing = {}
      Raif.available_llm_keys.each do |key|
        config = Raif.llm_config(key)
        next unless config

        pricing[key.to_s] = {
          input: config[:input_token_cost] || 0,
          output: config[:output_token_cost] || 0
        }
      end

      pricing.to_json
    end
  end
end
