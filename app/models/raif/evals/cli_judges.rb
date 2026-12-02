# frozen_string_literal: true

module Raif
  module Evals
    module CliJudges
      def self.adapters
        [Claude, Codex]
      end

      def self.register!
        adapters.each do |adapter|
          adapter.llm_configs.each { |llm_config| Raif.register_llm(adapter, **llm_config) }
        end
      end
    end
  end
end
