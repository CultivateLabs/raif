# frozen_string_literal: true

require "rails_helper"

class Raif::TestBatchEffortTask < Raif::TestTask
  run_with :reasoning_effort

  llm_reasoning_effort ->(_model_key) { reasoning_effort }
end

class Raif::TestHydrogenTask < Raif::TestTask
  def default_llm_model_key
    :google_gemini_4_hydrogen
  end
end

class Raif::TestRollbackPromptTask < Raif::TestTask
  class PromptRollback < ActiveRecord::Rollback; end

  def build_prompt
    raise PromptRollback, "prompt rolled back"
  end
end

class Raif::TestKeySwapTask < Raif::TestTask
  before_validation { self.llm_model_key = "google_gemini_4_hydrogen" }
end

class Raif::TestVetoedCreateTask < Raif::TestTask
  after_create { raise ActiveRecord::Rollback }
end

RSpec::Matchers.define_negated_matcher :not_change, :change

RSpec.describe "Raif::Task batch preparation" do
  let(:batch) { FB.create(:raif_model_completion_batch_anthropic) }
  let(:creator) { FB.build(:raif_test_user) }

  describe ".build_for_batch" do
    it "persists the task in :pending state with prompts populated" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      expect(task).to be_persisted
      expect(task.status).to eq(:pending)
      expect(task.started_at).to be_nil
      expect(task.prompt).to eq("Tell me a joke")
      expect(task.system_prompt).to include("You are also good at telling jokes.")
    end

    it "creates a pending Raif::ModelCompletion attached to the batch" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      mc = task.raif_model_completion
      expect(mc).to be_present
      expect(mc).to be_persisted
      expect(mc).to be_pending
      expect(mc.raif_model_completion_batch).to eq(batch)
      expect(mc.source).to eq(task)
      expect(mc.llm_model_key).to eq("anthropic_claude_4_5_haiku")
      expect(mc.model_api_name).to eq("claude-haiku-4-5")
      expect(mc.system_prompt).to include("You are also good at telling jokes.")
      expect(mc.messages).to eq([{ "role" => "user", "content" => [{ "type" => "text", "text" => "Tell me a joke" }] }])
    end

    it "defaults batch_custom_id to raif_task_<id>" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      expect(task.raif_model_completion.batch_custom_id).to eq("raif_task_#{task.id}")
    end

    it "honors a caller-supplied batch_custom_id" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        batch_custom_id: "explicit-custom-id",
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      expect(task.raif_model_completion.batch_custom_id).to eq("explicit-custom-id")
    end

    it "propagates anthropic_prompt_caching_enabled from the task class" do
      task = Raif::TestCachedTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      expect(task.raif_model_completion.anthropic_prompt_caching_enabled).to be(true)
    end

    it "propagates response_format and json_response_schema for JSON tasks" do
      task = Raif::TestJsonTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )

      expect(task.raif_model_completion.response_format).to eq("json")
      # The schema is reachable from the model completion via the task source.
      expect(task.raif_model_completion.json_response_schema).to be_present
    end
  end

  describe "the batch's model" do
    let(:batch) { FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon", model_api_name: "gemini-4-carbon") }

    before do
      allow(Raif.config).to receive(:default_llm_model_key).and_return(:google_gemini_4_hydrogen)
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults)
        .and_return({ google_gemini_4_hydrogen: :xhigh, google_gemini_4_carbon: :low })
    end

    it "gives a task with no key the batch's key, so the completion uses the batch's model and levels" do
      task = Raif::TestTask.build_for_batch(batch: batch, creator: creator)

      expect(task.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.model_api_name).to eq("gemini-4-carbon")
      expect(task.raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "gives an unsaved task with no key the batch's key through add_task" do
      task = batch.add_task(Raif::TestTask.new(creator: creator))

      expect(task.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "leaves a task whose key matches the batch's unchanged" do
      task = Raif::TestTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_4_carbon")

      expect(task.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "raises on an explicit key that differs from the batch's, before any row is created" do
      expect do
        Raif::TestTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_4_hydrogen")
      end.to raise_error(ArgumentError, /uses google_gemini_4_hydrogen, but Raif::ModelCompletionBatch ##{batch.id} uses google_gemini_4_carbon/)
        .and(not_change { Raif::Task.count })
        .and(not_change { Raif::ModelCompletion.count })
    end

    it "raises when add_task is given a saved task whose key differs from the batch's" do
      task = Raif::TestTask.create!(creator: creator)
      expect(task.llm_model_key).to eq("google_gemini_4_hydrogen")

      expect { batch.add_task(task) }.to raise_error(ArgumentError, /uses google_gemini_4_hydrogen/)
        .and(not_change { Raif::ModelCompletion.count })
      expect(task.reload.llm_model_key).to eq("google_gemini_4_hydrogen")
    end

    it "keeps a task class's own default_llm_model_key, and raises when it differs from the batch's" do
      expect do
        Raif::TestHydrogenTask.build_for_batch(batch: batch, creator: creator)
      end.to raise_error(ArgumentError, /uses google_gemini_4_hydrogen, but Raif::ModelCompletionBatch ##{batch.id} uses google_gemini_4_carbon/)
        .and(not_change { Raif::Task.count })

      hydrogen_batch = FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_hydrogen",
        model_api_name: "gemini-4-hydrogen")
      task = hydrogen_batch.add_task(Raif::TestHydrogenTask.new(creator: creator))
      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_hydrogen")
    end

    it "raises when a save callback changes the key after the check, and keeps no row" do
      expect do
        batch.add_task(Raif::TestKeySwapTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon"))
      end.to raise_error(ArgumentError, /uses google_gemini_4_hydrogen, but Raif::ModelCompletionBatch ##{batch.id} uses google_gemini_4_carbon/)
        .and(not_change { Raif::Task.count })
        .and(not_change { Raif::ModelCompletion.count })
    end
  end

  describe "a task staged with no batch" do
    before do
      allow(Raif.config).to receive(:default_llm_model_key).and_return(:google_gemini_4_hydrogen)
    end

    it "builds an unattached completion for the task's own key, for the caller to attach later" do
      task = Raif::TestTask.build_for_batch(batch: nil, creator: creator, llm_model_key: "google_gemini_4_carbon")

      expect(task).to be_persisted
      expect(task.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion).to be_persisted
      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.raif_model_completion_batch).to be_nil
      expect(task.raif_model_completion.batch_custom_id).to eq("raif_task_#{task.id}")
    end

    it "gives a task with no key the default key" do
      task = Raif::TestTask.build_for_batch(batch: nil, creator: creator)

      expect(task.llm_model_key).to eq("google_gemini_4_hydrogen")
      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_hydrogen")
    end

    it "prepares a saved task" do
      task = Raif::TestTask.create!(creator: creator, llm_model_key: "google_gemini_4_carbon")

      completion = task.prepare_for_batch!(batch: nil, batch_custom_id: "staged_#{task.id}")

      expect(completion).to be_persisted
      expect(completion.raif_model_completion_batch).to be_nil
      expect(completion.batch_custom_id).to eq("staged_#{task.id}")
    end
  end

  describe "keys that the caller did not choose" do
    let(:batch) { FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon", model_api_name: "gemini-4-carbon") }

    before do
      allow(Raif.config).to receive(:default_llm_model_key).and_return(:google_gemini_4_hydrogen)
      allow(Raif.config).to receive(:llm_reasoning_effort_defaults)
        .and_return({ google_gemini_4_hydrogen: :xhigh, google_gemini_4_carbon: :low })
    end

    it "treats a key that validation filled in from the default like a blank one" do
      task = Raif::TestTask.new(creator: creator)
      task.valid?
      expect(task.llm_model_key).to eq("google_gemini_4_hydrogen")

      batch.add_task(task)

      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_carbon")
    end

    it "still raises when the caller sets the key after validation" do
      task = Raif::TestTask.new(creator: creator)
      task.valid?
      task.llm_model_key = "google_gemini_4_hydrogen"

      expect { batch.add_task(task) }.to raise_error(ArgumentError, /uses google_gemini_4_hydrogen/)
    end

    it "still raises when the caller writes the key through the attribute API after validation" do
      task = Raif::TestTask.new(creator: creator)
      task.valid?
      task[:llm_model_key] = "google_gemini_4_neon"

      expect { batch.add_task(task) }.to raise_error(ArgumentError, /uses google_gemini_4_neon/)
    end

    it "builds the completion for the new key when llm was loaded under an earlier one" do
      task = Raif::TestTask.new(creator: creator, llm_model_key: "google_gemini_4_hydrogen")
      task.llm
      task.llm_model_key = "google_gemini_4_carbon"

      batch.add_task(task)

      expect(task.raif_model_completion.llm_model_key).to eq("google_gemini_4_carbon")
      expect(task.raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "does not keep the batch's key on a task whose preparation failed" do
      task = Raif::TestBatchEffortTask.new(creator: creator, reasoning_effort: "xhigh")

      expect { batch.add_task(task) }.to raise_error(ArgumentError, /does not accept reasoning effort :xhigh/)
      expect(task.llm_model_key).to be_nil
    end
  end

  describe "a preparation that raises" do
    let(:batch) { FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon", model_api_name: "gemini-4-carbon") }

    def expect_no_rows_created(&block)
      expect(&block).to raise_error(ArgumentError, /does not accept reasoning effort :none/)
        .and(not_change { Raif::Task.count })
        .and(not_change { batch.raif_model_completions.count })
    end

    it "leaves no task behind from build_for_batch" do
      expect_no_rows_created do
        Raif::TestBatchEffortTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_4_carbon",
          reasoning_effort: "none")
      end
    end

    it "leaves no task behind from add_task" do
      task = Raif::TestBatchEffortTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none")

      expect_no_rows_created { batch.add_task(task) }
    end

    it "leaves a saved task's prompts as they were when add_task raises" do
      task = Raif::TestBatchEffortTask.create!(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none",
        prompt: "earlier prompt")

      expect_no_rows_created { batch.add_task(task) }
      expect(task.reload.prompt).to eq("earlier prompt")
    end

    it "rolls back only its own rows when the caller rescues inside an outer transaction" do
      kept = nil
      expect do
        ActiveRecord::Base.transaction do
          begin
            Raif::TestBatchEffortTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_4_carbon",
              reasoning_effort: "none")
          rescue ArgumentError
            nil
          end
          kept = Raif::TestBatchEffortTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_4_carbon",
            reasoning_effort: "low")
        end
      end.to change { Raif::Task.count }.by(1)
        .and(change { batch.raif_model_completions.count }.by(1))
      expect(kept.raif_model_completion.reasoning_effort).to eq(:low)
    end

    it "refuses to attach an object whose rolled-back row it no longer has" do
      task = Raif::TestBatchEffortTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none")

      ActiveRecord::Base.transaction do
        expect { batch.add_task(task) }.to raise_error(ArgumentError, /does not accept reasoning effort :none/)
        task.reasoning_effort = "high"
        expect { batch.add_task(task) }.to raise_error(ArgumentError, /Build a new task to retry/)
      end

      expect(batch.raif_model_completions.count).to eq(0)
    end

    it "accepts a dup of an object whose rolled-back row it no longer has" do
      task = Raif::TestBatchEffortTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon", reasoning_effort: "none")

      ActiveRecord::Base.transaction do
        expect { batch.add_task(task) }.to raise_error(ArgumentError, /does not accept reasoning effort :none/)
        copy = task.dup
        copy.reasoning_effort = "low"

        batch.add_task(copy)
        expect(Raif::Task.exists?(copy.id)).to be(true)
      end

      expect(batch.raif_model_completions.count).to eq(1)
    end

    it "re-raises the original ActiveRecord::Rollback from prompt building instead of returning the task as attached" do
      expect { batch.add_task(Raif::TestRollbackPromptTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon")) }
        .to raise_error(Raif::TestRollbackPromptTask::PromptRollback, "prompt rolled back")
        .and(not_change { Raif::Task.count })
      expect(batch.raif_model_completions.count).to eq(0)
    end

    it "raises and keeps no rows when a save callback vetoes the save with ActiveRecord::Rollback" do
      expect { batch.add_task(Raif::TestVetoedCreateTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon")) }
        .to raise_error(ActiveRecord::RecordNotSaved)
        .and(not_change { Raif::Task.count })
      expect(batch.raif_model_completions.count).to eq(0)
    end

    it "keeps the earlier completion and adds no batch entry when replacing the earlier completion fails" do
      task = batch.add_task(Raif::TestTask.new(creator: creator, llm_model_key: "google_gemini_4_carbon"))
      earlier = task.raif_model_completion
      other_batch = FB.create(:raif_model_completion_batch_google, llm_model_key: "google_gemini_4_carbon",
        model_api_name: "gemini-4-carbon")
      allow(earlier).to receive(:destroy).and_raise(ActiveRecord::RecordNotDestroyed, "cannot destroy")

      expect { other_batch.add_task(task) }.to raise_error(ActiveRecord::RecordNotDestroyed)
      expect(other_batch.raif_model_completions.count).to eq(0)
      expect(Raif::ModelCompletion.exists?(earlier.id)).to be(true)
    end
  end

  describe "#process_completion!" do
    it "marks the task failed (not completed) when the model completion failed" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )
      mc = task.raif_model_completion
      mc.failure_error = "Anthropic batch entry errored"
      mc.failure_reason = "synthetic"
      mc.failed!

      task.process_completion!(mc.reload)

      expect(task.reload).to be_failed
      expect(task).not_to be_completed
    end

    it "marks the task completed when the model completion succeeded" do
      task = Raif::TestTask.build_for_batch(
        batch: batch,
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku"
      )
      mc = task.raif_model_completion
      mc.update!(raw_response: "joke!")
      mc.completed!

      task.process_completion!(mc.reload)

      expect(task.reload).to be_completed
      expect(task.raw_response).to eq("joke!")
    end
  end

  describe "#prepare_for_batch!" do
    it "rebuilds prompts via #build_prompt / #build_system_prompt by default" do
      task = Raif::TestTask.new(creator: creator, llm_model_key: "anthropic_claude_4_5_haiku")
      task.save!
      task.update!(prompt: "stale-caller-prompt", system_prompt: "stale-caller-system-prompt")

      task.prepare_for_batch!(batch: batch)

      expect(task.prompt).to eq("Tell me a joke")
      expect(task.system_prompt).to include("You are also good at telling jokes.")
    end

    it "preserves caller-set prompts when skip_prompt_population: true" do
      task = Raif::TestTask.new(creator: creator, llm_model_key: "anthropic_claude_4_5_haiku")
      task.save!

      sentinel_prompt = "FROZEN_PROMPT_SENTINEL"
      sentinel_system_prompt = "FROZEN_SYSTEM_PROMPT_SENTINEL"
      task.update!(prompt: sentinel_prompt, system_prompt: sentinel_system_prompt)

      task.prepare_for_batch!(batch: batch, skip_prompt_population: true)

      expect(task.prompt).to eq(sentinel_prompt)
      expect(task.system_prompt).to eq(sentinel_system_prompt)
    end

    it "warns when the task's tools cannot be sent to its LLM" do
      task = Raif::TestTask.new(
        creator: creator,
        llm_model_key: "anthropic_claude_4_5_haiku",
        available_model_tools: ["Raif::ModelTools::WikipediaSearch"]
      )
      task.save!
      allow(task.llm).to receive(:supports_native_tool_use?).and_return(false)
      allow(Raif.logger).to receive(:warn)

      task.prepare_for_batch!(batch: batch)

      expect(Raif.logger).to have_received(:warn).with(
        "Raif::Llm - anthropic_claude_4_5_haiku does not support native tool use, so these tools are not sent: " \
          "Raif::ModelTools::WikipediaSearch"
      )
    end
  end

  describe "#refresh_pending_model_completion!" do
    let(:batch) { FB.create(:raif_model_completion_batch_google) }

    it "rewrites the completion from the task's current prompts, formatted for the provider" do
      task = Raif::TestTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_3_8_flash",
        batch_custom_id: "custom-1")
      completion = task.raif_model_completion
      task.update!(prompt: "Tell me a pun", system_prompt: "You tell puns.")

      task.refresh_pending_model_completion!(completion)

      completion.reload
      expect(completion.messages).to eq([{ "role" => "user", "parts" => [{ "text" => "Tell me a pun" }] }])
      expect(completion.system_prompt).to eq("You tell puns.")
      expect(completion.raif_model_completion_batch).to eq(batch)
      expect(completion.batch_custom_id).to eq("custom-1")
    end

    context "when the completion can no longer be refreshed" do
      let(:task) { Raif::TestTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_3_8_flash") }
      let(:completion) { task.raif_model_completion }

      before { task.update!(prompt: "Tell me a pun") }

      def expect_refusal(refreshing_task = task)
        expect { refreshing_task.refresh_pending_model_completion!(completion) }.to raise_error(ArgumentError)
        expect(completion.reload.messages).to eq([{ "role" => "user", "parts" => [{ "text" => "Tell me a joke" }] }])
      end

      it "refuses a loaded copy whose batch another process submitted" do
        completion
        Raif::ModelCompletionBatch.where(id: batch.id).update_all(status: "submitted", provider_batch_id: "batches/123")
        Raif::ModelCompletion.where(id: completion.id).update_all(started_at: Time.current)

        expect_refusal
      end

      it "refuses a completion that failed without starting" do
        Raif::ModelCompletion.where(id: completion.id).update_all(failed_at: Time.current)

        expect_refusal
      end

      it "refuses a completion whose source is another task" do
        other_task = Raif::TestTask.build_for_batch(batch: batch, creator: creator, llm_model_key: "google_gemini_3_8_flash",
          batch_custom_id: "other")

        expect_refusal(other_task)
      end

      it "refuses a task whose model no longer matches the batch" do
        task.update!(llm_model_key: "anthropic_claude_4_5_haiku")

        expect_refusal(Raif::TestTask.find(task.id))
      end
    end
  end
end
