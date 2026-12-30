# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_conversations
#
#  id                         :bigint           not null, primary key
#  available_model_tools      :jsonb            not null
#  available_user_tools       :jsonb            not null
#  config                     :jsonb            not null
#  conversation_entries_count :integer          default(0), not null
#  creator_type               :string           not null
#  generating_entry_response  :boolean          default(FALSE), not null
#  latest_entry_at            :datetime
#  llm_messages_max_length    :integer
#  llm_model_key              :string           not null
#  requested_language_key     :string
#  response_format            :integer          default("text"), not null
#  source_type                :string
#  subject_type               :string
#  system_prompt              :text
#  type                       :string           not null
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  creator_id                 :bigint           not null
#  source_id                  :bigint
#  subject_id                 :bigint
#
# Indexes
#
#  index_raif_conversations_on_created_at  (created_at)
#  index_raif_conversations_on_creator     (creator_type,creator_id)
#  index_raif_conversations_on_source      (source_type,source_id)
#  index_raif_conversations_on_subject     (subject_type,subject_id)
#
require "rails_helper"

RSpec.describe Raif::Conversation, type: :model do
  let(:creator) { Raif::TestUser.create!(email: "test@example.com") }

  describe "associations" do
    it "belongs to a polymorphic source" do
      source_record = Raif::TestUser.create!(email: "source@example.com")
      conversation = FB.create(:raif_conversation, creator: creator, source: source_record)

      expect(conversation.source).to eq(source_record)
      expect(conversation.source_type).to eq("Raif::TestUser")
      expect(conversation.source_id).to eq(source_record.id)
    end

    it "allows source to be nil" do
      conversation = FB.create(:raif_conversation, creator: creator, source: nil)

      expect(conversation.source).to be_nil
      expect(conversation).to be_valid
    end

    it "belongs to a polymorphic subject" do
      subject_record = Raif::TestUser.create!(email: "subject@example.com")
      conversation = FB.create(:raif_conversation, creator: creator, subject: subject_record)

      expect(conversation.subject).to eq(subject_record)
      expect(conversation.subject_type).to eq("Raif::TestUser")
      expect(conversation.subject_id).to eq(subject_record.id)
    end

    it "allows subject to be nil" do
      conversation = FB.create(:raif_conversation, creator: creator, subject: nil)

      expect(conversation.subject).to be_nil
      expect(conversation).to be_valid
    end
  end

  describe "config" do
    it "defaults to an empty hash" do
      conversation = FB.build(:raif_conversation, creator: creator)
      expect(conversation.config).to eq({})
    end

    it "persists arbitrary keys and values" do
      conversation = FB.create(:raif_conversation, creator: creator, config: { "foo" => "bar", "n" => 3 })
      conversation.reload

      expect(conversation.config).to eq({ "foo" => "bar", "n" => 3 })
    end
  end

  describe "#llm_messages" do
    it "returns the messages" do
      conversation = FB.create(:raif_conversation, :with_entries, creator: creator)
      expect(conversation.entries.count).to eq(3)

      messages = conversation.entries.oldest_first.map do |entry|
        [
          { "role" => "user", "content" => entry.user_message },
          { "role" => "assistant", "content" => entry.model_response_message }
        ]
      end.flatten

      expect(conversation.llm_messages).to eq(messages)
      expect(messages.length).to eq(6)
    end

    it "includes tool invocations" do
      conversation = FB.create(:raif_conversation, creator: creator)
      # Entry 1: No tool invocations, just user and assistant messages
      entry1 = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation, creator: creator)

      # Entry 2: Tool invocation with no model_response_message
      entry2 = FB.create(:raif_conversation_entry, :completed, :with_tool_invocation, raif_conversation: conversation, creator: creator)
      entry2.update_columns model_response_message: nil
      mti = entry2.raif_model_tool_invocations.first
      mti.update!(result: { "status" => "success" }, provider_tool_call_id: "call_123")

      # Entry 3: Tool invocation with model_response_message (assistant_message)
      entry3 = FB.create(:raif_conversation_entry, :completed, :with_tool_invocation, raif_conversation: conversation, creator: creator)
      mti2 = entry3.raif_model_tool_invocations.first
      mti2.update!(result: { "status" => "pending" }, provider_tool_call_id: "call_456")

      messages = [
        # Entry 1: regular user/assistant exchange
        { "role" => "user", "content" => entry1.user_message },
        { "role" => "assistant", "content" => entry1.model_response_message },
        # Entry 2: user message + tool call (no assistant_message) + tool result
        { "role" => "user", "content" => entry2.user_message },
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "call_123",
          "name" => mti.tool_name,
          "arguments" => mti.tool_arguments
        },
        {
          "type" => "tool_call_result",
          "provider_tool_call_id" => "call_123",
          "name" => mti.tool_name,
          "result" => "Mock Formatted Result for #{mti.id}. Result was: success"
        },
        # Entry 3: user message + tool call (with assistant_message) + tool result
        { "role" => "user", "content" => entry3.user_message },
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "call_456",
          "name" => mti2.tool_name,
          "arguments" => mti2.tool_arguments,
          "assistant_message" => entry3.model_response_message
        },
        {
          "type" => "tool_call_result",
          "provider_tool_call_id" => "call_456",
          "name" => mti2.tool_name,
          "result" => "Mock Formatted Result for #{mti2.id}. Result was: pending"
        }
      ]

      expect(conversation.llm_messages.to_json).to eq(messages.to_json)
    end

    it "uses format_result_for_llm to build the tool-call-result message when the tool overrides it" do
      conversation = FB.create(:raif_conversation, creator: creator)
      entry = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation, creator: creator)
      entry.update_columns(model_response_message: nil)

      tool_invocation = FB.create(
        :raif_model_tool_invocation,
        source: entry,
        tool_type: "Raif::ModelTools::CurrentTemperatureTestTool",
        tool_arguments: { "zip_code" => "60601" }
      )
      tool_invocation.update!(result: { "temperature" => 72 }, provider_tool_call_id: "call_789")

      expect(conversation.llm_messages).to eq([
        { "role" => "user", "content" => entry.user_message },
        {
          "type" => "tool_call",
          "provider_tool_call_id" => "call_789",
          "name" => "current_temperature_test_tool",
          "arguments" => { "zip_code" => "60601" }
        },
        {
          "type" => "tool_call_result",
          "provider_tool_call_id" => "call_789",
          "name" => "current_temperature_test_tool",
          "result" => "The current temperature for zip code 60601 is 72 degrees Fahrenheit."
        }
      ])
    end

    it "sends the content llm_user_message_content returns for each user message" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 2, creator: creator)
      conversation.define_singleton_method(:llm_user_message_content) do |entry|
        "Context for #{entry.id}\n\n#{entry.user_message}"
      end

      user_messages = conversation.llm_messages.select { |message| message["role"] == "user" }

      expect(user_messages.pluck("content")).to eq(
        conversation.entries.oldest_first.map { |entry| "Context for #{entry.id}\n\n#{entry.user_message}" }
      )
      expect(conversation.entries.oldest_first.map(&:user_message)).to all(be_present)
    end

    context "when replaying an assistant reply and multiple tool calls" do
      let(:conversation) { FB.create(:raif_conversation, creator: creator) }
      let!(:reply) { FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation) }
      let!(:entry) { FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation) }
      let!(:second) do
        FB.create(:raif_model_tool_invocation, :with_result, source: entry, position: 1, provider_tool_call_id: "second",
          tool_arguments: { "items" => [{ "title" => "Note", "description" => "Private text" }] })
      end
      let!(:first) do
        FB.create(:raif_model_tool_invocation, :with_result, source: entry, position: 0, provider_tool_call_id: "first")
      end

      it "preserves the default serialized request in call order" do
        expected = [
          { "role" => "user", "content" => reply.user_message },
          { "role" => "assistant", "content" => reply.model_response_message },
          { "role" => "user", "content" => entry.user_message },
          first.as_tool_call_message(assistant_message: entry.model_response_message),
          first.as_tool_call_result_message(result: first.format_result_for_llm),
          second.as_tool_call_message,
          second.as_tool_call_result_message(result: second.format_result_for_llm)
        ]

        expect(conversation.llm_messages.to_json).to eq(expected.to_json)
      end

      it "projects the reply, the preface and every argument before serialization and formats results separately" do
        conversation.define_singleton_method(:llm_assistant_message_content) { |record| "Reply #{record.id}" }
        conversation.define_singleton_method(:llm_tool_call_arguments) { |invocation| { "ref" => invocation.id } }

        messages = conversation.llm_messages
        expect(messages[1]).to eq({ "role" => "assistant", "content" => "Reply #{reply.id}" })
        expect(messages.last(4)).to eq([
          first.as_tool_call_message.merge("arguments" => { "ref" => first.id }, "assistant_message" => "Reply #{entry.id}"),
          first.as_tool_call_result_message(result: first.format_result_for_llm),
          second.as_tool_call_message.merge("arguments" => { "ref" => second.id }),
          second.as_tool_call_result_message(result: second.format_result_for_llm)
        ])
        expect(messages.to_json).not_to include("Private text")
        expect(second.reload.tool_arguments.dig("items", 0, "description")).to eq("Private text")
        expect(entry.reload.model_response_message).not_to start_with("Reply")
        expect(reply.reload.model_response_message).not_to start_with("Reply")
      end

      it "omits blank replies and prefaces but keeps an empty argument object" do
        regular_entry = reply
        conversation.define_singleton_method(:llm_assistant_message_content) { |record| record == regular_entry ? nil : "" }
        conversation.define_singleton_method(:llm_tool_call_arguments) { |_invocation| {} }

        messages = conversation.llm_messages
        expect(messages.pluck("role").compact).to eq(["user", "user"])
        expect(messages.pluck("assistant_message").compact).to be_empty
        expect(messages.pluck("arguments").compact).to eq([{}, {}])
      end

      it "withholds the first call and its result but keeps the preface and the next pair" do
        conversation.define_singleton_method(:llm_tool_call_arguments) do |invocation|
          invocation.tool_arguments unless invocation.provider_tool_call_id == "first"
        end

        expect(conversation.llm_messages.drop(3)).to eq([
          { "role" => "assistant", "content" => entry.model_response_message },
          { "role" => "user", "content" => "Tool exchange withheld." },
          second.as_tool_call_message,
          second.as_tool_call_result_message(result: second.format_result_for_llm)
        ])
      end

      it "sends no preface when the first call and the reply are both withheld" do
        conversation.define_singleton_method(:llm_assistant_message_content) { |_entry| nil }
        conversation.define_singleton_method(:llm_tool_call_arguments) { |_invocation| nil }

        withheld = { "role" => "user", "content" => "Tool exchange withheld." }
        expect(conversation.llm_messages.drop(2)).to eq([withheld, withheld])
      end

      it "ends on a user message when a follow-up entry comes after a withheld call" do
        FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator, user_message: nil)
        conversation.define_singleton_method(:llm_tool_call_arguments) { |_invocation| nil }

        expect(conversation.reload.llm_messages.last).to eq({ "role" => "user", "content" => "Tool exchange withheld." })
      end

      it "also withholds an unsafe later call and its result" do
        conversation.define_singleton_method(:llm_tool_call_arguments) do |invocation|
          invocation.tool_arguments unless invocation.tool_arguments.to_json.include?("Private text")
        end

        expect(conversation.llm_messages.drop(3)).to eq([
          first.as_tool_call_message(assistant_message: entry.model_response_message),
          first.as_tool_call_result_message(result: first.format_result_for_llm),
          { "role" => "user", "content" => "Tool exchange withheld." }
        ])
      end
    end

    describe "llm_messages_max_length" do
      it "defaults to the config value on initialization" do
        conversation = Raif::Conversation.new(creator: creator)
        expect(conversation.llm_messages_max_length).to eq(Raif.config.conversation_llm_messages_max_length_default)
      end

      it "limits entries when llm_messages_max_length is set" do
        conversation = FB.create(:raif_conversation, :with_entries, entries_count: 5, creator: creator, llm_messages_max_length: 3)
        expect(conversation.entries.count).to eq(5)

        # Get messages from the last 3 entries (not last 3 message hashes)
        last_3_entries = conversation.entries.oldest_first.last(3)
        expected_messages = last_3_entries.map do |entry|
          [
            { "role" => "user", "content" => entry.user_message },
            { "role" => "assistant", "content" => entry.model_response_message }
          ]
        end.flatten

        expect(conversation.llm_messages.length).to eq(6) # 3 entries × 2 messages per entry
        expect(conversation.llm_messages).to eq(expected_messages)
      end

      it "returns all messages when llm_messages_max_length is nil" do
        conversation = FB.create(:raif_conversation, :with_entries, entries_count: 5, creator: creator, llm_messages_max_length: nil)
        expect(conversation.entries.count).to eq(5)

        all_messages = conversation.entries.oldest_first.map do |entry|
          [
            { "role" => "user", "content" => entry.user_message },
            { "role" => "assistant", "content" => entry.model_response_message }
          ]
        end.flatten

        expect(all_messages.length).to eq(10)
        expect(conversation.llm_messages.length).to eq(10)
        expect(conversation.llm_messages).to eq(all_messages)
      end

      it "returns all messages when llm_messages_max_length is greater than total entries" do
        conversation = FB.create(:raif_conversation, :with_entries, entries_count: 2, creator: creator, llm_messages_max_length: 100)
        expect(conversation.entries.count).to eq(2)

        all_messages = conversation.entries.oldest_first.map do |entry|
          [
            { "role" => "user", "content" => entry.user_message },
            { "role" => "assistant", "content" => entry.model_response_message }
          ]
        end.flatten

        expect(all_messages.length).to eq(4)
        expect(conversation.llm_messages.length).to eq(4)
        expect(conversation.llm_messages).to eq(all_messages)
      end
    end
  end

  it "does not allow invalid types" do
    conversation = FB.build(:raif_conversation, type: "InvalidType", creator: creator)
    expect(conversation).not_to be_valid
    expect(conversation.errors.full_messages).to include("Type is not included in the list")
    conversation.type = "Raif::TestConversation"
    expect(conversation).to be_valid
  end

  describe "#build_system_prompt" do
    let(:conversation) { FB.build(:raif_conversation, creator: creator) }
    let(:test_conversation) { FB.build(:raif_test_conversation, creator: creator) }

    it "returns the system prompt" do
      prompt = <<~PROMPT.strip
        You are a helpful assistant who is collaborating with a teammate.
      PROMPT

      expect(conversation.build_system_prompt.strip).to eq(prompt)
    end

    it "includes language preference if specified" do
      conversation.requested_language_key = "es"
      expect(conversation.build_system_prompt.strip).to end_with("You're collaborating with teammate who speaks Spanish. Please respond in Spanish.")
    end
  end

  describe "#prompt_model_for_entry_response" do
    it "returns a model completion" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)

      stub_raif_conversation(conversation) do |_messages|
        "Hello user"
      end

      completion = conversation.prompt_model_for_entry_response(entry: conversation.entries.first)
      expect(completion).to be_a(Raif::ModelCompletion)
      expect(completion.raw_response).to eq("Hello user")
      expect(completion.response_format).to eq("text")
    end

    it "updates the system prompt to ensure it is not stale" do
      conversation = FB.create(:raif_conversation, creator: creator)

      i = 0
      allow(Raif.config).to receive(:conversation_system_prompt_intro) do
        i += 1
        "You are a helpful assistant who is responding to message number #{i} in the conversation."
      end

      stub_raif_conversation(conversation) do |_messages|
        "Response to message number #{i}"
      end

      entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator)
      model_completion = conversation.prompt_model_for_entry_response(entry: entry)

      expect(conversation.system_prompt).to eq("You are a helpful assistant who is responding to message number 1 in the conversation.")
      expect(model_completion.system_prompt).to eq("You are a helpful assistant who is responding to message number 1 in the conversation.")

      entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator)
      model_completion = conversation.prompt_model_for_entry_response(entry: entry)

      expect(conversation.system_prompt).to eq("You are a helpful assistant who is responding to message number 2 in the conversation.")
      expect(model_completion.system_prompt).to eq("You are a helpful assistant who is responding to message number 2 in the conversation.")
    end

    it "appends extra_messages to the LLM request but does not persist them as conversation history" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)

      captured_messages = nil
      stub_raif_conversation(conversation) do |messages, _model_completion|
        captured_messages = messages
        "Corrected response"
      end

      entry = conversation.entries.first
      extra_messages = [
        { "role" => "user", "content" => "Synthetic feedback about invalid tool call" }
      ]

      model_completion = conversation.prompt_model_for_entry_response(entry: entry, extra_messages: extra_messages)

      expect(captured_messages.last.to_json).to include("Synthetic feedback about invalid tool call")
      expect(model_completion.messages.last.to_json).to include("Synthetic feedback about invalid tool call")

      expect(conversation.llm_messages.map(&:to_json).join).not_to include("Synthetic feedback about invalid tool call")
    end

    it "handles errors" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)
      stub_raif_conversation(conversation) do |_messages|
        raise StandardError, "Test error"
      end
      allow(Rails.error).to receive(:report)

      entry = conversation.entries.first
      conversation.prompt_model_for_entry_response(entry: entry)

      entry.reload
      expect(entry.failed_at).to be_present
      expect(Rails.error).to have_received(:report).with(
        an_object_having_attributes(message: "Test error"),
        handled: true,
        severity: :error,
        context: { component: "raif_conversation", action: "prompt_model_for_entry_response" }
      )
    end

    it "manages generating_entry_response flag during successful completion" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)

      expect(conversation.generating_entry_response).to eq(false)

      stub_raif_conversation(conversation) do |_messages|
        expect(conversation.reload.generating_entry_response).to eq(true)
        "Hello user"
      end

      conversation.prompt_model_for_entry_response(entry: conversation.entries.first)

      expect(conversation.reload.generating_entry_response).to eq(false)
    end

    it "resets generating_entry_response flag on error" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)

      expect(conversation.generating_entry_response).to eq(false)

      stub_raif_conversation(conversation) do |_messages|
        expect(conversation.reload.generating_entry_response).to eq(true)
        raise StandardError, "Test error"
      end

      entry = conversation.entries.first
      conversation.prompt_model_for_entry_response(entry: entry)

      expect(conversation.reload.generating_entry_response).to eq(false)
      expect(entry.reload.failed_at).to be_present
    end

    it "fails the entry and reports the error when the conversation's model was retired" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator, llm_model_key: "raif_test_llm")
      entry = conversation.entries.first
      entry.update_columns(completed_at: nil, failed_at: nil)
      conversation.update_columns(generating_entry_response: true)
      retire_llm_key(:raif_test_llm, replacement_key: :raif_new_llm)
      allow(Rails.error).to receive(:report)

      Raif::ConversationEntryJob.perform_now(conversation_entry: Raif::ConversationEntry.find(entry.id))

      expect(entry.reload.failed_at).to be_present
      expect(conversation.reload.generating_entry_response).to eq(false)
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(Raif::Errors::RetiredModelError).and(having_attributes(replacement_key: :raif_new_llm)),
        hash_including(context: { component: "raif_conversation", action: "prompt_model_for_entry_response" })
      )
    end

    it "fails the entry and reports the model error when the conversation no longer validates" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)
      entry = conversation.entries.first
      stub_raif_conversation(conversation) do |_messages|
        conversation.type = "Raif::UnregisteredConversation"
        raise StandardError, "Model error"
      end
      allow(Rails.error).to receive(:report)

      expect(conversation.prompt_model_for_entry_response(entry: entry)).to be_nil

      expect(entry.reload.failed_at).to be_present
      expect(conversation.reload.generating_entry_response).to eq(false)
      expect(Rails.error).to have_received(:report).with(an_object_having_attributes(message: "Model error"), anything).once
    end

    it "keeps the failure time of an entry that is already failed" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)
      entry = conversation.entries.first
      failed_at = 1.hour.ago.change(usec: 0)
      entry.update_columns(failed_at: failed_at)
      stub_raif_conversation(conversation) { |_messages| raise StandardError, "Model error" }
      allow(Rails.error).to receive(:report)

      conversation.prompt_model_for_entry_response(entry: entry)

      expect(entry.reload.failed_at).to eq(failed_at)
    end

    it "saves the failure of an entry whose failed_at was set only in memory" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)
      entry = conversation.entries.first
      entry.update_columns(failed_at: nil)
      stub_raif_conversation(conversation) do |_messages|
        entry.failed_at = Time.current
        raise StandardError, "Model error"
      end
      allow(Rails.error).to receive(:report)

      conversation.prompt_model_for_entry_response(entry: entry)

      expect(Raif::ConversationEntry.find(entry.id).failed_at).to be_present
    end

    it "fails an entry that no longer validates" do
      conversation = FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator)
      entry = conversation.entries.first
      entry.update_columns(failed_at: nil)
      stub_raif_conversation(conversation) do |_messages|
        entry.execution_context = "not an object"
        raise StandardError, "Model error"
      end
      allow(Rails.error).to receive(:report)

      conversation.prompt_model_for_entry_response(entry: entry)

      expect(Raif::ConversationEntry.find(entry.id).failed_at).to be_present
      expect(Rails.error).to have_received(:report).with(an_object_having_attributes(message: "Model error"), anything)
    end
  end

  describe "#process_model_response_message" do
    it "allows for conversation type-specific processing of the model response message" do
      conversation = FB.create(:raif_test_conversation, creator: creator)
      entry = FB.create(:raif_conversation_entry, raif_conversation: conversation, creator: creator)
      expect(conversation.process_model_response_message(message: "Hello jerk.", entry: entry)).to eq("Hello [REDACTED].")
    end
  end

  describe "#system_prompt_intro" do
    it "returns the config value when not a lambda" do
      conversation = FB.build(:raif_conversation, creator: creator)
      expect(conversation.system_prompt_intro).to eq("You are a helpful assistant who is collaborating with a teammate.")
    end

    it "returns a dynamic system prompt when config is a lambda" do
      conversation = FB.build(:raif_conversation, creator: creator)

      allow(Raif.config).to receive(:conversation_system_prompt_intro).and_return(->(conv) {
        "You are a helpful assistant talking to #{conv.creator.email}. Today's date is #{Date.today.strftime("%B %d, %Y")}."
      })

      expected = "You are a helpful assistant talking to #{creator.email}. Today's date is #{Date.today.strftime("%B %d, %Y")}."
      expect(conversation.system_prompt_intro).to eq(expected)
    end
  end
end
