# frozen_string_literal: true

# A MySQL `text` column holds 65,535 bytes, so a longer prompt or response could
# not be saved. PostgreSQL's `text` has no limit, so nothing changes there.
#
# MySQL copies the whole table to change a column's type and blocks writes to it
# meanwhile, so each table's columns change in one ALTER. A column that is
# already wide enough is skipped: a host can widen a large table beforehand with
# an online schema change tool, and a longtext column is not narrowed.
class WidenRaifPromptAndResponseColumnsOnMysql < ActiveRecord::Migration[7.1]
  MEDIUMTEXT_BYTES = 16_777_215

  COLUMNS = {
    raif_tasks: %w[prompt system_prompt raw_response],
    raif_model_completions: %w[system_prompt raw_response],
    raif_conversations: %w[system_prompt],
    raif_conversation_entries: %w[user_message model_response_message raw_response],
    raif_agents: %w[task system_prompt final_answer]
  }.freeze

  def up
    adapter = connection.adapter_name.downcase
    return unless adapter.include?("mysql") || adapter.include?("trilogy")

    COLUMNS.each do |table, names|
      narrow = connection.columns(table).select do |column|
        names.include?(column.name) && column.type == :text && column.limit < MEDIUMTEXT_BYTES
      end
      next if narrow.empty?

      change_table table, bulk: true do |t|
        narrow.each { |column| t.change column.name, :text, limit: MEDIUMTEXT_BYTES }
      end
    end
  end

  # The columns stay wide: narrowing them would fail on, or cut, longer values.
  def down
  end
end
