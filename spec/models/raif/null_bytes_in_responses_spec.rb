# frozen_string_literal: true

require "rails_helper"

# PostgreSQL rejects a null byte in a text or jsonb column. MySQL stores it.
RSpec.describe "Null bytes in a model response" do
  let(:creator) { FB.create(:raif_test_user) }
  let(:response) { "The caf\u0000\u00E9 opens at 9.\u0000" }

  it "completes a task and keeps the rest of its response" do
    stub_raif_task(Raif::TestTask) { response }

    task = Raif::TestTask.run(creator: creator)

    expect(task.reload).to have_attributes(completed?: true, raw_response: "The caf\u00E9 opens at 9.")
    expect(task.raif_model_completion.reload).to have_attributes(completed?: true, raw_response: "The caf\u00E9 opens at 9.")
  end

  it "completes a conversation entry and keeps the rest of its response" do
    conversation = FB.create(:raif_conversation, creator: creator)
    stub_raif_conversation(conversation) { response }
    entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator)

    entry.process_entry!

    expect(entry.reload).to have_attributes(completed?: true, model_response_message: "The caf\u00E9 opens at 9.")
  end

  it "strips them from the tool calls, the citations and the response array, whatever the nesting" do
    completion = FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm")

    completion.update!(
      response_tool_calls: [{ "name" => "fetch_url", "arguments" => { "url" => "https://example.com/a\u0000b", "tags" => ["x\u0000", 1, nil] } }],
      citations: [{ "title" => "A \u0000page", "url" => "https://example.com" }],
      response_array: [{ "type" => "text", "text" => "a\u0000b" }]
    )

    expect(Raif::ModelCompletion.find(completion.id)).to have_attributes(
      response_tool_calls: [{ "name" => "fetch_url", "arguments" => { "url" => "https://example.com/ab", "tags" => ["x", 1, nil] } }],
      citations: [{ "title" => "A page", "url" => "https://example.com" }],
      response_array: [{ "type" => "text", "text" => "ab" }]
    )
  end

  it "keeps other control characters and an unset tool call list" do
    completion = FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm")

    completion.update!(raw_response: "a\tb\nc", response_tool_calls: nil)

    expect(Raif::ModelCompletion.find(completion.id)).to have_attributes(raw_response: "a\tb\nc", response_tool_calls: nil)
  end
end
