# frozen_string_literal: true

module Raif
  module Errors
    # Raised when the provider stops a response for a reason that is neither a refusal nor a
    # truncation, and that a retry of the same request would most likely hit again (for example
    # Gemini's TOO_MANY_TOOL_CALLS). Not in the default llm_request_retriable_exceptions.
    class AbortedResponseError < StandardError
    end
  end
end
