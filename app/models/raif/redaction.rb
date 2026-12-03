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
#   response, response arrays, tool calls, citations, failure reason and failure body)
# - every model tool invocation whose source is the root (arguments, result and failure
#   message)
# - a task's or agent's run_with arguments declared with `run_with :name, redact: true`
#
# Kept: what the host shows its users or already copied out of the record (a task's raw
# response, an agent's final answer, a conversation entry's messages), and every cost and
# token column. Status and timing columns are kept too, except that redaction cancels the
# root's unfinished tool invocations and touches the conversation it clears. A host that
# must also erase outputs deletes those records.
#
# A root that has not finished is skipped and counted under :unfinished, because blanking a
# running agent's history or a pending task's prompt would break its run. A conversation
# entry also counts as unfinished while its follow-up after tool calls has not run, or while
# a later entry of its conversation still owes a model call, because that call reads the
# entry's tool results. A later entry not updated for Raif.config.agent_stalled_turn_resume_after
# is taken as stalled and does not block.
#
# A host that cannot wait for a root that may never finish (a worker killed mid-call, a run
# whose next step was lost) passes stalled_after:. An unfinished root not updated within it
# is marked failed, which also stops Raif::RecoverStalledRunsJob from resuming it, and is
# redacted with the finished ones. Pick a window longer than any step of a live run.
#
# Each redacted root is stamped with redacted_at. A call of a finished root can still be
# running (a tool of a canceled agent, a deferred invocation): its unfinished invocations are
# canceled, and Raif::Concerns::RedactionFence blanks whatever it saves later. A root that
# is already stamped is skipped, so a retry rewrites nothing, and a redacted task cannot run
# again (Raif::Errors::RedactedSourceError).
#
# Runs under the archive advisory lock, so no archive upload serializes a row while it is
# blanked. Raises Raif::Errors::ArchiveBusyError when an archive run or purge holds the lock.
# Call it outside a transaction: inside one, the lock is released before the writes commit,
# and an archive run can then copy the rows as they were.
#
# Returns a summary and emits it via ActiveSupport::Notifications ("redact.raif").
class Raif::Redaction
  COMPLETION_PAYLOAD = {
    messages: [], system_prompt: nil, raw_response: nil, response_array: [], response_tool_calls: nil, citations: [],
    failure_reason: nil, failure_response_body: nil
  }.freeze
  # failure_reason holds the message a host passed to fail!, which the model reads as the result.
  TOOL_INVOCATION_PAYLOAD = { tool_arguments: {}, result: {}, failure_reason: nil }.freeze
  ROOT_PAYLOADS = {
    tasks: { prompt: nil, system_prompt: nil },
    agents: { task: nil, system_prompt: nil, conversation_history: [] },
    conversation_entries: {}
  }.freeze
  BATCH_SIZE = 1_000
  # The stall window when Raif.config.agent_stalled_turn_resume_after is nil (recovery disabled).
  STALLED_ENTRY_AFTER = 30.minutes

  def self.redact!(tasks: Raif::Task.none, agents: Raif::Agent.none, conversation_entries: Raif::ConversationEntry.none, stalled_after: nil)
    new(tasks: tasks, agents: agents, conversation_entries: conversation_entries, stalled_after: stalled_after).call
  end

  # The columns of a dependent record that redaction blanks.
  def self.payload_for(klass)
    klass <= Raif::ModelCompletion ? COMPLETION_PAYLOAD : TOOL_INVOCATION_PAYLOAD
  end

  def initialize(tasks:, agents:, conversation_entries:, stalled_after: nil)
    unless stalled_after.nil? || (stalled_after.is_a?(ActiveSupport::Duration) && stalled_after.positive?)
      raise ArgumentError, "stalled_after must be nil or a positive duration"
    end

    @roots = { tasks: tasks, agents: agents, conversation_entries: conversation_entries }
    @stalled_after = stalled_after
  end

  def call
    result = nil
    acquired = Raif::ArchiveAdvisoryLock.acquire { result = redact_roots }
    unless acquired
      raise Raif::Errors::ArchiveBusyError,
        "Raif::Redaction.redact! could not acquire the archive advisory lock (an archive job run or a partition " \
          "purge is in progress); nothing was redacted, retry later"
    end

    ActiveSupport::Notifications.instrument("redact.raif", result)
    result
  end

private

  def redact_roots
    result = { redacted: Hash.new(0), unfinished: {} }
    @roots.each do |key, relation|
      selected = selection(relation)
      fail_stalled!(key, selected) if @stalled_after
      finished = finished(key, selected)
      result[:unfinished][key] = selected.count - finished.count

      finished.where(redacted_at: nil).in_batches(of: BATCH_SIZE) do |batch|
        rows = batch.pluck(:id, *(:type if relation.klass.column_names.include?("type")))
        ids = rows.map { |row| Array(row).first }
        redact_batch!(key, relation.klass, ids, source_types(relation.klass, rows), result[:redacted])
      end
    end
    result[:redacted] = result[:redacted].to_h
    result
  end

  # The records the caller selected, as a plain id condition. Filtering the caller's relation
  # directly would apply its limit after the finished filter, and in_batches drops its order,
  # so either could reach records the caller did not select.
  def selection(relation)
    ids = relation.limit_value || relation.offset_value ? relation.pluck(:id) : relation.unscope(:order).reselect(:id)
    relation.klass.where(id: ids)
  end

  def finished(key, relation)
    finished = relation.where.not(completed_at: nil).or(relation.where.not(failed_at: nil))
    finished = finished.or(relation.where.not(canceled_at: nil)) if relation.klass.column_names.include?("canceled_at")
    key == :conversation_entries ? without_pending_follow_up(finished) : finished
  end

  def fail_stalled!(key, relation)
    now = Time.current
    stalled = relation.where(redacted_at: nil).where(relation.klass.arel_table[:updated_at].lt(@stalled_after.ago))
    # Plucked first: MySQL refuses an UPDATE whose subquery reads the table it updates.
    ids = stalled.where.not(id: finished(key, relation).select(:id)).pluck(:id)
    relation.klass.where(id: ids).update_all(failed_at: now, updated_at: now) if ids.any?
  end

  # A completed entry whose follow-up after tool calls has not run, or whose conversation has
  # a later entry that still owes a model call, has a call to come that reads its tool results.
  # A later entry that stalled (no update within the recovery window) never makes that call,
  # so it does not block.
  def without_pending_follow_up(entries)
    table = Raif::ConversationEntry.quoted_table_name
    columns = Raif::ConversationEntry.arel_table
    awaiting_follow_up = columns[:tools_dispatched_at].not_eq(nil).and(columns[:finalized_at].eq(nil)).and(columns[:failed_at].eq(nil))
    stalled_before = (Raif.config.agent_stalled_turn_resume_after || STALLED_ENTRY_AFTER).ago
    entries
      .where(awaiting_follow_up.not)
      .where(<<~SQL.squish, stalled_before: stalled_before)
        NOT EXISTS (
          SELECT 1 FROM #{table} later
          WHERE later.raif_conversation_id = #{table}.raif_conversation_id
            AND later.id > #{table}.id AND later.failed_at IS NULL AND later.updated_at > :stalled_before
            AND (later.completed_at IS NULL OR (later.tools_dispatched_at IS NOT NULL AND later.finalized_at IS NULL))
        )
      SQL
  end

  # Roots are written first: Raif::Concerns::RedactionFence locks the root before a dependent
  # saves, so this order cannot deadlock with it.
  def redact_batch!(key, klass, ids, types, counts)
    now = Time.current
    Raif::ApplicationRecord.transaction do
      counts[key] += klass.where(id: ids).update_all(ROOT_PAYLOADS.fetch(key).merge(redacted_at: now))
      if key == :conversation_entries
        counts[:conversations] += Raif::Conversation.where(id: klass.where(id: ids).select(:raif_conversation_id))
          .where.not(system_prompt: nil).update_all(system_prompt: nil, updated_at: now)
      end
      redact_run_with!(klass, ids, types)
      counts[:model_completions] += Raif::ModelCompletion.where(source_type: types, source_id: ids).update_all(COMPLETION_PAYLOAD)

      invocations = Raif::ModelToolInvocation.where(source_type: types, source_id: ids)
      # complete!, fail! and a deadline then return false and write nothing.
      invocations.unfinished.update_all(canceled_at: now, updated_at: now)
      counts[:model_tool_invocations] += invocations.update_all(TOOL_INVOCATION_PAYLOAD)
    end
  end

  def redact_run_with!(klass, ids, types)
    return unless klass.include?(Raif::Concerns::RunWith)

    types.filter_map(&:safe_constantize).select { |type| type <= klass && type._redacted_run_with_args.any? }.each do |type|
      keys = type._redacted_run_with_args
      klass.where(id: ids, type: type.sti_name).where.not(run_with: nil).pluck(:id, :run_with).each do |id, run_with|
        next unless run_with.is_a?(Hash) && run_with.keys.intersect?(keys)

        klass.where(id: id).update_all(run_with: run_with.except(*keys))
      end
    end
  end

  # A polymorphic source records its base class, or its STI subclass on records written
  # before the base class was used, so both spellings are matched.
  def source_types(klass, rows)
    [klass.polymorphic_name, *rows.filter_map { |row| Array(row)[1] }].uniq
  end
end
