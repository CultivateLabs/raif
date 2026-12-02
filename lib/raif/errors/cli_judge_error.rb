# frozen_string_literal: true

module Raif
  module Errors
    # Raised by Raif::Evals::CliJudges adapters.
    class CliJudgeError < StandardError
    end

    class CliJudgeSourceError < CliJudgeError
    end

    class CliJudgeUnavailableError < CliJudgeError
    end

    class CliJudgeNotSignedInError < CliJudgeError
    end

    # Retriable: a usage or rate limit clears on its own.
    class CliJudgeRateLimitError < CliJudgeError
    end

    # Retriable: a hung CLI usually answers on a fresh process.
    class CliJudgeTimeoutError < CliJudgeError
    end

    class CliJudgeFailedError < CliJudgeError
    end
  end
end
