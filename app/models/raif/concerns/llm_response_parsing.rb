# frozen_string_literal: true

module Raif::Concerns::LlmResponseParsing
  extend ActiveSupport::Concern

  ASCII_CONTROL_CHARS = /[\x00-\x1f\x7f]/

  included do
    normalizes :raw_response, with: ->(text){ text&.strip }

    enum :response_format, Raif::Llm.valid_response_formats, prefix: true

    validates :response_format, presence: true, inclusion: { in: response_formats.keys }

    class_attribute :allowed_tags
    class_attribute :allowed_attributes
  end

  class_methods do
    def llm_response_format(format)
      raise ArgumentError, "response_format must be one of: #{response_formats.keys.join(", ")}" unless response_formats.keys.include?(format.to_s)

      after_initialize -> { self.response_format = format }, if: :new_record?
    end

    def llm_response_allowed_tags(tags)
      self.allowed_tags = tags
    end

    def llm_response_allowed_attributes(attributes)
      self.allowed_attributes = attributes
    end
  end

  # Parses the response from the LLM into a structured format, based on the response_format.
  # If the response format is JSON, it will be parsed using JSON.parse.
  # If the response format is HTML, it will be sanitized via ActionController::Base.helpers.sanitize.
  #
  # The parse is cached until raw_response changes, as it does while streaming
  # and on a re-run.
  #
  # @return [Object] The parsed response.
  def parsed_response(force_reparse: false)
    return if raw_response.blank?
    return @parsed_response if @parsed_response.present? && !force_reparse && @parsed_raw_response == raw_response

    source = raw_response.dup
    @parsed_response = if response_format_json?
      parse_json_response
    elsif response_format_html?
      parse_html_response
    else
      raw_response.strip
    end
    @parsed_raw_response = source
    @parsed_response
  end

  def parse_json_response
    json = raw_response.gsub(/#{ASCII_CONTROL_CHARS}|^```json|```$/, "").strip

    raise JSON::ParserError, "Invalid JSON" if json.blank?

    JSON.parse(json)
  end

  def parse_html_response
    html = raw_response.strip.gsub("```html", "").chomp("```")

    html_with_converted_links = Raif::Utils::HtmlFragmentProcessor.convert_markdown_links_to_html(html)
    Raif::Utils::HtmlFragmentProcessor.clean_html_fragment(
      html_with_converted_links,
      allowed_tags: allowed_tags,
      allowed_attributes: allowed_attributes
    )
  end

end
