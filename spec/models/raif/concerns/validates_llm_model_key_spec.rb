# frozen_string_literal: true

require "rails_helper"

RSpec.describe "llm_model_key validation" do
  let(:retired_key) { "raif_test_llm" }
  let(:retirement_message) { "Raif model :raif_test_llm was retired on 2026-11-30. Use :raif_new_llm instead." }
  let(:creator) { FB.create(:raif_test_user) }

  def retire!
    retire_llm_key(retired_key, replacement_key: :raif_new_llm, migration_note: "Not in validation messages.")
  end

  describe "new records on a retired key" do
    it "rejects a conversation with the retirement sentence" do
      retire!
      conversation = FB.build(:raif_conversation, creator: creator, llm_model_key: retired_key)

      expect(conversation).not_to be_valid
      expect(conversation.errors[:llm_model_key]).to eq([retirement_message])
    end

    it "rejects a model completion with the retirement sentence" do
      retire!
      model_completion = Raif::ModelCompletion.new(response_format: "text", llm_model_key: retired_key, model_api_name: "raif-test-llm")

      expect(model_completion).not_to be_valid
      expect(model_completion.errors[:llm_model_key]).to eq([retirement_message])
    end

    it "rejects a native tool calling agent with the retirement sentence instead of raising" do
      retire!
      agent = FB.build(:raif_native_tool_calling_agent, llm_model_key: retired_key)

      expect(agent).not_to be_valid
      expect(agent.errors[:llm_model_key]).to eq([retirement_message])
    end

    it "makes Task.run report the invalid record and return the unsaved task" do
      retire!
      expect(Rails.error).to receive(:report).with(
        an_instance_of(ActiveRecord::RecordInvalid).and(having_attributes(message: /#{Regexp.escape(retirement_message)}/)),
        hash_including(handled: true)
      )

      task = nil
      expect { task = Raif::TestTask.run(creator: creator, llm_model_key: retired_key) }.not_to change(Raif::Task, :count)
      expect(task).to be_new_record
    end
  end

  describe "existing records whose key was retired after creation" do
    it "saves a conversation, task, native tool calling agent and model completion without changing the key" do
      conversation = FB.create(:raif_conversation, creator: creator, llm_model_key: retired_key)
      task = FB.create(:raif_test_task, creator: creator, llm_model_key: retired_key)
      agent = FB.create(:raif_native_tool_calling_agent, llm_model_key: retired_key)
      model_completion = Raif::ModelCompletion.create!(response_format: "text", llm_model_key: retired_key, model_api_name: "raif-test-llm")
      retire!

      expect(Raif::Conversation.find(conversation.id).update(system_prompt: "Updated")).to be(true)
      expect(Raif::Task.find(task.id).update(prompt: "Updated")).to be(true)
      expect(Raif::Agent.find(agent.id).update(task: "Updated")).to be(true)
      expect(Raif::ModelCompletion.find(model_completion.id).update(raw_response: "Updated")).to be(true)
    end

    it "rejects changing an existing record's key to a retired key" do
      conversation = FB.create(:raif_conversation, creator: creator, llm_model_key: "open_ai_gpt_4o")
      agent = FB.create(:raif_native_tool_calling_agent, llm_model_key: "open_ai_gpt_4o")
      retire!

      conversation.llm_model_key = retired_key
      agent.llm_model_key = retired_key

      expect(conversation).not_to be_valid
      expect(conversation.errors[:llm_model_key]).to eq([retirement_message])
      expect(agent).not_to be_valid
      expect(agent.errors[:llm_model_key]).to eq([retirement_message])
    end
  end

  describe "unknown keys" do
    it "keeps the inclusion message" do
      conversation = FB.build(:raif_conversation, creator: creator, llm_model_key: "raif_unknown_llm")

      expect(conversation).not_to be_valid
      expect(conversation.errors[:llm_model_key]).to eq(["is not included in the list"])
    end

    it "rejects a native tool calling agent with the inclusion message instead of raising" do
      agent = FB.build(:raif_native_tool_calling_agent, llm_model_key: "raif_unknown_llm")

      expect(agent).not_to be_valid
      expect(agent.errors[:llm_model_key]).to eq(["is not included in the list"])
    end
  end
end
