# frozen_string_literal: true

module Raif
  module Errors
    # Raised when a model call or a task run starts for a record that Raif::Redaction
    # redacted. Not retried: the record's inputs are erased, so a retry cannot succeed.
    class RedactedSourceError < StandardError
    end
  end
end
