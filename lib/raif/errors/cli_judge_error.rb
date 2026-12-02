# frozen_string_literal: true

module Raif
  module Errors
    class CliJudgeError < StandardError
    end

    class CliJudgeSourceError < CliJudgeError
    end

    class CliJudgeUnavailableError < CliJudgeError
    end

    class CliJudgeNotSignedInError < CliJudgeError
    end

    # Retriable: transient throttling or an overloaded provider.
    class CliJudgeRateLimitError < CliJudgeError
    end

    # Not retriable: the signed-in account's usage allowance is spent, and it resets hours later.
    class CliJudgeUsageLimitError < CliJudgeError
    end

    # Retriable: a hung CLI usually answers on a fresh process.
    class CliJudgeTimeoutError < CliJudgeError
    end

    class CliJudgeFailedError < CliJudgeError
    end
  end
end
