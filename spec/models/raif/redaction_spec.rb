# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Redaction do
  let(:conversation) { FB.create(:raif_conversation, creator: FB.create(:raif_test_user)) }

  def completion_for(source)
    FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm", source: source,
      system_prompt: "System with licensed data", response_array: [{ "text" => "x" }], response_tool_calls: [{ "name" => "lookup" }],
      citations: [{ "url" => "https://example.com" }], started_at: 1.minute.ago, completed_at: Time.current)
  end

  def invocation_for(source)
    FB.create(:raif_model_tool_invocation, :with_result, source: source, failure_reason: "Host message with licensed data",
      completed_at: Time.current)
  end

  it "blanks the inputs of finished roots and their completions and tool invocations, and keeps their outputs" do
    task = FB.create(:raif_test_task, :completed, system_prompt: "Task system")
    agent = FB.create(:raif_native_tool_calling_agent, system_prompt: "Agent system", final_answer: "Answer",
      conversation_history: [{ "role" => "user", "content" => "licensed" }], started_at: 1.minute.ago, completed_at: Time.current)
    conversation.update_columns(system_prompt: "Conversation system with licensed data")
    entry = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation)
    redacted = [task, agent, entry].map { |source| [completion_for(source), invocation_for(source)] }
    untouched_task = FB.create(:raif_test_task, :completed)
    untouched = [completion_for(untouched_task), invocation_for(untouched_task)]

    result = described_class.redact!(tasks: Raif::Task.where(id: task.id), agents: Raif::Agent.where(id: agent.id),
      conversation_entries: Raif::ConversationEntry.where(id: entry.id))

    expect(result).to eq(redacted: { tasks: 1, agents: 1, conversation_entries: 1, conversations: 1, model_completions: 3,
                                     model_tool_invocations: 3 },
      unfinished: { tasks: 0, agents: 0, conversation_entries: 0 })
    expect(task.reload).to have_attributes(prompt: nil, system_prompt: nil, raw_response: task.raw_response)
    expect(agent.reload).to have_attributes(task: nil, system_prompt: nil, conversation_history: [], final_answer: "Answer")
    expect(entry.reload).to have_attributes(user_message: entry.user_message, model_response_message: entry.model_response_message)
    expect(conversation.reload.system_prompt).to be_nil
    redacted.each do |completion, invocation|
      expect(completion.reload).to have_attributes(messages: [], system_prompt: nil, raw_response: nil, response_array: [],
        response_tool_calls: nil, citations: [], total_tokens: completion.total_tokens)
      expect(invocation.reload).to have_attributes(tool_arguments: {}, result: {}, failure_reason: nil)
    end
    expect(untouched.first.reload.messages).to be_present
    expect(untouched.last.reload.result).to be_present
  end

  it "skips and counts roots that have not finished, and redacts them once they have" do
    running = FB.create(:raif_native_tool_calling_agent, conversation_history: [{ "role" => "user", "content" => "licensed" }],
      started_at: Time.current)
    completion = completion_for(running)

    result = described_class.redact!(agents: Raif::Agent.where(id: running.id))

    expect(result).to eq(redacted: {}, unfinished: { tasks: 0, agents: 1, conversation_entries: 0 })
    expect(running.reload.conversation_history).to be_present
    expect(completion.reload.messages).to be_present

    running.update!(canceled_at: Time.current)
    expect(described_class.redact!(agents: Raif::Agent.where(id: running.id))[:redacted]).to include(agents: 1, model_completions: 1)
    expect(running.reload.conversation_history).to eq([])
  end

  it "waits for a canceled agent's in-flight model call, unless its worker stopped long ago" do
    agent = FB.create(:raif_native_tool_calling_agent, conversation_history: [{ "role" => "user", "content" => "licensed" }],
      started_at: 1.minute.ago, canceled_at: Time.current)
    in_flight = completion_for(agent)
    in_flight.update_columns(started_at: 1.minute.ago, completed_at: nil, failed_at: nil)

    expect(described_class.redact!(agents: Raif::Agent.where(id: agent.id))).to eq(redacted: {},
      unfinished: { tasks: 0, agents: 1, conversation_entries: 0 })
    expect(agent.reload.conversation_history).to be_present

    in_flight.update_columns(updated_at: 2.hours.ago)
    expect(described_class.redact!(agents: Raif::Agent.where(id: agent.id))[:redacted]).to include(agents: 1, model_completions: 1)
    expect(in_flight.reload.messages).to eq([])
  end

  it "matches a source recorded under its STI subclass name" do
    task = FB.create(:raif_test_task, :failed)
    completion = completion_for(task)
    completion.update_columns(source_type: "Raif::TestTask")

    described_class.redact!(tasks: Raif::Task.where(id: task.id))

    expect(completion.reload.messages).to eq([])
  end
end
