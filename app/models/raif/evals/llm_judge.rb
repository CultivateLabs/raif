# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_tasks
#
#  id                     :bigint           not null, primary key
#  available_model_tools  :jsonb            not null
#  completed_at           :datetime
#  creator_type           :string
#  failed_at              :datetime
#  llm_model_key          :string           not null
#  prompt                 :text
#  prompt_studio_run      :boolean          default(FALSE), not null
#  raw_response           :text
#  redacted_at            :datetime
#  requested_language_key :string
#  response_format        :integer          default("text"), not null
#  run_with               :jsonb
#  source_type            :string
#  started_at             :datetime
#  system_prompt          :text
#  type                   :string           not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  creator_id             :bigint
#  source_id              :bigint
#
# Indexes
#
#  index_raif_tasks_on_completed_at           (completed_at)
#  index_raif_tasks_on_created_at             (created_at)
#  index_raif_tasks_on_creator                (creator_type,creator_id)
#  index_raif_tasks_on_failed_at              (failed_at)
#  index_raif_tasks_on_source                 (source_type,source_id)
#  index_raif_tasks_on_started_at             (started_at)
#  index_raif_tasks_on_type                   (type)
#  index_raif_tasks_on_type_and_completed_at  (type,completed_at)
#  index_raif_tasks_on_type_and_failed_at     (type,failed_at)
#  index_raif_tasks_on_type_and_started_at    (type,started_at)
#
module Raif
  module Evals
    class LlmJudge < Raif::Task
      # Set default temperature for consistent judging
      llm_temperature 0.0

      # Default to JSON response format for structured output
      llm_response_format :json

      run_with :content_to_judge # the content to judge
      run_with :additional_context # additional context to be provided to the judge

      # The model that will grade, which is the model under test unless a judge is configured. A
      # class method because Raif::Evals::Run reports it before any judge exists to ask, and the
      # two must not be able to disagree about who is judging.
      def self.resolved_llm_model_key
        Raif.config.evals_default_llm_judge_model_key.presence || Raif.config.default_llm_model_key
      end

      def default_llm_model_key
        self.class.resolved_llm_model_key
      end

      def judgment_reasoning
        parsed_response["reasoning"] if completed?
      end

      def judgment_confidence
        parsed_response["confidence"] if completed?
      end

      def low_confidence?
        judgment_confidence && judgment_confidence < 0.5
      end
    end
  end
end
