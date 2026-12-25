# frozen_string_literal: true

require "rails_helper"

# A MySQL `text` column holds 65,535 bytes. 22,000 three-byte characters are over
# that limit while being well under it in characters.
RSpec.describe "Prompts and responses over 64 KB" do
  let(:creator) { FB.create(:raif_test_user) }
  let(:long_text) { "\u20AC" * 22_000 }

  it "saves a task's full response" do
    stub_raif_task(Raif::TestTask) { long_text }

    task = Raif::TestTask.run(creator: creator)

    expect(task.reload).to be_completed
    expect(task.raw_response).to eq(long_text)
    expect(task.raif_model_completion.reload.raw_response).to eq(long_text)
  end

  it "saves a task's full prompt and system prompt" do
    allow_any_instance_of(Raif::TestTask).to receive(:build_prompt).and_return(long_text)
    allow_any_instance_of(Raif::TestTask).to receive(:build_system_prompt).and_return(long_text)
    stub_raif_task(Raif::TestTask) { "A joke" }

    task = Raif::TestTask.run(creator: creator)

    expect(task.reload).to be_completed
    expect(task).to have_attributes(prompt: long_text, system_prompt: long_text)
  end

  it "saves a conversation entry's full user message and response" do
    conversation = FB.create(:raif_conversation, creator: creator)
    stub_raif_conversation(conversation) { long_text }
    entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator, user_message: long_text)

    # Stubbed because it renders the whole message again for every chunk.
    allow(entry).to receive(:broadcast_replace_to)

    entry.process_entry!

    expect(entry.reload).to be_completed
    expect(entry).to have_attributes(user_message: long_text, raw_response: long_text, model_response_message: long_text)
  end
end
