# frozen_string_literal: true

module Raif
  module Errors
    # Subclasses ArgumentError, which Raif.llm raises for an unknown key, so
    # existing rescues still match.
    class RetiredModelError < ArgumentError
      attr_reader :key, :retirement_date, :replacement_key

      # @param key [Symbol, String] the retired model key
      # @param config [Hash] its config from Raif.retired_llm_registry
      def self.for(key, config)
        new(sentence(key, config), key: key, retirement_date: config[:retirement_date], replacement_key: config[:replacement_key])
      end

      # The full retirement sentence. Validation errors leave out the migration note.
      def self.sentence(key, config, migration_note: true)
        details = Raif::Llm.retirement_details(
          retirement_date: config[:retirement_date],
          replacement_key: config[:replacement_key],
          migration_note: (config[:migration_note] if migration_note)
        )
        "Raif model :#{key}#{details}"
      end

      def initialize(message = nil, key: nil, retirement_date: nil, replacement_key: nil)
        super(message)
        @key = key&.to_sym
        @retirement_date = retirement_date
        @replacement_key = replacement_key
      end
    end
  end
end
