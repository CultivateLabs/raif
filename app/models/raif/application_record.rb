# frozen_string_literal: true

class Raif::ApplicationRecord < Raif.config.model_superclass.constantize
  include Raif::Concerns::BooleanTimestamp

  self.abstract_class = true

  scope :newest_first, -> { order(created_at: :desc) }
  scope :oldest_first, -> { order(created_at: :asc) }

  # Returns a scope that checks if a JSON column is not blank (not null and not empty array)
  # @param column_name [Symbol, String] the name of the JSON column
  # @return [ActiveRecord::Relation]
  def self.where_json_not_blank(column_name)
    quoted_column = connection.quote_column_name(column_name.to_s)

    case connection.adapter_name.downcase
    when "postgresql"
      where.not(column_name => nil)
        .where("jsonb_array_length(#{quoted_column}) > 0")
    when "mysql2", "trilogy"
      where.not(column_name => nil)
        .where("JSON_LENGTH(#{quoted_column}) > 0")
    else
      raise "Unsupported database: #{connection.adapter_name}"
    end
  end

  # MySQL's "Incorrect string value", for text the column's character set cannot hold.
  MYSQL_INCORRECT_STRING_VALUE = 1366

  # Whether a save failed because of a value in it: text too long for its column, or text
  # the database cannot store, such as a null byte on PostgreSQL. Saving again without the
  # value can succeed. A deadlock or a lost connection is false: it can end the whole
  # transaction, so its caller must see it.
  def self.unsaveable_value_error?(error)
    case error
    when ActiveRecord::ValueTooLong
      true
    when ActiveRecord::StatementInvalid
      cause = error.cause
      return true if defined?(PG::DataException) && cause.is_a?(PG::DataException)

      (cause.try(:error_number) || cause.try(:error_code)) == MYSQL_INCORRECT_STRING_VALUE
    when ArgumentError
      error.message.include?("null byte")
    else
      false
    end
  end

  def self.table_name_prefix
    "raif_"
  end
end
