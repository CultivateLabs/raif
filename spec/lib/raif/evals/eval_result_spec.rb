# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Evals::EvalResult do
  describe "#initialize" do
    it "creates an eval with description and empty expectation results" do
      eval = described_class.new(description: "test eval")

      expect(eval.description).to eq("test eval")
      expect(eval.expectation_results).to eq([])
    end
  end

  describe "#add_expectation_result" do
    it "adds expectation results" do
      eval = described_class.new(description: "test eval")
      result1 = Raif::Evals::ExpectationResult.new(description: "first", status: :passed)
      result2 = Raif::Evals::ExpectationResult.new(description: "second", status: :failed)

      eval.add_expectation_result(result1)
      eval.add_expectation_result(result2)

      expect(eval.expectation_results).to eq([result1, result2])
    end
  end

  describe "#passed?" do
    it "returns true when all expectations pass" do
      eval = described_class.new(description: "test eval")
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "first", status: :passed)
      )
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "second", status: :passed)
      )

      expect(eval.passed?).to be true
    end

    it "returns false when any expectation fails" do
      eval = described_class.new(description: "test eval")
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "first", status: :passed)
      )
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "second", status: :failed)
      )

      expect(eval.passed?).to be false
    end

    it "returns false when any expectation errors" do
      eval = described_class.new(description: "test eval")
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "first", status: :passed)
      )
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "second", status: :error)
      )

      expect(eval.passed?).to be false
    end

    it "returns true when no expectations" do
      eval = described_class.new(description: "test eval")
      expect(eval.passed?).to be true
    end
  end

  describe "#errored?" do
    def result_with(*statuses)
      described_class.new(description: "test eval").tap do |eval|
        statuses.each_with_index do |status, index|
          eval.add_expectation_result(Raif::Evals::ExpectationResult.new(description: "e#{index}", status: status))
        end
      end
    end

    it "is true when any expectation raised" do
      expect(result_with(:passed, :error)).to be_errored
    end

    # The distinction the whole thing exists for: a failure is a measurement, an error is not.
    it "is false when an expectation merely failed" do
      expect(result_with(:passed, :failed)).not_to be_errored
    end

    # Even beside a failure: if the failure won, which runs drop out would depend on their outcome,
    # and an outage would bias the pass rate downward.
    it "is true when another expectation failed" do
      expect(result_with(:failed, :error)).to be_errored
    end

    it "is false when there are no expectations at all" do
      expect(result_with).not_to be_errored
    end
  end

  describe "#to_h" do
    it "converts to hash with all data" do
      eval = described_class.new(description: "test eval")
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "first", status: :passed)
      )
      eval.add_expectation_result(
        Raif::Evals::ExpectationResult.new(description: "second", status: :failed)
      )

      expect(eval.to_h).to eq({
        description: "test eval",
        passed: false,
        expectation_results: [
          { description: "first", status: :passed },
          { description: "second", status: :failed }
        ],
        usage: {
          model_completions: 0,
          prompt_tokens: 0,
          completion_tokens: 0,
          total_tokens: 0,
          total_cost: 0.0
        },
        model_completions: []
      })
    end

    it "marks an errored result, and omits the key when nothing errored" do
      errored = described_class.new(description: "test eval")
      errored.add_expectation_result(Raif::Evals::ExpectationResult.new(description: "first", status: :error))

      failed = described_class.new(description: "test eval")
      failed.add_expectation_result(Raif::Evals::ExpectationResult.new(description: "first", status: :failed))

      expect(errored.to_h).to include(passed: false, errored: true)
      expect(failed.to_h).to include(passed: false)
      expect(failed.to_h).not_to have_key(:errored)
    end
  end

  describe "#record_model_completions" do
    let(:eval) { described_class.new(description: "test eval") }

    let(:model_completion) do
      FB.create(
        :raif_model_completion,
        llm_model_key: "raif_test_llm",
        model_api_name: "raif-test-llm",
        prompt_tokens: 100,
        completion_tokens: 25,
        total_tokens: 125
      )
    end

    it "serializes model completions and aggregates usage" do
      eval.record_model_completions([model_completion])

      expect(eval.model_completions.size).to eq(1)
      serialized = eval.model_completions.first
      expect(serialized[:llm_model_key]).to eq("raif_test_llm")
      expect(serialized[:prompt_tokens]).to eq(100)
      expect(serialized[:completion_tokens]).to eq(25)
      expect(serialized[:messages]).to eq(model_completion.messages)
      expect(serialized[:response]).to eq(model_completion.raw_response)

      expect(eval.usage).to include(
        model_completions: 1,
        prompt_tokens: 100,
        completion_tokens: 25,
        total_tokens: 125
      )
    end

    it "keeps each tool call's name and arguments under :summary, without the text or provider metadata" do
      allow(Raif.config).to receive(:evals_capture_model_completions).and_return(:summary)
      model_completion.update!(response_tool_calls: [
        { "provider_tool_call_id" => "call_1", "name" => "get_weather", "arguments" => { "city" => "Paris" },
          "provider_metadata" => { "reasoning_items" => ["encrypted"] } }
      ])

      eval.record_model_completions([model_completion], capture_mode: :summary)

      serialized = eval.model_completions.first
      expect(serialized[:response_tool_calls]).to eq([{ "name" => "get_weather", "arguments" => { "city" => "Paris" } }])
      expect(serialized).not_to include(:system_prompt, :messages, :response)
    end

    it "keeps the full completions as a transcript when a transcripts directory is configured" do
      allow(Raif.config).to receive(:evals_transcripts_dir).and_return("tmp/transcripts")
      eval = described_class.new(description: "test eval", eval_id: "MyEvalSet#test-abc123", case_id: "atom", run_index: 1)

      eval.record_model_completions([model_completion], capture_mode: :summary)

      transcript = eval.transcript_h
      expect(transcript).to include(description: "test eval", eval_id: "MyEvalSet#test-abc123", case_id: "atom", run_index: 1)
      expect(transcript[:model_completions].first[:messages]).to eq(model_completion.messages)
      expect(eval.to_h).not_to have_key(:transcript)
    end

    it "keeps no transcript when no transcripts directory is configured" do
      eval.record_model_completions([model_completion])

      expect(eval.transcript_h).to be_nil
    end

    it "includes serialized completions and usage in to_h" do
      eval.record_model_completions([model_completion])

      hash = eval.to_h
      expect(hash[:model_completions].size).to eq(1)
      expect(hash[:usage][:total_tokens]).to eq(125)
    end
  end

  # An eval whose setup raised never reaches #record_model_completions, so the key's presence
  # comes from the initial value. It has to track the configured mode, or that one result
  # carries an empty array under :none while every sibling omits the key.
  describe "a result that recorded no completions" do
    it "omits the key under :none, matching the results that did record" do
      allow(Raif.config).to receive(:evals_capture_model_completions).and_return(:none)

      expect(described_class.new(description: "setup raised").to_h).not_to have_key(:model_completions)
    end

    [:full, :summary].each do |mode|
      it "keeps the empty array under #{mode.inspect}" do
        allow(Raif.config).to receive(:evals_capture_model_completions).and_return(mode)

        expect(described_class.new(description: "setup raised").to_h[:model_completions]).to eq([])
      end
    end
  end
end
