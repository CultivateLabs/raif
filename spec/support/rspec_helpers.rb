# frozen_string_literal: true

module Raif
  module RspecHelpers

    def stubbed_llm(llm_model_key, source_instance, &block)
      test_llm = Raif.llm(llm_model_key.to_sym)

      allow(test_llm).to receive(:perform_model_completion!) do |model_completion, &streaming_block|
        result = block.call(model_completion.messages, model_completion, source_instance)
        model_completion.raw_response = case result
        when String, nil then result
        else result.to_json
        end
        model_completion.completion_tokens = rand(100..2000)
        model_completion.prompt_tokens = rand(100..2000)
        model_completion.total_tokens = model_completion.completion_tokens + model_completion.prompt_tokens
        model_completion.save!

        if streaming_block && result.is_a?(String)
          result.chars.each_slice(25) do |chunk|
            streaming_block.call(model_completion, chunk.join, nil)
          end
        end

        model_completion
      end

      test_llm
    end

    # Makes a registered LLM key look retired for the current example: its config moves from
    # Raif.llm_registry to Raif.retired_llm_registry, with the given retirement fields. Both
    # registries are stubbed, so RSpec restores them after the example.
    #
    # @return [Hash] the retired config
    def retire_llm_key(llm_model_key, retirement_date: Date.new(2026, 11, 30), replacement_key: nil, migration_note: nil)
      key = llm_model_key.to_sym
      config = Raif.llm_registry.fetch(key).merge(
        retirement_date: retirement_date,
        replacement_key: replacement_key,
        migration_note: migration_note
      )

      allow(Raif).to receive(:llm_registry).and_return(Raif.llm_registry.except(key))
      allow(Raif).to receive(:retired_llm_registry).and_return(Raif.retired_llm_registry.merge(key => config))
      config
    end

    def stub_raif_task(task, &block)
      allow(Raif.config).to receive(:llm_api_requests_enabled){ true }

      if task.is_a?(Raif::Task)
        allow(task).to receive(:llm){ stubbed_llm(task.llm_model_key, task, &block) }
      else
        allow_any_instance_of(task).to receive(:llm) do |task_instance|
          stubbed_llm(task_instance.llm_model_key, task_instance, &block)
        end
      end
    end

    def stub_raif_conversation(conversation, &block)
      allow(Raif.config).to receive(:llm_api_requests_enabled){ true }

      if conversation.is_a?(Raif::Conversation)
        allow(conversation).to receive(:llm){ stubbed_llm(conversation.llm_model_key, conversation, &block) }
      else
        allow_any_instance_of(conversation).to receive(:llm) do |conversation_instance|
          stubbed_llm(conversation_instance.llm_model_key, conversation_instance, &block)
        end
      end
    end

    def stub_raif_agent(agent, &block)
      allow(Raif.config).to receive(:llm_api_requests_enabled){ true }

      if agent.is_a?(Raif::Agent)
        allow(agent).to receive(:llm){ stubbed_llm(agent.llm_model_key, agent, &block) }
      else
        allow_any_instance_of(agent).to receive(:llm) do |agent_instance|
          stubbed_llm(agent_instance.llm_model_key, agent_instance, &block)
        end
      end
    end

    # Performs the jobs of agent runs started with `run_later!`, and of
    # conversation entries with several tool calls, until none are left. Deadline
    # jobs stay queued. A run that waits for a tool with deferred completion stops
    # here: complete the invocation and call this again. Needs
    # ActiveJob::TestHelper.
    def perform_raif_run_jobs(max_rounds: 50)
      job_classes = [Raif::AgentTurnJob, Raif::ModelToolInvocationJob]

      max_rounds.times do
        pending = enqueued_jobs.select { |job| job_classes.map(&:name).include?(job["job_class"] || job[:job].to_s) }
        return if pending.empty?

        perform_enqueued_jobs(only: job_classes)
      end

      raise "Raif run jobs were still being queued after #{max_rounds} rounds"
    end

    def stub_raif_llm(llm, &block)
      llm.chat_handler = block
      allow(Raif.config).to receive(:llm_api_requests_enabled){ true }
      llm
    end

  end
end

RSpec.configure do |config|
  # Skip the exponential-backoff sleep so retry-driven tests (and tests that
  # hit retries unintentionally, e.g. a stub that returns blank) don't burn
  # wall time. Retry semantics -- count, logging, eventual raise -- are
  # preserved; only the sleep is bypassed.
  config.before(:each) do
    allow(Raif::Utils::TransientRetry).to receive(:sleep_for)
  end
end
