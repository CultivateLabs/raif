# frozen_string_literal: true

# Blanks the model inputs stored on live records, for a host that must erase content it
# sent to a model (for example, licensed data it can no longer keep). The host picks the
# root records; Raif knows which of their columns, and which of their dependents' columns,
# carry payloads.
#
# Redacted, for each finished root:
# - a task's prompt and system prompt
# - an agent's task, system prompt and conversation history
# - a conversation entry's conversation's system prompt, which the conversation rebuilds
#   before each model call
# - every model completion whose source is the root (request messages, system prompt, raw
#   response, response arrays, tool calls, citations and failure body)
# - every model tool invocation whose source is the root (arguments and result)
#
# Kept: what the host shows its users or already copied out of the record (a task's raw
# response, an agent's final answer, a conversation entry's messages), and every cost,
# token, status and timing column. A host that must also erase outputs deletes those records.
#
# A root that has not finished is skipped and counted under :unfinished, because blanking a
# running agent's history or a pending task's prompt would break its run. So is a finished
# root that still has a model completion or tool invocation in flight (an agent canceled
# mid-call), because that call saves its response when it returns and would write the
# payload back. A call not updated for IN_FLIGHT_GRACE is taken as abandoned by a stopped
# worker and redacted. Call again once they finish; redaction is idempotent.
#
# Returns a summary and emits it via ActiveSupport::Notifications ("redact.raif").
class Raif::Redaction
  COMPLETION_PAYLOAD = {
    messages: [], system_prompt: nil, raw_response: nil, response_array: [], response_tool_calls: nil, citations: [],
    failure_response_body: nil
  }.freeze
  # failure_reason holds the message a host passed to fail!, which the model reads as the result.
  TOOL_INVOCATION_PAYLOAD = { tool_arguments: {}, result: {}, failure_reason: nil }.freeze
  ROOT_PAYLOADS = {
    tasks: { prompt: nil, system_prompt: nil },
    agents: { task: nil, system_prompt: nil, conversation_history: [] },
    conversation_entries: {}
  }.freeze
  BATCH_SIZE = 1_000
  # Longer than any provider request or tool deadline, so only a call whose worker stopped exceeds it.
  IN_FLIGHT_GRACE = 1.hour

  def self.redact!(tasks: Raif::Task.none, agents: Raif::Agent.none, conversation_entries: Raif::ConversationEntry.none)
    new(tasks: tasks, agents: agents, conversation_entries: conversation_entries).call
  end

  def initialize(tasks:, agents:, conversation_entries:)
    @roots = { tasks: tasks, agents: agents, conversation_entries: conversation_entries }
  end

  def call
    result = { redacted: Hash.new(0), unfinished: {} }
    @roots.each do |key, relation|
      finished = relation.where.not(completed_at: nil).or(relation.where.not(failed_at: nil))
      finished = finished.or(relation.where.not(canceled_at: nil)) if relation.klass.column_names.include?("canceled_at")
      result[:unfinished][key] = relation.count - finished.count

      finished.in_batches(of: BATCH_SIZE) do |batch|
        rows = batch.pluck(:id, *(:type if relation.klass.column_names.include?("type")))
        types = source_types(relation.klass, rows)
        in_flight = in_flight_source_ids(types, rows.map { |row| Array(row).first })
        result[:unfinished][key] += in_flight.size
        ids = rows.map { |row| Array(row).first } - in_flight
        redact_batch!(key, relation.klass, ids, types, result[:redacted]) if ids.any?
      end
    end
    result[:redacted] = result[:redacted].to_h

    ActiveSupport::Notifications.instrument("redact.raif", result)
    result
  end

private

  def redact_batch!(key, klass, ids, types, counts)
    now = Time.current
    Raif::ApplicationRecord.transaction do
      payload = ROOT_PAYLOADS.fetch(key)
      counts[key] += payload.any? ? klass.where(id: ids).update_all(payload.merge(updated_at: now)) : ids.size
      if key == :conversation_entries
        counts[:conversations] += Raif::Conversation.where(id: klass.where(id: ids).select(:raif_conversation_id))
          .where.not(system_prompt: nil).update_all(system_prompt: nil, updated_at: now)
      end
      counts[:model_completions] += Raif::ModelCompletion.where(source_type: types, source_id: ids)
        .update_all(COMPLETION_PAYLOAD.merge(updated_at: now))
      counts[:model_tool_invocations] += Raif::ModelToolInvocation.where(source_type: types, source_id: ids)
        .update_all(TOOL_INVOCATION_PAYLOAD.merge(updated_at: now))
    end
  end

  def in_flight_source_ids(types, ids)
    recent = IN_FLIGHT_GRACE.ago
    completions = Raif::ModelCompletion.where(source_type: types, source_id: ids, completed_at: nil, failed_at: nil)
    invocations = Raif::ModelToolInvocation.where(source_type: types, source_id: ids).unfinished
    [completions, invocations].flat_map { |relation| relation.where(updated_at: recent..).distinct.pluck(:source_id) }.uniq
  end

  # A polymorphic source records its base class, or its STI subclass on records written
  # before the base class was used, so both spellings are matched.
  def source_types(klass, rows)
    [klass.polymorphic_name, *rows.filter_map { |row| Array(row)[1] }].uniq
  end
end
