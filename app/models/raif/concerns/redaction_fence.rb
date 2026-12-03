# frozen_string_literal: true

# Keeps the payload of a model completion or tool invocation blank once its source is
# redacted. A call that is still running when Raif::Redaction runs (a tool of a canceled
# agent, a provider request, a deferred invocation the host completes later) saves what it
# holds in memory when it returns. That save runs this check, so the payload stays blank.
module Raif::Concerns::RedactionFence
  extend ActiveSupport::Concern

  # The classes Raif::Redaction stamps with redacted_at. A host model with its own
  # redacted_at column is not one of them.
  REDACTION_ROOTS = ["Raif::Task", "Raif::Agent", "Raif::ConversationEntry"].freeze

  included do
    before_save :blank_payload_of_redacted_source
  end

  # True once a save found the source redacted and stored a blank payload.
  def payload_redacted?
    @payload_redacted == true
  end

private

  def blank_payload_of_redacted_source
    payload = Raif::Redaction.payload_for(self.class)
    return unless payload.keys.any? { |column| will_save_change_to_attribute?(column) }
    return unless source_redacted?

    assign_attributes(payload)
    @payload_redacted = true
  end

  # Locks the source row first, the order Raif::Redaction and the tool barrier use. A save
  # that races a redaction then either commits before it, and the redaction blanks the row,
  # or waits for it and reads its stamp.
  def source_redacted?
    klass = redaction_root_class
    return false if klass.nil? || source_id.nil?

    klass.unscoped.where(id: source_id).lock.pick(:redacted_at).present?
  end

  # Resolves source_type the way the polymorphic association does, so a short stored name
  # (store_full_class_name = false) is found too.
  def redaction_root_class
    return if source_type.blank?

    klass = ActiveRecord::Base.polymorphic_class_for(source_type)
    klass if REDACTION_ROOTS.any? { |root| klass <= root.constantize }
  rescue NameError, ArgumentError
    nil
  end
end
