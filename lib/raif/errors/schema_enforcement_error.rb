# frozen_string_literal: true

module Raif
  module Errors
    # Raised when the provider reports that the model's output never matched the requested JSON
    # schema or strict tool schema. Any output that did arrive is not an answer. In the default
    # llm_request_retriable_exceptions, because the same request can succeed when sent again.
    class SchemaEnforcementError < StandardError
    end
  end
end
