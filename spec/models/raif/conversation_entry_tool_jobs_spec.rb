# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Conversation entry tool jobs", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:creator) { FB.create(:raif_test_user) }
  let(:conversation) { Raif::DurableRunTestConversation.create!(creator: creator) }
  let(:entry) { conversation.entries.create!(creator: creator, user_message: "Look these up", started_at: Time.current) }
  let(:model_calls) { [] }

  def tool_call(name, query, id)
    { "provider_tool_call_id" => id, "name" => name, "arguments" => { "query" => query } }
  end

  # The model answers each request with the next scripted batch of tool calls.
  def script_model(*batches)
    calls = model_calls
    stub_raif_conversation(Raif::DurableRunTestConversation) do |messages, model_completion|
      calls << messages
      model_completion.response_tool_calls = batches[calls.length - 1] || []
      "Response #{calls.length}"
    end
  end

  def enqueued(job_class)
    enqueued_jobs.select { |job| job["job_class"] == job_class.name }
  end

  def perform_tool_jobs
    perform_enqueued_jobs(only: Raif::ModelToolInvocationJob)
  end

  let(:two_calls) do
    [tool_call("durable_run_test_tool", "first", "call_1"), tool_call("durable_run_second_test_tool", "second", "call_2")]
  end

  describe "retrying a failed entry" do
    before do
      allow(Turbo::StreamsChannel).to receive(:broadcast_render_to)
      allow(Rails.error).to receive(:report)
      Raif::DurableRunTestTool.behavior { raise "tool failed" }
    end

    it "broadcasts a plain retry once without prompting the model about the old failure" do
      script_model(two_calls, [])
      entry.process_entry!
      perform_tool_jobs
      expect(entry.reload).to be_failed
      failed_call = entry.raif_model_tool_invocations.find_by!(provider_tool_call_id: "call_1")

      expect(entry.reset_for_retry!).to be(true)
      expect(entry.reload).not_to be_waiting_on_tools
      expect(entry.model_response_message).to be_nil
      expect(entry.started_at).to be_nil
      expect(failed_call.reload).to be_canceled
      expect(failed_call).to be_failed
      expect(Turbo::StreamsChannel).to receive(:broadcast_render_to).once
      Raif::ConversationEntryJob.perform_now(conversation_entry: entry)

      expect(entry.reload).to be_completed
      expect(entry.model_response_message).to eq("Response 2")
      expect(entry.tool_invocations_in_call_order).to be_empty
      expect(conversation.entries.reload).to eq([entry])
      expect(enqueued(Raif::ConversationEntryJob)).to be_empty
    end

    it "runs a new single call inline and includes only that call in the reply" do
      script_model([two_calls.first], [two_calls.last])
      entry.process_entry!
      expect(entry.reload).to be_failed
      entry.reset_for_retry!
      Raif::ConversationEntryJob.perform_now(conversation_entry: entry)

      expect(entry.reload).to be_completed
      expect(entry.finalized_at).to be_present
      expect(entry.tool_invocations_in_call_order.sole.provider_tool_call_id).to eq("call_2")
      expect(enqueued(Raif::ModelToolInvocationJob)).to be_empty
      expect(enqueued(Raif::ConversationEntryJob)).to be_empty
    end

    it "ignores late completion of an old deferred call while waiting for the new calls" do
      deferred_call = tool_call("durable_run_deferred_test_tool", "later", "old")
      new_call = tool_call("durable_run_second_test_tool", "new", "call_3")
      script_model([deferred_call, two_calls.first], [two_calls.last, new_call])
      entry.process_entry!
      perform_tool_jobs
      expect(entry.reload).to be_failed
      deferred = entry.raif_model_tool_invocations.find_by!(provider_tool_call_id: "old")
      expect(deferred).not_to be_finished

      entry.reset_for_retry!
      entry.process_entry!
      expect(deferred.complete!("late")).to be(false)
      expect(entry.reload).to be_waiting_on_tools
      perform_tool_jobs
      expect(entry.reload).to be_completed
      expect(entry.tool_invocations_in_call_order.map(&:provider_tool_call_id)).to eq(%w[call_2 call_3])
      expect(enqueued(Raif::ConversationEntryJob)).to be_empty
    end

    it "leaves an earlier failure alone when a later entry has the same timestamp" do
      entry.failed!
      conversation.entries.create!(creator: creator, user_message: "Next question", created_at: entry.created_at)

      expect(entry.reset_for_retry!).to be(false)
      expect(entry.reload).to be_failed
    end

    it "checks the failure under the lock and resets a reply only once" do
      entry.update!(failed_at: Time.current, completed_at: Time.current, finalized_at: Time.current,
        tools_completed_at: Time.current, execution_context: { "policy" => "original" })
      stale = Raif::ConversationEntry.find(entry.id)
      expect(entry.reset_for_retry!).to be(true)
      expect(entry.reload).to have_attributes(completed_at: nil, finalized_at: nil, tools_completed_at: nil,
        user_message: "Look these up", execution_context: { "policy" => "original" })
      entry.started!
      expect(stale.reset_for_retry!).to be(false)
      expect(entry.reload).to be_started
    end
  end

  it "completes an entry without tool calls in the entry job, as before" do
    script_model
    entry.process_entry!

    expect(entry.reload).to be_completed
    expect(entry.tools_dispatched_at).to be_nil
    expect(enqueued(Raif::ModelToolInvocationJob)).to be_empty
    expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])
  end

  it "runs a single tool call in the entry job and completes the entry" do
    seen = []
    Raif::DurableRunTestTool.behavior { seen << Thread.current[:raif_durable_run_context] }
    script_model([tool_call("durable_run_test_tool", "only", "call_1")])
    entry.process_entry!

    expect(enqueued(Raif::ModelToolInvocationJob)).to be_empty
    expect(seen).to eq(["entry-#{entry.id}"])
    expect(entry.reload).to be_completed
    expect(entry.finalized_at).to be_present
    expect(conversation.reload.generating_entry_response).to be(false)
    expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])
  end

  it "runs several tool calls as jobs and holds the entry until the last one ends" do
    seen = []
    Raif::DurableRunTestTool.behavior { seen << Thread.current[:raif_durable_run_context] }
    script_model(two_calls)
    entry.process_entry!

    expect(entry.reload).to be_waiting_on_tools
    expect(entry).to be_generating_response
    expect(entry.model_response_message).to eq("Response 1")
    expect(entry.pending_tool_invocations.map(&:position)).to eq([0, 1])
    expect(conversation.reload.generating_entry_response).to be(true)
    expect(enqueued(Raif::ModelToolInvocationJob).length).to eq(2)
    expect(Raif::DurableRunTestConversation.finalized_entry_ids).to be_empty

    first, second = entry.raif_model_tool_invocations.in_call_order.to_a
    second.execute!
    expect(entry.reload).not_to be_completed
    first.execute!

    expect(entry.reload).to be_completed
    expect(entry).not_to be_waiting_on_tools
    expect(seen).to eq(["entry-#{entry.id}"])
    expect(Raif::DurableRunTestConversation.finalized_contexts).to eq(["entry-#{entry.id}"])
    expect(conversation.reload.generating_entry_response).to be(false)
    expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])

    # Results reach the model in call order, although the second call ended first.
    results = conversation.llm_messages.select { |message| message["type"] == "tool_call_result" }
    expect(results.map { |message| message["provider_tool_call_id"] }).to eq(["call_1", "call_2"])
  end

  it "fails the entry when a tool raises and cancels calls that did not start" do
    Raif::DurableRunTestTool.behavior { raise "tool exploded" }
    allow(Rails.error).to receive(:report)
    script_model(two_calls)
    entry.process_entry!
    first, second = entry.raif_model_tool_invocations.in_call_order.to_a

    first.execute!

    expect(entry.reload).to be_failed
    expect(entry).not_to be_completed
    expect(second.reload).to be_canceled
    expect(conversation.reload.generating_entry_response).to be(false)

    perform_tool_jobs
    expect(Raif::DurableRunSecondTestTool.executions).to be_empty
    expect(Raif::DurableRunTestConversation.finalized_entry_ids).to be_empty
    expect(conversation.llm_messages.select { |message| message["type"] == "tool_call" }).to be_empty
  end

  it "fails the entry and clears the generating flag when dispatching the tool calls raises" do
    allow_any_instance_of(Raif::ModelToolInvocation).to receive(:schedule_deadline_job).and_raise("queue down")
    script_model(two_calls)
    entry.process_entry!

    expect(entry.reload).to be_failed
    expect(conversation.reload.generating_entry_response).to be(false)
  end

  it "does not fail the entry for an error from an execution that lost its claim" do
    Raif::DurableRunTestTool.behavior do |invocation|
      # Another execution takes the call over while this one runs.
      Raif::ModelToolInvocation.where(id: invocation.id).update_all(execution_token: "taken over")
      raise "tool exploded"
    end
    allow(Rails.error).to receive(:report)
    script_model(two_calls)
    entry.process_entry!
    first = entry.raif_model_tool_invocations.in_call_order.first

    expect(first.execute!).to be(true)

    expect(entry.reload).not_to be_failed
    expect(first.reload).not_to be_finished
    expect(Rails.error).to have_received(:report).with(an_object_having_attributes(message: "tool exploded"), anything)
  end

  describe "deferred completion" do
    let(:deferred_call) { [tool_call("durable_run_deferred_test_tool", "slow", "call_slow")] }

    it "waits for the host and then prompts the model again only when the tool asks for it" do
      script_model(deferred_call)
      entry.process_entry!
      invocation = entry.raif_model_tool_invocations.first

      expect(entry.reload).to be_waiting_on_tools
      expect(model_calls.length).to eq(1)

      expect(invocation.complete!("rows" => [1])).to be(true)

      expect(entry.reload).to be_completed
      expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])
      expect(conversation.entries.count).to eq(1)
      expect(invocation.complete!("rows" => [2])).to be(false)
    end

    it "completes the entry with an error result when the deadline passes, and prompts the model again" do
      script_model(deferred_call)
      entry.process_entry!
      invocation = entry.raif_model_tool_invocations.first

      travel_to(46.minutes.from_now) do
        Raif::ModelToolInvocationDeadlineJob.perform_now(model_tool_invocation: invocation)

        expect(entry.reload).to be_completed
        expect(conversation.entries.count).to eq(2)
        result = conversation.llm_messages.find { |message| message["type"] == "tool_call_result" }
        expect(result["result"]).to include("did not return a result before its deadline")
      end
    end

    it "queues the follow-up entry job only after the host's transaction commits" do
      script_model(deferred_call)
      entry.process_entry!
      clear_enqueued_jobs

      ActiveRecord::Base.transaction do
        entry.raif_model_tool_invocations.first.fail!("No data for that query.")
        expect(enqueued(Raif::ConversationEntryJob)).to be_empty
      end

      expect(enqueued(Raif::ConversationEntryJob).length).to eq(1)
    end

    it "sends the host's message to the model when the host fails the call" do
      script_model(deferred_call)
      entry.process_entry!

      entry.raif_model_tool_invocations.first.fail!("No data for that query.")

      expect(entry.reload).to be_completed
      result = conversation.llm_messages.find { |message| message["type"] == "tool_call_result" }
      expect(result["result"]).to eq("No data for that query.")
      expect(conversation.entries.count).to eq(2)
    end
  end

  it "queues a job for a lost single call instead of running the tool in the recovery sweep" do
    script_model([tool_call("durable_run_test_tool", "only", "call_1")])
    allow_any_instance_of(Raif::ConversationEntry).to receive(:run_tool_invocations!)
    entry.process_entry!
    allow_any_instance_of(Raif::ConversationEntry).to receive(:run_tool_invocations!).and_call_original
    expect(entry.reload).to be_waiting_on_tools

    entry.update_columns(updated_at: 31.minutes.ago)
    Raif::RecoverStalledRunsJob.perform_now

    expect(Raif::DurableRunTestTool.executions).to be_empty
    expect(enqueued(Raif::ModelToolInvocationJob).length).to eq(1)
    perform_tool_jobs
    expect(entry.reload).to be_completed
  end

  describe "recovery" do
    before do
      script_model(two_calls)
      entry.process_entry!
    end

    def sweep
      entry.update_columns(updated_at: 31.minutes.ago)
      Raif::RecoverStalledRunsJob.perform_now
    end

    it "queues tool jobs again when they were lost" do
      clear_enqueued_jobs

      sweep
      perform_tool_jobs

      expect(entry.reload).to be_completed
      expect(Raif::DurableRunTestTool.executions.length).to eq(1)
    end

    it "runs a continuation that was lost after the entry completed" do
      allow_any_instance_of(Raif::ConversationEntry).to receive(:continue_after_tools!)
      perform_tool_jobs
      expect(entry.reload).to be_completed
      expect(entry.finalized_at).to be_nil
      expect(Raif::DurableRunTestConversation.finalized_entry_ids).to be_empty
      allow_any_instance_of(Raif::ConversationEntry).to receive(:continue_after_tools!).and_call_original

      expect_any_instance_of(Raif::DurableRunTestConversation).to receive(:broadcast_entry_processed).with(entry: entry).once
      sweep

      expect(entry.reload.finalized_at).to be_present
      expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])
      expect(conversation.reload.generating_entry_response).to be(false)

      # A finalized entry is left alone.
      sweep
      expect(Raif::DurableRunTestConversation.finalized_entry_ids).to eq([entry.id])
    end

    it "leaves a recently changed entry alone" do
      clear_enqueued_jobs
      Raif::RecoverStalledRunsJob.perform_now

      expect(enqueued(Raif::ModelToolInvocationJob)).to be_empty
    end
  end
end
