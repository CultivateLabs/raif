# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Redaction do
  let(:conversation) { FB.create(:raif_conversation, creator: FB.create(:raif_test_user)) }

  def completion_for(source)
    FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm", source: source,
      system_prompt: "System with licensed data", response_array: [{ "text" => "x" }], response_tool_calls: [{ "name" => "lookup" }],
      citations: [{ "url" => "https://example.com" }], failure_reason: "Provider error with licensed data",
      started_at: 1.minute.ago, completed_at: Time.current)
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
        response_tool_calls: nil, citations: [], failure_reason: nil, total_tokens: completion.total_tokens)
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
    expect(running.reload).to have_attributes(conversation_history: [], redacted_at: be_present)
  end

  it "keeps the payload blank when a call that was still running saves after redaction" do
    agent = FB.create(:raif_native_tool_calling_agent, conversation_history: [{ "role" => "user", "content" => "licensed" }],
      started_at: 1.minute.ago, canceled_at: Time.current)
    in_flight = completion_for(agent)
    in_flight.update_columns(completed_at: nil, failed_at: nil)
    running_tool = invocation_for(agent)
    running_tool.update_columns(completed_at: nil, canceled_at: Time.current, started_at: 1.minute.ago)
    deferred = invocation_for(agent)
    deferred.update_columns(completed_at: nil, started_at: 1.minute.ago)
    stale_completion = Raif::ModelCompletion.find(in_flight.id)
    stale_tool = Raif::ModelToolInvocation.find(running_tool.id)

    expect(described_class.redact!(agents: Raif::Agent.where(id: agent.id))[:redacted]).to include(agents: 1)

    stale_completion.update!(raw_response: "Response with licensed data", completed_at: Time.current)
    stale_tool.update!(result: { "content" => "licensed" })
    expect(deferred.reload.canceled_at).to be_present
    expect(deferred.complete!({ "content" => "licensed" })).to be(false)
    expect(deferred.fail!("licensed")).to be(false)

    expect(in_flight.reload).to have_attributes(raw_response: nil, messages: [], completed_at: be_present)
    expect(running_tool.reload.result).to eq({})
    expect(deferred.reload).to have_attributes(result: {}, failure_reason: nil)
    expect(completion_for(agent).reload).to have_attributes(messages: [], system_prompt: nil)
  end

  it "redacts only the records a limited relation selects" do
    unfinished = FB.create(:raif_test_task, prompt: "licensed")
    finished = FB.create(:raif_test_task, :completed, prompt: "licensed")

    result = described_class.redact!(tasks: Raif::Task.where(id: [unfinished.id, finished.id]).order(:id).limit(1))

    expect(result).to eq(redacted: {}, unfinished: { tasks: 1, agents: 0, conversation_entries: 0 })
    expect(finished.reload.prompt).to eq("licensed")
  end

  it "skips an entry whose tool results a follow-up model call has not read yet" do
    awaiting = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation, tools_dispatched_at: Time.current)
    invocation = invocation_for(awaiting)
    entries = Raif::ConversationEntry.where(id: awaiting.id)

    expect(described_class.redact!(conversation_entries: entries)[:unfinished]).to include(conversation_entries: 1)

    awaiting.update_columns(finalized_at: Time.current)
    follow_up = FB.create(:raif_conversation_entry, raif_conversation: conversation)
    expect(described_class.redact!(conversation_entries: entries)[:unfinished]).to include(conversation_entries: 1)
    expect(invocation.reload.result).to be_present

    follow_up.update_columns(completed_at: Time.current)
    expect(described_class.redact!(conversation_entries: entries)[:redacted]).to include(conversation_entries: 1)
    expect(invocation.reload.result).to eq({})
  end

  it "rewrites nothing for a root that is already redacted" do
    task = FB.create(:raif_test_task, :completed)
    tasks = Raif::Task.where(id: task.id)
    described_class.redact!(tasks: tasks)

    expect(described_class.redact!(tasks: tasks)).to eq(redacted: {}, unfinished: { tasks: 0, agents: 0, conversation_entries: 0 })
  end

  it "raises and redacts nothing while an archive run holds the archive lock" do
    task = FB.create(:raif_test_task, :completed, system_prompt: "Task system")
    allow(Raif::ArchiveAdvisoryLock).to receive(:acquire).and_return(false)

    expect { described_class.redact!(tasks: Raif::Task.where(id: task.id)) }.to raise_error(Raif::Errors::ArchiveBusyError)
    expect(task.reload.system_prompt).to eq("Task system")
  end

  it "does not block an earlier entry on a later entry that stalled, but does on one that owes its follow-up" do
    earlier = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation)
    invocation = invocation_for(earlier)
    later = FB.create(:raif_conversation_entry, :completed, raif_conversation: conversation, tools_dispatched_at: Time.current)
    entries = Raif::ConversationEntry.where(id: earlier.id)

    expect(described_class.redact!(conversation_entries: entries)[:unfinished]).to include(conversation_entries: 1)
    expect(invocation.reload.result).to be_present

    later.update_columns(completed_at: nil, tools_dispatched_at: nil, started_at: 2.days.ago, updated_at: 2.days.ago)
    expect(described_class.redact!(conversation_entries: entries)[:redacted]).to include(conversation_entries: 1)
    expect(invocation.reload.result).to eq({})
  end

  it "applies the fence only to Raif's redaction roots, and to a source stored under a short name" do
    task = FB.create(:raif_test_task, :completed)
    described_class.redact!(tasks: Raif::Task.where(id: task.id))
    host_record = FB.create(:raif_test_user)
    allow(Raif::TestUser).to receive(:column_names).and_return([*Raif::TestUser.column_names, "redacted_at"])

    # As stored with store_full_class_name = false.
    allow(ActiveRecord::Base).to receive(:polymorphic_class_for).and_call_original
    allow(ActiveRecord::Base).to receive(:polymorphic_class_for).with("Task").and_return(Raif::Task)
    short_name = completion_for(task)
    short_name.update_columns(source_type: "Task", messages: [])
    short_name.update!(messages: [{ "role" => "user", "content" => "licensed" }])
    host_source = completion_for(host_record)

    expect(short_name.reload.messages).to eq([])
    expect(host_source.reload.system_prompt).to eq("System with licensed data")
  end

  it "stops a model call for a redacted source before the request, and does not retry a response blanked mid-call" do
    task = FB.create(:raif_test_task, :completed)
    provider_calls = 0
    llm = stub_raif_llm(Raif.llm(:raif_test_llm)) do |_messages, _completion|
      provider_calls += 1
      task.update_columns(redacted_at: Time.current)
      "Response with licensed data"
    end

    completion = llm.chat(message: "licensed", source: task)
    expect(provider_calls).to eq(1)
    expect(completion.reload).to have_attributes(raw_response: nil, messages: [], completed_at: be_present)

    expect { llm.chat(message: "licensed", source: task) }.to raise_error(Raif::Errors::RedactedSourceError)
    expect(provider_calls).to eq(1)
  end

  it "refuses to run or prepare a redacted task again" do
    task = FB.create(:raif_test_task, :completed)
    described_class.redact!(tasks: Raif::Task.where(id: task.id))
    task.reload

    expect { task.run }.to raise_error(Raif::Errors::RedactedSourceError)
    expect { task.prepare_for_batch!(batch: nil) }.to raise_error(Raif::Errors::RedactedSourceError)
    expect(task.reload.prompt).to be_nil
  end

  it "matches a source recorded under its STI subclass name" do
    task = FB.create(:raif_test_task, :failed)
    completion = completion_for(task)
    completion.update_columns(source_type: "Raif::TestTask")

    described_class.redact!(tasks: Raif::Task.where(id: task.id))

    expect(completion.reload.messages).to eq([])
  end
  it "removes the run_with arguments a task declares with redact: true, and keeps the others" do
    task = Raif::TestRedactableRunWithTask.create!(creator: FB.create(:raif_test_user), llm_model_key: "raif_test_llm",
      licensed_lookups: [{ "candidates" => ["Licensed name"] }], record_label: "question", completed_at: Time.current)
    plain = FB.create(:raif_test_task, :completed, run_with: { "licensed_lookups" => "kept" })

    described_class.redact!(tasks: Raif::Task.where(id: [task.id, plain.id]))

    expect(task.reload.run_with).to eq("record_label" => "question")
    expect(plain.reload.run_with).to eq("licensed_lookups" => "kept")
  end

  it "fails and redacts an unfinished root not updated within stalled_after, and leaves a recent one" do
    stalled = FB.create(:raif_test_task, prompt: "licensed", started_at: 2.days.ago)
    stalled.update_columns(updated_at: 2.days.ago)
    recent = FB.create(:raif_test_task, prompt: "licensed", started_at: Time.current)
    agent = FB.create(:raif_native_tool_calling_agent, conversation_history: [{ "role" => "user", "content" => "licensed" }],
      started_at: 2.days.ago)
    agent.update_columns(updated_at: 2.days.ago)

    result = described_class.redact!(tasks: Raif::Task.where(id: [stalled.id, recent.id]), agents: Raif::Agent.where(id: agent.id),
      stalled_after: 1.day)

    expect(result).to eq(redacted: { tasks: 1, agents: 1, model_completions: 0, model_tool_invocations: 0 },
      unfinished: { tasks: 1, agents: 0, conversation_entries: 0 })
    expect(stalled.reload).to have_attributes(prompt: nil, failed_at: be_present, redacted_at: be_present)
    expect(agent.reload).to have_attributes(conversation_history: [], failed_at: be_present)
    expect(recent.reload).to have_attributes(prompt: "licensed", failed_at: nil)
  end

  it "refuses a stalled_after that is not a positive duration" do
    expect { described_class.redact!(stalled_after: 0.seconds) }.to raise_error(ArgumentError)
  end
end
