# frozen_string_literal: true

module Raif
  module Evals
    class ExpectationResult
      attr_reader :description, :status, :error
      attr_accessor :metadata
      attr_writer :error_message

      def initialize(description:, status:, error: nil, error_message: nil, metadata: nil)
        @description = description
        @status = status
        @error = error
        @error_message = error_message
        @metadata = metadata
      end

      # Falls back to the raised error's message, so an expectation recorded from a raise (such
      # as a judge that could not run) still reports why through this reader.
      def error_message
        @error_message.presence || error&.message
      end

      def passed?
        @status == :passed
      end

      def failed?
        @status == :failed
      end

      def error?
        @status == :error
      end

      def to_h
        {
          description: description,
          status: status,
          error: error_message,
          metadata: metadata
        }.compact
      end
    end
  end
end
