# frozen_string_literal: true

# PostgreSQL cannot store a null byte in a text or jsonb column, so a single one makes
# the whole save fail.
module Raif::Utils::NullBytes
  # Removes null bytes from a string, or from every string value in nested hashes and
  # arrays. Hash keys are left as they are. Returns any other value unchanged.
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
