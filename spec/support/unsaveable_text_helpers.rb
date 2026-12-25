# frozen_string_literal: true

module UnsaveableTextHelpers
  def mysql?
    Raif::ModelCompletion.connection.adapter_name.downcase.in?(["mysql2", "trilogy"])
  end

  # Text the raw_response columns cannot store: PostgreSQL rejects a null byte,
  # which MySQL accepts, and on MySQL this is one byte over a mediumtext column.
  def unsaveable_text
    mysql? ? "a" * 16.megabytes : "abc\u0000def"
  end
end

RSpec.configure do |config|
  config.include UnsaveableTextHelpers
end
