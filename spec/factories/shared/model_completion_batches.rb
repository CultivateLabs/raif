# frozen_string_literal: true

FactoryBot.define do
  factory :raif_model_completion_batch_anthropic, class: "Raif::ModelCompletionBatches::Anthropic" do
    llm_model_key { "anthropic_claude_4_5_haiku" }
    model_api_name { "claude-haiku-4-5" }
    status { "pending" }
  end

  factory :raif_model_completion_batch_open_ai_responses, class: "Raif::ModelCompletionBatches::OpenAi" do
    llm_model_key { "open_ai_responses_gpt_4o" }
    model_api_name { "gpt-4o" }
    status { "pending" }
  end

  factory :raif_model_completion_batch_open_ai_completions, class: "Raif::ModelCompletionBatches::OpenAi" do
    llm_model_key { "open_ai_gpt_4o" }
    model_api_name { "gpt-4o" }
    status { "pending" }
  end

  factory :raif_model_completion_batch_google, class: "Raif::ModelCompletionBatches::Google" do
    llm_model_key { "google_gemini_3_8_flash" }
    model_api_name { "gemini-3.8-flash" }
    status { "pending" }
  end

  factory :raif_model_completion_batch_x_ai, class: "Raif::ModelCompletionBatches::XAi" do
    llm_model_key { "x_ai_grok_4_3" }
    model_api_name { "grok-4.3" }
    status { "pending" }
  end

  factory :raif_model_completion_batch_mistral, class: "Raif::ModelCompletionBatches::Mistral" do
    llm_model_key { "mistral_large_4" }
    model_api_name { "mistral-large-4-0" }
    status { "pending" }
  end
end
