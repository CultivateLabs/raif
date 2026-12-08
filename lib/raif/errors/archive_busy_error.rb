# frozen_string_literal: true

module Raif
  module Errors
    # Raised by Raif::Archive.purge_partition! and Raif::Redaction.redact!
    # when the shared archive advisory lock is held (an archive job run or
    # a purge is in progress). Retryable: nothing was changed; retry once
    # the concurrent operation finishes.
    class ArchiveBusyError < StandardError
    end
  end
end
