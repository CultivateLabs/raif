# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Concerns::LlmReasoningEffort do
  let(:carbon) { Raif.llm(:google_gemini_4_carbon) }
  let(:hydrogen) { Raif.llm(:google_gemini_4_hydrogen) }
  let(:haiku) { Raif.llm(:anthropic_claude_4_5_haiku) }

  def declaring_class(parent = nil, &block)
    klass = Class.new(parent || Object) { include Raif::Concerns::LlmReasoningEffort } unless parent
    klass ||= Class.new(parent)
    klass.class_eval(&block) if block
    klass
  end

  it "is included in tasks, conversations and agents" do
    [Raif::Task, Raif::Conversation, Raif::Agent].each do |klass|
      expect(klass).to respond_to(:llm_reasoning_effort)
      expect(klass.new).to respond_to(:reasoning_effort_for)
    end
  end

  it "resolves to nil with no declaration" do
    expect(declaring_class.new.reasoning_effort_for(carbon)).to be_nil
  end

  describe "an all-models level" do
    let(:klass) { declaring_class { llm_reasoning_effort :low } }

    it "applies to a model that accepts it" do
      expect(klass.new.reasoning_effort_for(carbon)).to eq(:low)
    end

    it "is dropped with one warning per class and model key on a model that does not accept it" do
      allow(Raif.logger).to receive(:warn)

      2.times { expect(klass.new.reasoning_effort_for(haiku)).to be_nil }

      expect(Raif.logger).to have_received(:warn).with(/anthropic_claude_4_5_haiku does not accept reasoning effort :low/).once
    end

    it "warns separately for each class that drops it" do
      sibling = declaring_class { llm_reasoning_effort :low }
      allow(Raif.logger).to receive(:warn)

      klass.new.reasoning_effort_for(haiku)
      sibling.new.reasoning_effort_for(haiku)

      expect(Raif.logger).to have_received(:warn).with(/does not accept reasoning effort :low/).twice
    end

    it "accepts a string" do
      expect(declaring_class { llm_reasoning_effort "HIGH" }.new.reasoning_effort_for(carbon)).to eq(:high)
    end

    it "raises at declaration for an unknown level" do
      expect { declaring_class { llm_reasoning_effort :extreme } }.to raise_error(ArgumentError, /extreme/)
    end
  end

  describe "a per-model hash" do
    it "accepts keywords, string keys, and a hash variable" do
      overrides = { "google_gemini_4_carbon" => "medium" }

      expect(declaring_class { llm_reasoning_effort google_gemini_4_carbon: :low }.new.reasoning_effort_for(carbon)).to eq(:low)
      expect(declaring_class { llm_reasoning_effort("google_gemini_4_carbon" => :high) }.new.reasoning_effort_for(carbon)).to eq(:high)
      expect(declaring_class { llm_reasoning_effort(overrides) }.new.reasoning_effort_for(carbon)).to eq(:medium)
    end

    it "wins over the all-models level, which still applies to other models" do
      klass = declaring_class { llm_reasoning_effort :low, google_gemini_4_hydrogen: :xhigh }

      expect(klass.new.reasoning_effort_for(hydrogen)).to eq(:xhigh)
      expect(klass.new.reasoning_effort_for(carbon)).to eq(:low)
    end

    it "accepts a level and a hash variable together" do
      overrides = { google_gemini_4_hydrogen: :xhigh }
      klass = declaring_class { llm_reasoning_effort(:low, overrides) }

      expect(klass.new.reasoning_effort_for(hydrogen)).to eq(:xhigh)
    end

    it "leaves models it does not name to the next source" do
      klass = declaring_class { llm_reasoning_effort google_gemini_4_hydrogen: :xhigh }
      expect(klass.new.reasoning_effort_for(carbon)).to be_nil
    end

    it "raises on the first resolve, on any model, for a key that is neither registered nor in the manifest" do
      klass = declaring_class { llm_reasoning_effort google_gemini_4_carbn: :low }

      expect { klass.new.reasoning_effort_for(haiku) }.to raise_error(ArgumentError, /google_gemini_4_carbn.*not a known model key/)
    end

    it "raises on the first resolve, on any model, for a level the named model does not accept" do
      klass = declaring_class { llm_reasoning_effort google_gemini_4_carbon: :none }

      expect { klass.new.reasoning_effort_for(haiku) }
        .to raise_error(ArgumentError, /google_gemini_4_carbon does not accept :none.*:low, :medium, :high/)
    end

    it "checks a subclass's own declaration even after its parent passed" do
      parent = declaring_class { llm_reasoning_effort google_gemini_4_carbon: :low }
      parent.new.reasoning_effort_for(carbon)
      child = declaring_class(parent) { llm_reasoning_effort google_gemini_4_carbn: :low }

      expect { child.new.reasoning_effort_for(carbon) }.to raise_error(ArgumentError, /not a known model key/)
    end

    it "checks a declaration made after the class already passed its check" do
      klass = declaring_class { llm_reasoning_effort google_gemini_4_carbon: :low }
      klass.new.reasoning_effort_for(carbon)
      klass.llm_reasoning_effort google_gemini_4_carbn: :low

      expect { klass.new.reasoning_effort_for(carbon) }.to raise_error(ArgumentError, /not a known model key/)
    end

    it "allows a manifest key whose provider is not enabled" do
      klass = declaring_class { llm_reasoning_effort google_gemini_4_carbon: :low }
      claude = haiku
      allow(Raif).to receive(:llm_registry).and_return({})

      expect(klass.new.reasoning_effort_for(claude)).to be_nil
    end

    it "raises at declaration for a nil level or for both a hash and keywords" do
      expect { declaring_class { llm_reasoning_effort google_gemini_4_carbon: nil } }.to raise_error(ArgumentError, /nil/)
      expect { declaring_class { llm_reasoning_effort({ google_gemini_4_carbon: :low }, google_gemini_4_hydrogen: :low) } }
        .to raise_error(ArgumentError, /either/)
    end
  end

  describe "a lambda" do
    it "receives the model key and reads instance state" do
      klass = declaring_class do
        attr_accessor :effort

        llm_reasoning_effort ->(model_key) { effort if model_key == :google_gemini_4_carbon }
      end
      instance = klass.new
      instance.effort = "high"

      expect(instance.reasoning_effort_for(carbon)).to eq(:high)
      expect(instance.reasoning_effort_for(hydrogen)).to be_nil
    end

    it "can return a per-model level from its own branch" do
      klass = declaring_class { llm_reasoning_effort ->(model_key) { model_key == :google_gemini_4_carbon ? :low : nil } }
      expect(klass.new.reasoning_effort_for(carbon)).to eq(:low)
    end

    it "raises for an unknown level it returns" do
      klass = declaring_class { llm_reasoning_effort ->(_model_key) { :extreme } }
      expect { klass.new.reasoning_effort_for(carbon) }.to raise_error(ArgumentError, /extreme/)
    end
  end

  describe "inheritance" do
    it "lets a subclass replace or clear its parent's declaration" do
      parent = declaring_class { llm_reasoning_effort :low }
      replacing = declaring_class(parent) { llm_reasoning_effort :high }
      clearing = declaring_class(parent) { llm_reasoning_effort nil }

      expect(declaring_class(parent).new.reasoning_effort_for(carbon)).to eq(:low)
      expect(replacing.new.reasoning_effort_for(carbon)).to eq(:high)
      expect(clearing.new.reasoning_effort_for(carbon)).to be_nil
      expect(parent.new.reasoning_effort_for(carbon)).to eq(:low)
    end
  end
end
