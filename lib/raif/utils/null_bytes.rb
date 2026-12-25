# frozen_string_literal: true

# PostgreSQL cannot store a null byte in a text or jsonb column, so a single one makes
# the whole save fail.
module Raif::Utils::NullBytes
  # Hash keys are not stripped, so a null byte in a key still fails the save on PostgreSQL.
  def self.strip(value)
    case value
    when String
      value.delete("\u0000")
    when Hash
      value.transform_values { |v| strip(v) }
    when Array
      value.map { |v| strip(v) }
    else
      value
    end
  end
end
