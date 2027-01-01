# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Running stored records whose model was retired" do
  let(:creator) { FB.create(:raif_test_user) }

  it "refuses to re-run a stored task, raising RetiredModelError and leaving the task unchanged" do
    task = FB.create(:raif_test_task, creator: creator, llm_model_key: "raif_test_llm")
    retire_llm_key(:raif_test_llm)
    task = Raif::Task.find(task.id)

    expect { task.re_run }.to raise_error(Raif::Errors::RetiredModelError)
    expect(task.reload.status).to eq(:pending)
  end

  it "fails a native tool calling agent run in process" do
    agent = FB.create(:raif_native_tool_calling_agent, creator: creator, llm_model_key: "raif_test_llm")
    retire_llm_key(:raif_test_llm, replacement_key: :raif_new_llm)
    agent = Raif::Agent.find(agent.id)

    expect { agent.run! }.to raise_error(Raif::Errors::RetiredModelError)

    agent.reload
    expect(agent.failed_at).to be_present
    expect(agent.failure_reason).to eq("Raif model :raif_test_llm was retired on 2026-11-30. Use :raif_new_llm instead.")
  end

  it "fails a native tool calling agent run in background jobs" do
    agent = FB.create(:raif_native_tool_calling_agent, creator: creator, llm_model_key: "raif_test_llm")
    retire_llm_key(:raif_test_llm)
    agent = Raif::Agent.find(agent.id)
    allow(Rails.error).to receive(:report)

    perform_enqueued_jobs { agent.run_later! }

    agent.reload
    expect(agent.failed_at).to be_present
    expect(agent.failure_reason).to start_with("Raif model :raif_test_llm was retired")
    expect(Rails.error).to have_received(:report).with(an_instance_of(Raif::Errors::RetiredModelError), anything)
  end
end
