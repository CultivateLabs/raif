# frozen_string_literal: true

require "rails_helper"

class Raif::TestMinimalEffortTask < Raif::TestTask
  llm_reasoning_effort :minimal
end

class Raif::TestLowEffortTask < Raif::TestTask
  llm_reasoning_effort :low
end

class Raif::TestNamedEffortTask < Raif::TestTask
  llm_reasoning_effort :low, google_gemini_4_hydrogen: :xhigh
end

class Raif::TestRunEffortTask < Raif::TestTask
  run_with :reasoning_effort

  llm_reasoning_effort ->(_model_key) { reasoning_effort }
end

RSpec.describe "Reasoning effort wiring" do
  let(:creator) { FB.create(:raif_test_user) }

  # The warning is once per process; clear it so each example sees its own.
  before { Raif::Concerns::LlmReasoningEffort::WARNED.clear }

  def run_task(task_class, llm_model_key, **args)
    stub_raif_task(task_class) { |_messages| "A joke" }
    task_class.run(creator: creator, llm_model_key: llm_model_key, **args)
  end

  describe "Raif::Task" do
    it "drops an all-models level the model does not accept and falls through to the host default" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_hydrogen: :low })
      allow(Raif.logger).to receive(:warn)

      task = run_task(Raif::TestMinimalEffortTask, "google_gemini_4_hydrogen")

      expect(task).to be_completed
      expect(task.raif_model_completion.reasoning_effort).to eq(:low)
      expect(Raif.logger).to have_received(:warn).with(/google_gemini_4_hydrogen does not accept reasoning effort :minimal/)
    end

    it "lets a named entry win over the all-models level" do
      expect(run_task(Raif::TestNamedEffortTask, "google_gemini_4_hydrogen").raif_model_completion.reasoning_effort).to eq(:xhigh)
      expect(run_task(Raif::TestNamedEffortTask, "google_gemini_4_carbon").raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "uses a per-run level from a lambda, and the host default when the lambda returns nil" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })

      expect(run_task(Raif::TestRunEffortTask, "google_gemini_4_carbon", reasoning_effort: "high").raif_model_completion.reasoning_effort)
        .to eq(:high)
      expect(run_task(Raif::TestRunEffortTask, "google_gemini_4_carbon").raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "applies the host default to a task with no declaration" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })
      expect(run_task(Raif::TestTask, "google_gemini_4_carbon").raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "raises from Task#run, and Task.run returns a failed task with no completion, on an unsupported level" do
      stub_raif_task(Raif::TestRunEffortTask) { |_messages| "A joke" }
      allow(Rails.error).to receive(:report)

      task = Raif::TestRunEffortTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none")
      task.save!
      expect { task.run }.to raise_error(ArgumentError, /does not accept reasoning effort :none/)

      failed = Raif::TestRunEffortTask.run(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none")
      expect(failed).to be_failed
      expect(failed.raif_model_completion).to be_nil
    end

    describe "batch" do
      let(:batch) { FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon", model_api_name: "gemini-4-carbon") }

      it "saves the resolved level when the completion is prepared" do
        task = Raif::TestRunEffortTask.build_for_batch(
          batch: batch, batch_custom_id: "t1", creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "medium"
        )

        expect(task.raif_model_completion.reasoning_effort).to eq(:medium)
      end

      it "re-resolves the level when a pending completion is refreshed" do
        task = Raif::TestRunEffortTask.build_for_batch(
          batch: batch, batch_custom_id: "t1", creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "medium"
        )
        completion = task.raif_model_completion

        task.reasoning_effort = "high"
        task.refresh_pending_model_completion!(completion)
        expect(completion.reload.reasoning_effort).to eq(:high)

        task.reasoning_effort = nil
        task.refresh_pending_model_completion!(completion)
        expect(completion.reload.request_settings).not_to have_key("reasoning_effort")
      end

      it "saves the host default for a task with no declaration" do
        allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_carbon: :low })

        task = Raif::TestTask.build_for_batch(batch: batch, batch_custom_id: "t1", creator: creator, llm_model_key: "google_gemini_4_carbon")

        expect(task.raif_model_completion.reasoning_effort).to eq(:low)
      end
    end
  end

  describe "the Google request, end to end" do
    let(:base_url) { "https://generativelanguage.googleapis.com/v1beta/models/gemini-4-hydrogen" }
    let(:response_body) do
      {
        candidates: [{ content: { role: "model", parts: [{ text: "A joke" }] }, finishReason: "STOP" }],
        usageMetadata: { promptTokenCount: 5, candidatesTokenCount: 2, totalTokenCount: 7 }
      }
    end

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ google_gemini_4_hydrogen: :low })
      allow(Raif.logger).to receive(:warn)
    end

    it "drops the task's :minimal on Hydrogen, warns once, and sends the host default" do
      sent = nil
      stub_request(:post, "#{base_url}:generateContent").to_return do |request|
        sent = JSON.parse(request.body)
        { status: 200, headers: { "Content-Type" => "application/json" }, body: response_body.to_json }
      end

      task = Raif::TestMinimalEffortTask.run(creator: creator, llm_model_key: "google_gemini_4_hydrogen")

      expect(task).to be_completed
      expect(sent.dig("generationConfig", "thinkingConfig")).to eq("thinkingLevel" => "LOW")
      expect(Raif.logger).to have_received(:warn).with(/does not accept reasoning effort :minimal/).once
    end

    it "sends the level on a streaming request" do
      sent = nil
      stub_request(:post, "#{base_url}:streamGenerateContent?alt=sse").to_return do |request|
        sent = JSON.parse(request.body)
        { status: 200, headers: { "Content-Type" => "text/event-stream" }, body: "data: #{response_body.to_json}\n\n" }
      end

      task = Raif::TestTask.run(creator: creator, llm_model_key: "google_gemini_4_hydrogen") { |*| }

      expect(task).to be_completed
      expect(sent.dig("generationConfig", "thinkingConfig")).to eq("thinkingLevel" => "LOW")
    end
  end

  describe "the OpenAI request, end to end" do
    let(:base_url) { Raif.config.open_ai_base_url }

    before do
      allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
      Raif.register_llm(Raif::Llms::OpenAiCompletions, key: :effort_wiring_completions, api_name: "wiring-model",
        capabilities: { reasoning_effort_levels: %i[low high] })
      Raif.register_llm(Raif::Llms::OpenAiResponses, key: :effort_wiring_responses, api_name: "wiring-model",
        capabilities: { reasoning_effort_levels: %i[low high] })
    end

    after do
      Raif.llm_registry.delete(:effort_wiring_completions)
      Raif.llm_registry.delete(:effort_wiring_responses)
    end

    it "sends reasoning_effort on Chat Completions" do
      sent = nil
      stub_request(:post, "#{base_url}/chat/completions").to_return do |request|
        sent = JSON.parse(request.body)
        {
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            choices: [{ message: { role: "assistant", content: "A joke" }, finish_reason: "stop" }],
            usage: { prompt_tokens: 5, completion_tokens: 2, total_tokens: 7 }
          }.to_json
        }
      end

      task = Raif::TestLowEffortTask.run(creator: creator, llm_model_key: "effort_wiring_completions")

      expect(task).to be_completed
      expect(task.raif_model_completion.request_settings["reasoning_effort"]).to eq("low")
      expect(sent["reasoning_effort"]).to eq("low")
    end

    it "sends reasoning.effort on Responses" do
      sent = nil
      stub_request(:post, "#{base_url}/responses").to_return do |request|
        sent = JSON.parse(request.body)
        {
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            output: [{ type: "message", role: "assistant", content: [{ type: "output_text", text: "A joke" }] }],
            usage: { input_tokens: 5, output_tokens: 2, total_tokens: 7 }
          }.to_json
        }
      end

      task = Raif::TestLowEffortTask.run(creator: creator, llm_model_key: "effort_wiring_responses")

      expect(task).to be_completed
      expect(task.raif_model_completion.request_settings["reasoning_effort"]).to eq("low")
      expect(sent["reasoning"]).to eq({ "effort" => "low" })
    end

    it "sends max on Responses through a host default" do
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults).and_return({ open_ai_responses_gpt_5_6_terra: :max })
      sent = nil
      stub_request(:post, "#{base_url}/responses").to_return do |request|
        sent = JSON.parse(request.body)
        {
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            output: [{ type: "message", role: "assistant", content: [{ type: "output_text", text: "A joke" }] }],
            usage: { input_tokens: 5, output_tokens: 2, total_tokens: 7 }
          }.to_json
        }
      end

      llm = Raif.llm(:open_ai_responses_gpt_5_6_terra)
      completion = llm.chat(message: "Tell me a joke")

      expect(completion).to be_present
      expect(Raif::ModelCompletion.last.request_settings["reasoning_effort"]).to eq("max")
      expect(sent["reasoning"]).to eq({ "effort" => "max" })
    end
  end

  describe "Raif::Conversation" do
    let(:conversation) { FB.create(:raif_conversation, :with_entries, entries_count: 1, creator: creator, llm_model_key: "google_gemini_4_carbon") }

    it "passes the class's level to the model" do
      allow(conversation).to receive(:reasoning_effort_for).and_return(:low)
      stub_raif_conversation(conversation) { |_messages| "Hello" }

      completion = conversation.prompt_model_for_entry_response(entry: conversation.entries.first)

      expect(completion.reasoning_effort).to eq(:low)
    end

    it "marks the entry failed on an unsupported level" do
      allow(conversation).to receive(:reasoning_effort_for).and_return(:none)
      allow(Rails.error).to receive(:report)
      stub_raif_conversation(conversation) { |_messages| "Hello" }
      entry = conversation.entries.first

      expect do
        expect(conversation.prompt_model_for_entry_response(entry: entry)).to be_nil
      end.not_to change(Raif::ModelCompletion, :count)
      expect(entry.reload).to be_failed
    end
  end

  describe "Raif::Agent" do
    let(:agent) do
      Raif::Agents::NativeToolCallingAgent.new(
        creator: creator,
        source: creator,
        task: "What is the capital of France?",
        max_iterations: 2,
        available_model_tools: [Raif::ModelTools::WikipediaSearch],
        llm_model_key: "google_gemini_4_carbon"
      )
    end

    it "passes the class's level to the model on each iteration" do
      allow(agent).to receive(:reasoning_effort_for).and_return(:low)
      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = [
          { "provider_tool_call_id" => "call_answer", "name" => "agent_final_answer", "arguments" => { "final_answer" => "Paris" } }
        ]
        nil
      end

      agent.run!

      expect(agent.reload).to be_completed
      expect(agent.raif_model_completions.map(&:reasoning_effort)).to all(eq(:low))
    end
  end
end
