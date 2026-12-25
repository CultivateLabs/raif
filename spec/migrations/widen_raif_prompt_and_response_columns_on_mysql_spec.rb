# frozen_string_literal: true

require "rails_helper"
require Raif::Engine.root.join("db/migrate/20261224150000_widen_raif_prompt_and_response_columns_on_mysql")

RSpec.describe WidenRaifPromptAndResponseColumnsOnMysql do
  # MySQL commits the open transaction before an ALTER.
  self.use_transactional_tests = false

  let(:connection) { Raif::ModelCompletion.connection }

  def run_migration(direction = :up)
    alters = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      alters << payload[:sql] if payload[:sql].match?(/\A\s*ALTER/i)
    end
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    alters
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  def column_types(table)
    connection.columns(table).select { |column| column.type == :text }.to_h { |column| [column.name, column.sql_type] }
  end

  def set_column_types(table, types)
    connection.execute("ALTER TABLE #{table} #{types.map { |name, type| "MODIFY #{name} #{type}" }.join(", ")}")
  end

  context "on MySQL" do
    before { skip "MySQL only" unless mysql? }

    # Runs for a skipped example too.
    after do
      set_column_types(:raif_tasks, prompt: "mediumtext", system_prompt: "mediumtext", raw_response: "mediumtext") if mysql?
    end

    it "has widened every prompt and response column, and no other text column" do
      expect(column_types(:raif_tasks)).to eq("prompt" => "mediumtext", "system_prompt" => "mediumtext", "raw_response" => "mediumtext")
      expect(column_types(:raif_model_completions)).to eq(
        "system_prompt" => "mediumtext", "raw_response" => "mediumtext", "failure_reason" => "text", "failure_response_body" => "text"
      )
      expect(column_types(:raif_conversations)).to eq("system_prompt" => "mediumtext")
      expect(column_types(:raif_conversation_entries)).to eq(
        "user_message" => "mediumtext", "model_response_message" => "mediumtext", "raw_response" => "mediumtext"
      )
      expect(column_types(:raif_agents)).to eq(
        "task" => "mediumtext", "system_prompt" => "mediumtext", "final_answer" => "mediumtext", "failure_reason" => "text"
      )
    end

    it "widens a table's text columns in one ALTER and leaves wider columns alone" do
      set_column_types(:raif_tasks, prompt: "text", system_prompt: "text", raw_response: "longtext")

      expect(run_migration.size).to eq(1)
      expect(column_types(:raif_tasks)).to eq("prompt" => "mediumtext", "system_prompt" => "mediumtext", "raw_response" => "longtext")
    end

    it "keeps a column's collation" do
      set_column_types(:raif_tasks, prompt: "text COLLATE utf8mb4_bin")

      run_migration

      expect(connection.columns(:raif_tasks).find { |column| column.name == "prompt" }).to have_attributes(
        sql_type: "mediumtext", collation: "utf8mb4_bin"
      )
    end

    it "widens the columns on an adapter built on mysql2 with a name of its own" do
      set_column_types(:raif_tasks, prompt: "text")
      allow(connection).to receive(:adapter_name).and_return("Mysql2Rgeo")

      run_migration

      expect(column_types(:raif_tasks)).to include("prompt" => "mediumtext")
    end

    it "runs no ALTER when every column is wide enough" do
      expect(run_migration).to be_empty
    end

    it "leaves the columns wide when rolled back" do
      expect(run_migration(:down)).to be_empty
    end
  end

  context "on PostgreSQL" do
    before { skip "PostgreSQL only" if mysql? }

    it "changes nothing" do
      expect(run_migration).to be_empty
    end
  end
end
