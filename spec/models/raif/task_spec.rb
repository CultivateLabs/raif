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
require "rails_helper"

RSpec.describe Raif::Task, type: :model do
  describe "#requested_language_key" do
    it "does not permit invalid language keys" do
      task = FB.build(:raif_task, requested_language_key: "invalid")
      expect(task.valid?).to eq(false)
      expect(task.errors[:requested_language_key]).to include("is not included in the list")
    end

    it "permits a regional variant of a supported language" do
      task = FB.build(:raif_task, requested_language_key: "en_gb")
      expect(task.valid?).to eq(true)
      expect(task.system_prompt_language_preference).to include("Please respond in British English.")
    end
  end

  describe "#llm_model_key" do
    it "does not permit invalid model names" do
      task = FB.build(:raif_task, llm_model_key: "invalid")
      expect(task.valid?).to eq(false)
      expect(task.errors[:llm_model_key]).to include("is not included in the list")
    end
  end

  describe ".run" do
    let(:user) { FB.create(:raif_test_user) }

    context "for a task requesting a text response" do
      before do
        stub_raif_task(Raif::TestTask) do |_messages|
          "Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense."
        end
      end

      context "when a source is provided" do
        it "runs the task" do
          task = Raif::TestTask.run(creator: user, source: user)
          expect(task).to be_persisted
          expect(task.source).to eq(user)
          expect(task.creator).to eq(user)
        end
      end

      context "when no language preference is set" do
        it "runs the task" do
          task = Raif::TestTask.run(creator: user)
          expect(task).to be_persisted
          expect(task.creator).to eq(user)
          expect(task.source).to eq(nil)
          expect(task.started_at).to be_present
          expect(task.completed_at).to be_present
          expect(task.prompt).to eq("Tell me a joke")
          expect(task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes.")
          expect(task.response_format).to eq("text")
          expect(task.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.parsed_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.requested_language_key).to be_nil

          expect(task.raif_model_completion).to be_persisted
          expect(task.raif_model_completion.source).to eq(task)
          expect(task.raif_model_completion.temperature).to eq(0.5) # Raif::TestTask sets the temperature to 0.5
          expect(task.raif_model_completion.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
        end
      end

      context "when a language preference is set" do
        it "runs the task" do
          task = Raif::TestTask.run(creator: user, requested_language_key: "es")
          expect(task).to be_persisted
          expect(task.creator).to eq(user)
          expect(task.source).to eq(nil)
          expect(task.started_at).to be_present
          expect(task.completed_at).to be_present
          expect(task.prompt).to eq("Tell me a joke")
          expect(task.system_prompt).to eq("You are a helpful assistant.\nYou're collaborating with teammate who speaks Spanish. Please respond in Spanish.\nYou are also good at telling jokes.") # rubocop:disable Layout/LineLength
          expect(task.response_format).to eq("text")
          expect(task.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.parsed_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.requested_language_key).to eq("es")

          expect(task.raif_model_completion).to be_persisted
          expect(task.raif_model_completion.source).to eq(task)
          expect(task.raif_model_completion.temperature).to eq(0.5) # Raif::TestTask sets the temperature to 0.5
          expect(task.raif_model_completion.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
        end
      end

      context "when the creator has a language preference" do
        it "runs the task" do
          allow(user).to receive(:preferred_language_key).and_return("de")
          task = Raif::TestTask.run(creator: user)
          expect(task).to be_persisted
          expect(task.creator).to eq(user)
          expect(task.source).to eq(nil)
          expect(task.started_at).to be_present
          expect(task.completed_at).to be_present
          expect(task.prompt).to eq("Tell me a joke")
          expect(task.system_prompt).to eq("You are a helpful assistant.\nYou're collaborating with teammate who speaks German. Please respond in German.\nYou are also good at telling jokes.") # rubocop:disable Layout/LineLength
          expect(task.response_format).to eq("text")
          expect(task.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.parsed_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
          expect(task.requested_language_key).to eq("de")

          expect(task.raif_model_completion).to be_persisted
          expect(task.raif_model_completion.source).to eq(task)
          expect(task.raif_model_completion.temperature).to eq(0.5) # Raif::TestTask sets the temperature to 0.5
          expect(task.raif_model_completion.raw_response).to eq("Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.") # rubocop:disable Layout/LineLength
        end
      end
    end

    context "when the model_completion_authorizer vetoes the request" do
      before do
        stub_raif_task(Raif::TestTask) do |_messages|
          "This should never be reached"
        end

        allow(Raif.config).to receive(:model_completion_authorizer).and_return(->(**) { raise "Usage limit exceeded" })
      end

      it "re-raises the veto to the caller and marks the task failed" do
        task = nil
        expect { task = Raif::TestTask.run(creator: user) }.to raise_error("Usage limit exceeded")

        expect(Raif::TestTask.last).to be_failed
        expect(task).to be_nil
      end
    end

    context "when the model refuses the prompt" do
      it "marks the task failed without reporting the refusal, and still reports other errors" do
        allow(Rails.error).to receive(:report)
        stub_raif_task(Raif::TestTask) { |_messages| raise Raif::Errors::RefusalError, "refused (finish reason: refusal)" }

        task = Raif::TestTask.run(creator: user)

        expect(task.reload).to be_failed
        expect(Rails.error).not_to have_received(:report)

        stub_raif_task(Raif::TestTask) { |_messages| raise Raif::Errors::AbortedResponseError, "stopped (finish reason: RECITATION)" }

        Raif::TestTask.run(creator: user)

        expect(Rails.error).to have_received(:report).with(
          an_instance_of(Raif::Errors::AbortedResponseError),
          handled: true,
          severity: :error,
          context: { component: "raif_task", action: "Raif::TestTask" }
        )
      end
    end

    context "when populate_prompts makes the task invalid" do
      before do
        stub_raif_task(Raif::TestTask) do |_messages|
          "This should never be reached"
        end

        allow(user).to receive(:preferred_language_key).and_return("zz")
      end

      it "marks the task failed without making the LLM request" do
        allow(Rails.error).to receive(:report)

        task = Raif::TestTask.run(creator: user)

        expect(Rails.error).to have_received(:report).with(
          an_instance_of(ActiveRecord::RecordInvalid),
          handled: true,
          severity: :error,
          context: { component: "raif_task", action: "Raif::TestTask" }
        ).once

        expect(task.raif_model_completion).to be_nil
        expect(Raif::ModelCompletion.count).to eq(0)

        task.reload
        expect(task).to be_failed
        expect(task.completed_at).to be_nil
        expect(task.raw_response).to be_nil
      end
    end

    context "when the task becomes invalid while the LLM request is in flight" do
      before do
        stub_raif_task(Raif::TestTask) do |_messages, _model_completion, task|
          task.requested_language_key = "zz"
          "A joke that arrived after the task went invalid"
        end
      end

      it "marks the task failed and keeps the response" do
        task = Raif::TestTask.run(creator: user)

        task.reload
        expect(task).to be_failed
        expect(task.completed_at).to be_nil
        expect(task.raw_response).to eq("A joke that arrived after the task went invalid")
        expect(task.raif_model_completion.raw_response).to eq("A joke that arrived after the task went invalid")
      end
    end

    context "when the task is invalid only once it reaches a terminal state" do
      before do
        stub_raif_task(Raif::TestTask) do |_messages|
          "A joke"
        end

        allow_any_instance_of(Raif::TestTask).to receive(:valid?).and_wrap_original do |original, *args|
          task = original.receiver
          result = original.call(*args)
          task.errors.add(:base, "Terminal state is invalid") if task.completed_at? || task.failed_at?
          task.errors.empty? && result
        end
      end

      it "marks the task failed and drops the unsaved completed_at" do
        task = Raif::TestTask.run(creator: user)

        expect(task).to be_failed
        expect(task).not_to be_completed

        task.reload
        expect(task).to be_failed
        expect(task.completed_at).to be_nil
        expect(task.raw_response).to eq("A joke")
      end
    end

    context "for a task requesting a JSON response" do
      before do
        stub_raif_task(Raif::TestJsonTask) do |_messages|
          {
            joke: "Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.",
            answer: "R"
          }.to_json
        end
      end

      it "runs the task" do
        task = Raif::TestJsonTask.run(creator: user)
        expect(task).to be_persisted
        expect(task.creator).to eq(user)
        expect(task.started_at).to be_present
        expect(task.completed_at).to be_present
        expect(task.prompt).to eq("Tell me a joke")
        expect(task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes. Your response should be a JSON object with the following keys: joke, answer.") # rubocop:disable Layout/LineLength
        expect(task.response_format).to eq("json")
        expect(task.raw_response).to eq("{\"joke\":\"Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.\",\"answer\":\"R\"}") # rubocop:disable Layout/LineLength

        expect(task.raif_model_completion).to be_persisted
        expect(task.raif_model_completion.source).to eq(task)
        expect(task.raif_model_completion.temperature).to eq(0.75) # Raif::TestJsonTask sets the temperature to 0.75
        expect(task.raif_model_completion.raw_response).to eq("{\"joke\":\"Why is a pirate's favorite letter 'R'? Because, if you think about it, 'R' is the only letter that makes sense.\",\"answer\":\"R\"}") # rubocop:disable Layout/LineLength
      end
    end

    context "for a task requesting an HTML response" do
      before do
        stub_raif_task(Raif::TestHtmlTask) do |_messages|
          "<p>Why is a pirate's favorite letter 'R'?</p><p>Because, if you think about it, <strong style='color: red;'>'R'</strong> is the only letter that makes sense.</p>" # rubocop:disable Layout/LineLength
        end
      end

      it "runs the task" do
        task = Raif::TestHtmlTask.run(creator: user)
        expect(task).to be_persisted
        expect(task.creator).to eq(user)
        expect(task.started_at).to be_present
        expect(task.completed_at).to be_present
        expect(task.prompt).to eq("Tell me a joke")
        expect(task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes. Your response should be an HTML snippet that is formatted with basic HTML tags.") # rubocop:disable Layout/LineLength
        expect(task.response_format).to eq("html")
        expect(task.raw_response).to eq("<p>Why is a pirate's favorite letter 'R'?</p><p>Because, if you think about it, <strong style='color: red;'>'R'</strong> is the only letter that makes sense.</p>") # rubocop:disable Layout/LineLength

        expect(task.raif_model_completion).to be_persisted
        expect(task.raif_model_completion.source).to eq(task)
        expect(task.raif_model_completion.temperature).to be_nil # Raif::TestHtmlTask sets no temperature, and neither does its model or the config
        expect(task.raif_model_completion.raw_response).to eq("<p>Why is a pirate's favorite letter 'R'?</p><p>Because, if you think about it, <strong style='color: red;'>'R'</strong> is the only letter that makes sense.</p>") # rubocop:disable Layout/LineLength
      end
    end

    context "when including an image" do
      it "runs the task" do
        stub_raif_task(Raif::TestTask) do |_messages|
          "The image contains the Cultivate Labs logo."
        end

        image_path = Raif::Engine.root.join("spec/fixtures/files/cultivate.png")
        image = Raif::ModelImageInput.new(input: image_path)
        task = Raif::TestTask.run(creator: user, images: [image])

        expect(task).to be_persisted
        expect(task.prompt).to eq("Tell me a joke")
        expect(task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes.")
        expect(task.response_format).to eq("text")
        expect(task.raw_response).to eq("The image contains the Cultivate Labs logo.")

        expect(task.raif_model_completion).to be_persisted
        expect(task.raif_model_completion.source).to eq(task)
        expect(task.raif_model_completion.temperature).to eq(0.5) # Raif::TestTask sets the temperature to 0.5
        expect(task.raif_model_completion.raw_response).to eq("The image contains the Cultivate Labs logo.")
        expect(task.raif_model_completion.messages).to eq([
          {
            "role" => "user",
            "content" => [
              { "type" => "text", "text" => "Tell me a joke" },
              {
                "type" => "image_url",
                "image_url" => { "url" => "data:image/png;base64,#{image.base64_data}" }
              }
            ]
          }
        ])
      end
    end

    context "when including a PDF" do
      it "runs the task" do
        stub_raif_task(Raif::TestTask) do |_messages|
          "The PDF contains a test message"
        end

        pdf_path = Raif::Engine.root.join("spec/fixtures/files/test.pdf")
        pdf = Raif::ModelFileInput.new(input: pdf_path)
        task = Raif::TestTask.run(creator: user, files: [pdf])

        expect(task).to be_persisted
        expect(task.prompt).to eq("Tell me a joke")
        expect(task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes.")
        expect(task.response_format).to eq("text")
        expect(task.raw_response).to eq("The PDF contains a test message")

        expect(task.raif_model_completion).to be_persisted
        expect(task.raif_model_completion.source).to eq(task)
        expect(task.raif_model_completion.temperature).to eq(0.5) # Raif::TestTask sets the temperature to 0.5
        expect(task.raif_model_completion.raw_response).to eq("The PDF contains a test message")
        expect(task.raif_model_completion.messages).to eq([
          {
            "role" => "user",
            "content" => [
              { "type" => "text", "text" => "Tell me a joke" },
              {
                "type" => "file",
                "file" => {
                  "filename" => "test.pdf",
                  "file_data" => "data:application/pdf;base64,#{Base64.strict_encode64(File.read(pdf_path))}"
                }
              }
            ]
          }
        ])
      end
    end

    context "with a streaming block" do
      let(:user) { FB.create(:raif_test_user) }

      before do
        stub_raif_task(Raif::TestTask) do |_messages|
          "Streaming response"
        end
      end

      it "sets stream_response on the model completion when a block is given" do
        task = Raif::TestTask.run(creator: user) do |_mc, _delta, _event|
          # streaming callback
        end

        expect(task).to be_completed
        expect(task.raif_model_completion.stream_response).to eq(true)
      end

      it "does not set stream_response when no block is given" do
        task = Raif::TestTask.run(creator: user)

        expect(task).to be_completed
        expect(task.raif_model_completion.stream_response).to eq(false)
      end

      it "forwards the block from Task.run class method" do
        block_provided = false

        allow_any_instance_of(Raif::TestTask).to receive(:run).and_wrap_original do |original_method, **kwargs, &blk|
          block_provided = blk.present?
          original_method.call(**kwargs, &blk)
        end

        Raif::TestTask.run(creator: user) do |_mc, _delta, _event|
          # streaming callback
        end

        expect(block_provided).to eq(true)
      end

      it "sets stream_response on re_run when a block is given" do
        task = Raif::TestTask.run(creator: user)
        expect(task.raif_model_completion.stream_response).to eq(false)

        task.re_run do |_mc, _delta, _event|
          # streaming callback
        end

        expect(task.raif_model_completion.stream_response).to eq(true)
      end
    end
  end

  describe "#run" do
    let(:user) { FB.create(:raif_test_user) }

    it "marks the task failed and re-raises when called directly on an invalid task" do
      stub_raif_task(Raif::TestTask) { "This should never be reached" }
      allow(user).to receive(:preferred_language_key).and_return("zz")
      task = FB.create(:raif_test_task, creator: user, started_at: Time.current)

      expect { task.run }.to raise_error(ActiveRecord::RecordInvalid)

      task.reload
      expect(task).to be_failed
      expect(task.completed_at).to be_nil
    end
  end

  describe "saving the prompts before the request" do
    let(:user) { FB.create(:raif_test_user) }

    it "keeps the prompts of a task whose request failed, so it can be re-run" do
      stub_raif_task(Raif::TestTask) { raise StandardError, "provider down" }
      failed_task = Raif::Task.find(Raif::TestTask.run(creator: user).id)

      expect(failed_task).to be_failed
      expect(failed_task.prompt).to eq("Tell me a joke")
      expect(failed_task.system_prompt).to eq("You are a helpful assistant.\nYou are also good at telling jokes.")

      sent = nil
      stub_raif_task(failed_task) do |messages, model_completion|
        sent = [messages, model_completion.system_prompt]
        "A joke"
      end
      failed_task.re_run

      expect(sent.first.to_s).to include("Tell me a joke")
      expect(sent.last).to eq(failed_task.system_prompt)
    end

    it "saves them before the model is called" do
      saved = nil
      stub_raif_task(Raif::TestTask) do |_messages, _model_completion, task|
        saved = Raif::Task.where(id: task.id).pick(:prompt)
        "A joke"
      end

      Raif::TestTask.run(creator: user)

      expect(saved).to eq("Tell me a joke")
    end

    it "does not write the prompts back to a task redacted during the request" do
      stub_raif_task(Raif::TestTask) do |_messages, _model_completion, task|
        Raif::Task.where(id: task.id).update_all(prompt: nil, system_prompt: nil, redacted_at: Time.current)
        "A joke"
      end

      task = Raif::TestTask.run(creator: user)

      expect(Raif::Task.where(id: task.id).pick(:prompt, :system_prompt)).to eq([nil, nil])
    end

    it "does not write the prompts to a task redacted after it was loaded" do
      task = FB.create(:raif_test_task, creator: user, prompt: nil, system_prompt: nil)
      stub_raif_task(task) { "This should never be reached" }
      Raif::Task.where(id: task.id).update_all(redacted_at: Time.current)

      expect { task.run }.to raise_error(Raif::Errors::RedactedSourceError)

      expect(Raif::Task.where(id: task.id).pick(:prompt, :system_prompt)).to eq([nil, nil])
    end
  end

  describe "#process_completion!" do
    let(:task) { FB.create(:raif_test_task, started_at: Time.current) }
    let(:completion_attributes) { { llm_model_key: "raif_test_llm", model_api_name: "raif-test-llm", source: task } }

    it "marks the task failed and saves the response when the model completion failed" do
      model_completion = FB.create(:raif_model_completion, **completion_attributes, raw_response: "Partial", failed_at: Time.current)

      task.process_completion!(model_completion)

      task.reload
      expect(task).to be_failed
      expect(task.completed_at).to be_nil
      expect(task.raw_response).to eq("Partial")
    end

    it "raises when the task is invalid" do
      model_completion = FB.create(:raif_model_completion, **completion_attributes, raw_response: "A joke")
      task.requested_language_key = "zz"

      expect { task.process_completion!(model_completion) }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe "json_response_schema" do
    it "returns the json_response_schema when the class defines one" do
      schema = {
        type: "object",
        additionalProperties: false,
        required: ["joke", "answer"],
        properties: {
          joke: { type: "string" },
          answer: { type: "string" }
        }
      }

      expect(Raif::TestJsonTask.json_response_schema).to eq(schema)
      expect(Raif::TestJsonTask.new.json_response_schema).to eq(schema)
    end

    it "returns nil when the class does not define a json_response_schema" do
      expect(Raif::TestTask.json_response_schema).to be_nil
      expect(Raif::TestTask.new.json_response_schema).to be_nil
    end

    context "with instance-dependent schemas" do
      # Define a test task with instance-dependent schema
      class TestInstanceDependentJsonTask < Raif::Task
        attr_accessor :include_confidence

        json_response_schema do |task|
          string "result", description: "The result"

          if task.include_confidence
            number "confidence", description: "Confidence score", minimum: 0, maximum: 1
          end
        end

        def build_prompt
          "Test prompt"
        end
      end

      it "raises error when accessing schema at class level" do
        expect do
          TestInstanceDependentJsonTask.json_response_schema
        end.to raise_error(Raif::Errors::InstanceDependentSchemaError)
      end

      it "builds schema with instance context for instances" do
        task = TestInstanceDependentJsonTask.new
        task.include_confidence = true

        schema = task.json_response_schema

        expect(schema[:properties]).to have_key("result")
        expect(schema[:properties]).to have_key("confidence")
        expect(schema[:required]).to eq(["result", "confidence"])
      end

      it "excludes conditional fields when instance conditions are not met" do
        task = TestInstanceDependentJsonTask.new
        task.include_confidence = false

        schema = task.json_response_schema

        expect(schema[:properties]).to have_key("result")
        expect(schema[:properties]).not_to have_key("confidence")
        expect(schema[:required]).to eq(["result"])
      end

      it "builds different schemas for different task instances based on run_with" do
        class TestRunWithDependentTask < Raif::Task
          json_response_schema do |task|
            string "summary", description: "Summary"

            if task.run_with["include_details"]
              object "details", description: "Detailed information" do
                string "analysis", description: "Analysis"
              end
            end
          end

          def build_prompt
            "Test"
          end
        end

        task1 = TestRunWithDependentTask.new(run_with: { "include_details" => true })
        task2 = TestRunWithDependentTask.new(run_with: { "include_details" => false })

        schema1 = task1.json_response_schema
        schema2 = task2.json_response_schema

        expect(schema1[:properties].keys).to eq(["summary", "details"])
        expect(schema2[:properties].keys).to eq(["summary"])
      end
    end
  end

  describe ".system_prompt" do
    let(:user) { FB.build(:raif_test_user) }

    it "defaults to Raif.config.task_system_prompt_intro" do
      expect(Raif::Task.system_prompt(creator: user)).to eq("You are a helpful assistant.")
    end

    it "returns a dynamic system prompt if Raif.config.task_system_prompt_intro is a lambda" do
      allow(Raif.config).to receive(:task_system_prompt_intro).and_return(->(task) {
        "You are a helpful assistant. You're talking to #{task.creator.email}. Today's date is #{Date.today.strftime("%B %d, %Y")}."
      })
      expect(Raif::Task.system_prompt(creator: user)).to eq("You are a helpful assistant. You're talking to #{user.email}. Today's date is #{Date.today.strftime("%B %d, %Y")}.") # rubocop:disable Layout/LineLength
    end
  end

  describe "creator association" do
    it "is required when Raif.config.task_creator_optional is false" do
      allow(Raif.config).to receive(:task_creator_optional).and_return(false)
      task = FB.build(:raif_task, creator: nil)
      expect(task.valid?).to eq(false)
      expect(task.errors[:creator]).to include("can't be blank")
    end

    it "is optional when Raif.config.task_creator_optional is true" do
      allow(Raif.config).to receive(:task_creator_optional).and_return(true)
      task = FB.build(:raif_task, creator: nil)
      expect(task.valid?).to eq(true)
    end
  end
end
