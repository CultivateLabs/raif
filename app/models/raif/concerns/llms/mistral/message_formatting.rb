# frozen_string_literal: true

module Raif::Concerns::Llms::Mistral::MessageFormatting
  extend ActiveSupport::Concern

  def format_model_image_input_message(image_input)
    if image_input.source_type == :url
      { "type" => "image_url", "image_url" => image_input.url }
    elsif image_input.source_type == :file_content
      { "type" => "image_url", "image_url" => "data:#{image_input.content_type};base64,#{image_input.base64_data}" }
    else
      raise Raif::Errors::InvalidModelImageInputError, "Invalid model image input source type: #{image_input.source_type}"
    end
  end

  def format_model_file_input_message(file_input)
    if file_input.source_type == :url
      raise Raif::Errors::UnsupportedFeatureError, "#{self.class.name} does not support providing a file by URL"
    elsif file_input.source_type == :file_content
      {
        "type" => "document_url",
        "document_url" => "data:#{file_input.content_type};base64,#{file_input.base64_data}",
        "document_name" => file_input.filename
      }
    else
      raise Raif::Errors::InvalidModelFileInputError, "Invalid model file input source type: #{file_input.source_type}"
    end
  end

  def format_tool_call_message(tool_call)
    {
      "type" => "function.call",
      "tool_call_id" => tool_call["provider_tool_call_id"],
      "name" => tool_call["name"],
      "arguments" => JSON.generate(tool_call["arguments"])
    }
  end

  def format_tool_call_result_message(tool_call_result)
    {
      "type" => "function.result",
      "tool_call_id" => tool_call_result["provider_tool_call_id"],
      "result" => tool_call_result["result"].is_a?(String) ? tool_call_result["result"] : JSON.generate(tool_call_result["result"])
    }
  end
end
