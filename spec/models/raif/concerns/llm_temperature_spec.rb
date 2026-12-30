# frozen_string_literal: true

require "rails_helper"

class Raif::TestClearedTemperatureTask < Raif::TestTask
  llm_temperature nil
end

RSpec.describe Raif::Concerns::LlmTemperature do
  let(:creator) { FB.create(:raif_test_user) }

  describe "the class setting" do
    it "is unset on Raif::Task" do
      expect(Raif::Task.temperature).to be_nil
    end

    it "clears an inherited value with llm_temperature nil" do
      expect(Raif::TestTask.temperature).to eq(0.5)
      expect(Raif::TestClearedTemperatureTask.temperature).to be_nil
    end

    it "rejects a value outside 0 to 1" do
      task_class = Class.new(Raif::Task)

      expect { task_class.llm_temperature(1.5) }.to raise_error(ArgumentError, /nil or a number between 0 and 1/)
      expect { task_class.llm_temperature("0.5") }.to raise_error(ArgumentError)
    end
  end

  describe "the temperature a task run saves" do
    def run_task(task_class)
      stub_raif_task(task_class) { "Why did the chicken cross the road?" }
      task_class.run(creator: creator).raif_model_completion.reload.temperature
    end

    def register_test_llm_temperature(temperature)
      registry = Raif.llm_registry
      allow(Raif).to receive(:llm_registry).and_return(
        registry.merge(raif_test_llm: registry.fetch(:raif_test_llm).merge(temperature: temperature))
      )
    end

    it "uses the task's temperature over the registration and the config" do
      register_test_llm_temperature(0.4)
      allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

      expect(run_task(Raif::TestTask)).to eq(0.5)
    end

    it "falls back to the registration when the task clears its temperature" do
      register_test_llm_temperature(0.4)
      allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

      expect(run_task(Raif::TestClearedTemperatureTask)).to eq(0.4)
    end

    it "falls back to the config when neither the task nor the registration sets one" do
      allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

      expect(run_task(Raif::TestClearedTemperatureTask)).to eq(0.3)
    end

    it "saves no temperature when nothing sets one" do
      expect(run_task(Raif::TestClearedTemperatureTask)).to be_nil
    end
  end
end
