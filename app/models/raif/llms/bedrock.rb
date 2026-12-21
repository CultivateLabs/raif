# frozen_string_literal: true

class Raif::Llms::Bedrock < Raif::Llm
  include Raif::Concerns::Llms::Bedrock::MessageFormatting
  include Raif::Concerns::Llms::Bedrock::ToolFormatting
  include Raif::Concerns::Llms::Bedrock::ResponseToolCalls
  include Raif::Concerns::Llms::NativeJsonResponseValidation

  # Cross-region inference profile prefixes. A manifest api_name that already
  # starts with one names its profile, as global-only models such as Claude
  # Sonnet 5.5 must, so the configured prefix is not added.
  INFERENCE_PROFILE_PREFIXES = %w[global us us-gov eu apac jp au ca].freeze

  def self.prompt_tokens_include_cached_tokens?
    false
  end

  def self.cache_read_input_token_cost_multiplier
    0.1
  end

  def self.cache_creation_input_token_cost_multiplier
    1.25
  end

  def perform_model_completion!(model_completion, &block)
    model_completion.model_api_name = resolve_model_api_name(model_completion.model_api_name)

    params = build_request_parameters(model_completion)

    if model_completion.stream_response?
      with_streaming_chunk_handler(model_completion, block) do |handler|
        bedrock_client.converse_stream(params) do |stream|
          stream.on_error_event do |event|
            raise Raif::Errors::StreamingError.new(
              message: event.error_message,
              type: event.event_type,
              code: event.error_code,
              event: event
            )
          end

          stream.on_event do |event|
            handler.call(event)
          end
        end
      end
    else
      response = bedrock_client.converse(params)
      update_model_completion(model_completion, response)
    end

    # Not in update_model_completion: a stream reports usage in a metadata event after
    # message_stop, and raising at message_stop would save the completion with zero tokens.
    validate_native_json_response!(model_completion)

    model_completion
  end

private

  def refusal_finish_reasons
    ["guardrail_intervened", "content_filtered"]
  end

  def bedrock_client
    @bedrock_client ||= begin
      client_options = {
        region: Raif.config.aws_bedrock_region,
        max_attempts: 1
      }

      client_options[:http_read_timeout] = Raif.config.request_read_timeout if Raif.config.request_read_timeout
      client_options[:http_open_timeout] = Raif.config.request_open_timeout if Raif.config.request_open_timeout

      Aws::BedrockRuntime::Client.new(client_options)
    end
  end

  # Bedrock raises its own error classes rather than Faraday's, so none of the config defaults
  # match. Named individually rather than by their ServiceError base class, which also covers
  # ValidationException and AccessDeniedException - errors no amount of waiting fixes.
  def retriable_exceptions
    super + [
      Aws::BedrockRuntime::Errors::ThrottlingException,
      Aws::BedrockRuntime::Errors::ServiceUnavailableException,
      Aws::BedrockRuntime::Errors::InternalServerException,
      Aws::BedrockRuntime::Errors::ModelTimeoutException,
      Aws::BedrockRuntime::Errors::ModelNotReadyException,
      Seahorse::Client::NetworkingError
    ]
  end

  def update_model_completion(model_completion, resp, persist: true)
    return if resp.nil?

    model_completion.raw_response = if model_completion.response_format_json?
      extract_json_response(resp, model_completion)
    else
      extract_text_response(resp)
    end

    model_completion.response_finish_reason = resp.stop_reason
    model_completion.response_array = resp.output.message.content
    model_completion.response_tool_calls = extract_response_tool_calls(resp)
    model_completion.completion_tokens = resp.usage.output_tokens
    model_completion.prompt_tokens = resp.usage.input_tokens
    model_completion.total_tokens = resp.usage.total_tokens
    model_completion.cache_read_input_tokens = resp.usage.try(:cache_read_input_tokens)
    model_completion.cache_creation_input_tokens = resp.usage.try(:cache_write_input_tokens)
    model_completion.save! if persist
  end

  def build_request_parameters(model_completion)
    # The AWS Bedrock SDK requires symbols for keys
    messages_param = model_completion.messages.map(&:deep_symbolize_keys)
    replace_tmp_base64_data_with_bytes(messages_param)

    inference_config = { max_tokens: model_completion.max_completion_tokens || 8192 }
    inference_config[:temperature] = (model_completion.temperature || default_temperature).to_f if supports_temperature?

    params = {
      model_id: model_completion.model_api_name,
      inference_config: inference_config,
      messages: messages_param
    }

    params[:system] = [{ text: model_completion.system_prompt }] if model_completion.system_prompt.present?

    if supports_native_tool_use?
      tools = build_tools_parameter(model_completion)
      params[:tool_config] = tools unless tools.blank?

      if model_completion.tool_choice == "required"
        params[:tool_config][:tool_choice] = build_required_tool_choice
      elsif model_completion.tool_choice.present?
        tool_klass = model_completion.tool_choice.constantize
        params[:tool_config][:tool_choice] = build_forced_tool_choice(tool_klass.tool_name)
      end
    end

    if use_native_structured_outputs?(model_completion)
      # Bedrock's Converse API exposes structured outputs as
      # outputConfig.textFormat (snake_cased to output_config / text_format
      # in the Ruby SDK). The schema must be a JSON-encoded *string* and is
      # nested inside `structure.json_schema`. See
      # https://docs.aws.amazon.com/bedrock/latest/userguide/structured-output.html
      #
      # The schema goes through the Anthropic transformer because Bedrock does
      # not validate it itself -- it forwards the Anthropic validator's message
      # verbatim ("The model returned the following errors:
      # output_config.format.schema: ..."), so the same strict subset applies.
      params[:output_config] = {
        text_format: {
          type: "json_schema",
          structure: {
            json_schema: {
              name: "json_response_schema",
              description: "Generate a structured JSON response based on the provided schema.",
              schema: JSON.generate(Raif::Llms::Anthropic::StrictSchemaTransformer.call(model_completion.json_response_schema))
            }
          }
        }
      }

      # The OpenAI GPT model cards on Bedrock call for this flag alongside output_config.
      params[:additional_model_request_fields] = { text: { format: { strict: true } } } if supports_strict_structured_outputs?

      model_completion.response_format_parameter = "json_schema"
    end

    if model_completion.bedrock_prompt_caching_enabled
      cache_point = { cache_point: { type: "default" } }
      params[:system] << cache_point if params[:system].present?
      messages_param.last[:content] << cache_point.dup if messages_param.last.present?
    end

    params
  end

  def supports_structured_outputs?
    provider_settings.fetch(:supports_structured_outputs, false)
  end

  def use_native_structured_outputs?(model_completion)
    return false unless supports_structured_outputs?
    return false unless model_completion.response_format_json?
    return false if model_completion.json_response_schema.blank?

    true
  end

  def replace_tmp_base64_data_with_bytes(messages)
    # The AWS Bedrock SDK requires data sent as bytes (and doesn't support base64 like everyone else)
    # The ModelCompletion stores the messages as JSON though, so it can't be raw bytes.
    # We store the image data as base64, so we need to convert that to bytes before sending to AWS.
    messages.each do |message|
      message[:content].each do |content|
        next unless content[:image] || content[:document]

        type_key = content[:image] ? :image : :document
        base64_data = content[type_key][:source].delete(:tmp_base64_data)
        content[type_key][:source][:bytes] = Base64.strict_decode64(base64_data)
      end
    end
  end

  def extract_text_response(resp)
    message = resp.output.message

    # Find the first text content block
    text_block = message.content&.find do |content|
      content.respond_to?(:text) && content.text.present?
    end

    text_block&.text
  end

  def extract_json_response(resp, model_completion = nil)
    # Get the message from the response object
    message = resp.output.message

    return extract_text_response(resp) if message.content.nil?

    # Look for tool_use blocks in the content array
    tool_response = message.content.find do |content|
      content.respond_to?(:tool_use) && content.tool_use.present? && content.tool_use.name == "json_response"
    end

    if tool_response&.tool_use
      input = Raif::Llms::SyntheticJsonResponseToolInputNormalizer.call(
        input: tool_response.tool_use.input,
        schema: model_completion&.json_response_schema
      )
      return JSON.generate(input) if input
    end

    extract_text_response(resp)
  end

  def streaming_chunk_handler(model_completion, &block)
    return unless model_completion.stream_response?

    streaming_response = Raif::StreamingResponses::Bedrock.new
    accumulated_delta = ""
    save_state = build_streaming_save_state(model_completion)
    llm = self

    handler = proc do |event|
      save_state.pending!
      delta, finish_reason = streaming_response.process_streaming_event(event.class, event)
      accumulated_delta += delta if delta.present?

      if accumulated_delta.length >= Raif.config.streaming_update_chunk_size_threshold || finish_reason.present?
        persist_streaming_completion(
          model_completion,
          streaming_response.current_response,
          save_state,
          terminal: finish_reason.present?
        )

        if accumulated_delta.present?
          block.call(model_completion, accumulated_delta, event)
          accumulated_delta = ""
        end
      end
    rescue StandardError
      persist_streaming_completion_safely(model_completion, streaming_response.current_response, save_state)
      raise
    end

    handler.define_singleton_method(:finish) do
      llm.send(:persist_streaming_completion, model_completion, streaming_response.current_response, save_state, terminal: true)
    end
    handler
  end

  def resolve_model_api_name(model_api_name)
    api_name = model_api_name.to_s
    prefix = Raif.config.aws_bedrock_model_name_prefix.to_s.presence

    return api_name if prefix.blank?
    return api_name if api_name.start_with?("#{prefix}.")

    if api_name.start_with?(*INFERENCE_PROFILE_PREFIXES.map { |profile| "#{profile}." })
      Raif.logger.debug(
        "Raif: #{api_name} names its own inference profile; aws_bedrock_model_name_prefix #{prefix.inspect} is not applied."
      )
      return api_name
    end

    # Some Bedrock model IDs are provider IDs (not inference profile IDs),
    # so they should not be prefixed.
    return api_name if api_name.start_with?("openai.gpt-oss-")
    return api_name if api_name.start_with?("deepseek.")

    "#{prefix}.#{api_name}"
  end

end
