# frozen_string_literal: true

module UnsaveableResponseHelpers
  def mysql?
    Raif::ModelCompletion.connection.adapter_name.downcase.in?(["mysql2", "trilogy"])
  end

  # Response attributes of a Raif::ModelCompletion that the database rejects: on MySQL,
  # text one byte over a mediumtext column, and on PostgreSQL, a number over jsonb's limit
  # of 131,072 digits. Both fail in the database, not in the adapter.
  def unsaveable_response
    mysql? ? { raw_response: "a" * 16.megabytes } : { response_array: [{ "number" => 10**131_072 }] }
  end
end

RSpec.configure do |config|
  config.include UnsaveableResponseHelpers
end
