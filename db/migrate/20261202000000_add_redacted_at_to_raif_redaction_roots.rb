# frozen_string_literal: true

# Set by Raif::Redaction. A model completion or tool invocation whose source is
# redacted saves no payload, so a call that returns after redaction stores nothing.
class AddRedactedAtToRaifRedactionRoots < ActiveRecord::Migration[7.1]
  def change
    add_column :raif_tasks, :redacted_at, :datetime
    add_column :raif_agents, :redacted_at, :datetime
    add_column :raif_conversation_entries, :redacted_at, :datetime
  end
end
