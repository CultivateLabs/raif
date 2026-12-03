# frozen_string_literal: true

# Keeps the payload of a model completion or tool invocation blank once its source is
# redacted. A call that is still running when Raif::Redaction runs (a tool of a canceled
# agent, a provider request, a deferred invocation the host completes later) saves what it
# holds in memory when it returns. That save runs this check, so the payload stays blank.
module Raif::Concerns::RedactionFence
  extend ActiveSupport::Concern

  included do
    before_save :blank_payload_of_redacted_source
  end

private

  def blank_payload_of_redacted_source
    payload = Raif::Redaction.payload_for(self.class)
    return unless payload.keys.any? { |column| will_save_change_to_attribute?(column) }
    return unless source_redacted?

    assign_attributes(payload)
  end

  # Locks the source row first, the order Raif::Redaction and the tool barrier use. A save
  # that races a redaction then either commits before it, and the redaction blanks the row,
  # or waits for it and reads its stamp.
  def source_redacted?
    klass = source_type&.safe_constantize
    return false if source_id.nil? || !(klass.is_a?(Class) && klass < ActiveRecord::Base)
    return false unless klass.column_names.include?("redacted_at")

    klass.unscoped.where(id: source_id).lock.pick(:redacted_at).present?
  end
end
