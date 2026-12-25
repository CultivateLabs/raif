# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::ApplicationRecord do
  describe ".unsaveable_value_error?" do
    def error_from
      Raif::ModelCompletion.transaction(requires_new: true) { yield }
      raise "expected the block to raise"
    rescue ActiveRecord::StatementInvalid, ArgumentError => e
      e
    end

    it "is true for text a column cannot store" do
      completion = FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm")

      expect(described_class.unsaveable_value_error?(error_from { completion.update!(raw_response: unsaveable_text) })).to be(true)
    end

    it "is true for a null byte in a PostgreSQL JSON column" do
      skip "PostgreSQL only" if mysql?
      completion = FB.create(:raif_model_completion, llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm")

      expect(described_class.unsaveable_value_error?(error_from { completion.update!(citations: [{ "title" => "a\u0000b" }]) })).to be(true)
    end

    it "is true for a character outside a MySQL column's character set" do
      skip "MySQL only" unless mysql?
      connection = Raif::ModelCompletion.connection
      connection.execute("CREATE TEMPORARY TABLE raif_utf8mb3_probe (value text CHARACTER SET utf8mb3)")

      error = error_from { connection.execute("INSERT INTO raif_utf8mb3_probe VALUES ('\u{1F600}')") }

      expect(described_class.unsaveable_value_error?(error)).to be(true)
    ensure
      connection&.execute("DROP TEMPORARY TABLE IF EXISTS raif_utf8mb3_probe")
    end

    it "is false for other errors" do
      syntax_error = error_from { Raif::ModelCompletion.connection.execute("SELEKT 1") }

      [
        syntax_error,
        ActiveRecord::Deadlocked.new("deadlock"),
        ActiveRecord::ConnectionFailed.new("gone"),
        ArgumentError.new("wrong number of arguments"),
        Raif::Errors::BlankResponseError.new("blank")
      ].each do |error|
        expect(described_class.unsaveable_value_error?(error)).to be(false), "expected false for #{error.class}"
      end
    end
  end
end
