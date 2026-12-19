# frozen_string_literal: true

require "rails_helper"

# Every batch adapter completes a successful entry through
# SupportsBatchInference#complete_batch_entry!, which runs the synchronous path's
# response check. Each case is a result the provider reports as successful whose
# response is not a usable answer.
RSpec.describe Raif::Concerns::Llms::SupportsBatchInference, "#complete_batch_entry!" do
  def build_entry(key)
    llm = Raif.llm(key.to_sym)
    completion = Raif::ModelCompletion.create!(
      llm_model_key: key,
      model_api_name: llm.api_name,
      response_format: "text",
      messages: [{ "role" => "user", "content" => "Hello" }],
      max_completion_tokens: 1000
    )
    [llm, completion]
  end

  def expect_failed(completion, error_class)
    completion.reload
    expect(completion).to be_failed
    expect(completion).not_to be_completed
    expect(completion.failure_error).to eq(error_class.name)
  end

  usage_anthropic = { "input_tokens" => 10, "output_tokens" => 0 }

  {
    "anthropic_claude_4_5_haiku" => {
      blank: { "result" => { "type" => "succeeded", "message" => {
        "id" => "msg_1", "content" => [], "stop_reason" => "end_turn", "usage" => usage_anthropic
      } } },
      unusable: [
        Raif::Errors::RefusalError,
        { "result" => { "type" => "succeeded", "message" => {
          "id" => "msg_1", "content" => [], "stop_reason" => "refusal", "usage" => usage_anthropic
        } } }
      ]
    },
    "open_ai_responses_gpt_4o" => {
      blank: { "response" => { "status_code" => 200, "body" => {
        "id" => "resp_1", "status" => "completed", "output" => [],
        "usage" => { "input_tokens" => 10, "output_tokens" => 0, "total_tokens" => 10 }
      } } },
      unusable: [
        Raif::Errors::TruncatedResponseError,
        { "response" => { "status_code" => 200, "body" => {
          "id" => "resp_1", "status" => "incomplete", "incomplete_details" => { "reason" => "max_output_tokens" }, "output" => [],
          "usage" => { "input_tokens" => 10, "output_tokens" => 1000, "total_tokens" => 1010 }
        } } }
      ]
    },
    "google_gemini_3_8_flash" => {
      blank: { "response" => {
        "candidates" => [{ "content" => { "role" => "model", "parts" => [] }, "finishReason" => "STOP" }],
        "usageMetadata" => { "promptTokenCount" => 10, "candidatesTokenCount" => 0, "totalTokenCount" => 10 }
      } },
      unusable: [
        Raif::Errors::RefusalError,
        { "response" => {
          "candidates" => [{ "content" => { "role" => "model", "parts" => [] }, "finishReason" => "SAFETY" }],
          "usageMetadata" => { "promptTokenCount" => 10, "candidatesTokenCount" => 0, "totalTokenCount" => 10 }
        } }
      ]
    },
    "x_ai_grok_4_7" => {
      blank: { "batch_request_id" => "a", "batch_result" => { "response" => { "chat_get_completion" => {
        "id" => "chat_1", "choices" => [{ "message" => { "role" => "assistant", "content" => "" }, "finish_reason" => "stop" }],
        "usage" => { "prompt_tokens" => 10, "completion_tokens" => 0, "total_tokens" => 10 }
      } } } },
      unusable: [
        Raif::Errors::TruncatedResponseError,
        { "batch_request_id" => "a", "batch_result" => { "response" => { "chat_get_completion" => {
          "id" => "chat_1", "choices" => [{ "message" => { "role" => "assistant", "content" => "" }, "finish_reason" => "length" }],
          "usage" => { "prompt_tokens" => 10, "completion_tokens" => 1000, "total_tokens" => 1010 }
        } } } }
      ]
    }
  }.each do |key, cases|
    context key do
      it "fails a blank entry instead of completing it" do
        llm, completion = build_entry(key)

        llm.apply_batch_result(completion, cases[:blank])

        expect_failed(completion, Raif::Errors::BlankResponseError)
      end

      it "fails an entry the synchronous path would reject" do
        llm, completion = build_entry(key)
        error_class, result = cases[:unusable]

        llm.apply_batch_result(completion, result)

        expect_failed(completion, error_class)
      end
    end
  end
end
