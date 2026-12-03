# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_agents
#
#  id                     :bigint           not null, primary key
#  available_model_tools  :jsonb            not null
#  canceled_at            :datetime
#  completed_at           :datetime
#  conversation_history   :jsonb            not null
#  creator_type           :string           not null
#  failed_at              :datetime
#  failure_reason         :text
#  final_answer           :text
#  iteration_count        :integer          default(0), not null
#  llm_model_key          :string           not null
#  max_iterations         :integer          default(10), not null
#  redacted_at            :datetime
#  requested_language_key :string
#  run_mode               :string
#  run_token              :string
#  run_with               :jsonb
#  source_type            :string
#  started_at             :datetime
#  system_prompt          :text
#  task                   :text
#  type                   :string           not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  creator_id             :bigint           not null
#  source_id              :bigint
#
# Indexes
#
#  index_raif_agents_on_created_at  (created_at)
#  index_raif_agents_on_creator     (creator_type,creator_id)
#  index_raif_agents_on_source      (source_type,source_id)
#
require "rails_helper"

RSpec.describe Raif::Agents::NativeToolCallingAgent, type: :model do
  let(:creator) { FB.create(:raif_test_user) }

  it_behaves_like "an agent"

  it "validates the length of available_model_tools" do
    agent = described_class.new(
      creator: creator,
      task: "What is the capital of France?",
      system_prompt: "System prompt",
    )
    expect(agent).not_to be_valid
    expect(agent.errors[:available_model_tools]).to include("must have at least 1 tool in addition to the agent_final_answer tool")
  end

  describe "#run!" do
    let(:task) { "What is the capital of France?" }
    let(:llm_model_key) { "open_ai_responses_gpt_4_1" }

    let(:agent) do
      described_class.new(
        creator: creator,
        source: creator,
        task: task,
        max_iterations: 5,
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::FetchUrl],
        llm_model_key: llm_model_key
      )
    end

    describe "tool result formatting" do
      let(:raw_result) { { "results" => [] } }
      let(:formatted_result) { "Retrieved evidence: Paris is the capital of France." }
      let(:expected_result) { formatted_result }

      let(:formatter_error) { nil }

      before do
        stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
          .to_return(status: 200, body: { query: { search: [] } }.to_json)
        formatter = expect(Raif::ModelTools::WikipediaSearch).to receive(:format_result_for_llm)
          .with(an_instance_of(Raif::ModelToolInvocation)).once
        formatter_error ? formatter.and_raise(formatter_error) : formatter.and_return(formatted_result)
        expect(Raif::ModelTools::AgentFinalAnswer).not_to receive(:format_result_for_llm)
      end

      shared_examples "a replayed tool result" do
        it "replays the expected content with its call ID and preserves the stored result" do
          expected_messages = [
            {
              "type" => "tool_call",
              "provider_tool_call_id" => "call_search",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" },
              "assistant_message" => "Let me search for that."
            },
            {
              "type" => "tool_call_result",
              "provider_tool_call_id" => "call_search",
              "name" => "wikipedia_search",
              "result" => raw_result
            }
          ]
          replayed = false

          stub_raif_agent(agent) do |messages, model_completion|
            if messages.length == 1
              model_completion.response_tool_calls = [
                {
                  "provider_tool_call_id" => "call_search",
                  "name" => "wikipedia_search",
                  "arguments" => { "query" => "capital of France" }
                }
              ]
              "Let me search for that."
            else
              expect(messages[1, 2]).to eq([
                {
                  "type" => "function_call",
                  "call_id" => "call_search",
                  "name" => "wikipedia_search",
                  "arguments" => { "query" => "capital of France" }.to_json
                },
                {
                  "type" => "function_call_output",
                  "call_id" => "call_search",
                  "output" => expected_result.is_a?(String) ? expected_result : expected_result.to_json
                }
              ])
              replayed = true
              model_completion.response_tool_calls = [
                {
                  "provider_tool_call_id" => "call_answer",
                  "name" => "agent_final_answer",
                  "arguments" => { "final_answer" => "Paris is the capital of France." }
                }
              ]
              "The answer is Paris."
            end
          end

          agent.run!

          expect(replayed).to be(true)
          expect(agent.reload).to be_completed
          expect(agent.final_answer).to eq("Paris is the capital of France.")
          invocation = agent.raif_model_tool_invocations.find_by!(tool_type: "Raif::ModelTools::WikipediaSearch")
          stored_call, stored_result = agent.conversation_history[1, 2]
          expect(stored_call).to eq(expected_messages.first)
          expect(stored_result).to eq(expected_messages.last.merge("invocation_id" => invocation.id))
          expect(invocation.result).to eq(raw_result)
        end
      end

      include_examples "a replayed tool result"

      [nil, "", " "].each do |blank_result|
        context "when the formatter returns #{blank_result.inspect}" do
          let(:formatted_result) { blank_result }
          let(:expected_result) { raw_result }

          include_examples "a replayed tool result"
        end
      end

      context "when the formatter raises" do
        let(:formatter_error) { StandardError.new("data not found") }
        let(:expected_result) { raw_result }

        before { allow(Raif.logger).to receive(:error) }

        include_examples "a replayed tool result"
      end
    end

    describe "tool errors" do
      let(:search_call) do
        { "provider_tool_call_id" => "call_search", "name" => "wikipedia_search", "arguments" => { "query" => "capital of France" } }
      end
      let(:final_answer_call) do
        { "provider_tool_call_id" => "call_answer", "name" => "agent_final_answer", "arguments" => { "final_answer" => "Paris" } }
      end
      let(:tool_error) { StandardError.new("PG::UniqueViolation on documents.url at db-host-1") }
      let(:error_result) do
        "Error: The wikipedia_search tool failed and returned no result. " \
          "Try different arguments or another tool. Do not retry the same call unchanged."
      end

      before do
        stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
          .to_return(status: 200, body: { query: { search: [] } }.to_json)
      end

      it "sends the model a generic error result and continues the run" do
        allow(Raif::ModelTools::WikipediaSearch).to receive(:process_invocation).and_raise(tool_error)
        allow(Rails.error).to receive(:report)
        replayed_output = nil

        stub_raif_agent(agent) do |messages, model_completion|
          if messages.length == 1
            model_completion.response_tool_calls = [search_call]
          else
            replayed_output = messages.find { |message| message["type"] == "function_call_output" }
            model_completion.response_tool_calls = [final_answer_call]
          end
          nil
        end

        agent.run!

        expect(agent.reload).to be_completed
        expect(agent.final_answer).to eq("Paris")
        expect(replayed_output).to eq("type" => "function_call_output", "call_id" => "call_search", "output" => error_result)
        expect(agent.conversation_history).to include(
          "type" => "tool_call_result",
          "provider_tool_call_id" => "call_search",
          "name" => "wikipedia_search",
          "result" => error_result,
          "tool_error" => true
        )
        expect(agent.raif_model_tool_invocations.find_by!(tool_type: "Raif::ModelTools::WikipediaSearch")).to be_failed
        expect(Rails.error).to have_received(:report).with(tool_error, handled: true, severity: :error, context: hash_including(
          component: "raif_agent", action: "invoke_tool", agent_id: agent.id, tool_name: "wikipedia_search"
        ))
      end

      it "pairs the results of later calls with their own invocations" do
        calls = 0
        allow(Raif::ModelTools::WikipediaSearch).to receive(:process_invocation).and_wrap_original do |original, invocation|
          calls += 1
          raise tool_error if calls == 1

          original.call(invocation)
        end
        allow(Raif::ModelTools::WikipediaSearch).to receive(:format_result_for_llm).and_return("second search result")
        allow(Rails.error).to receive(:report)
        outputs = nil

        stub_raif_agent(agent) do |messages, model_completion|
          if messages.length == 1
            model_completion.response_tool_calls = [
              search_call,
              search_call.merge("provider_tool_call_id" => "call_search_2", "arguments" => { "query" => "Paris" })
            ]
          else
            outputs = messages.select { |message| message["type"] == "function_call_output" }
            model_completion.response_tool_calls = [final_answer_call]
          end
          nil
        end

        agent.run!

        expect(agent.reload).to be_completed
        expect(outputs).to eq([
          { "type" => "function_call_output", "call_id" => "call_search", "output" => error_result },
          { "type" => "function_call_output", "call_id" => "call_search_2", "output" => "second search result" }
        ])
      end

      it "fails the run when the agent class disables recovery" do
        allow(described_class).to receive(:recover_from_tool_errors).and_return(false)
        allow(Raif::ModelTools::WikipediaSearch).to receive(:process_invocation).and_raise(tool_error)

        stub_raif_agent(agent) do |_messages, model_completion|
          model_completion.response_tool_calls = [search_call]
          nil
        end

        expect { agent.run! }.to raise_error(tool_error)
        expect(agent.reload).to be_failed
        expect(agent.failure_reason).to eq(tool_error.message)
      end

      it "propagates a model completion authorizer veto without reporting it" do
        veto = StandardError.new("completion not authorized").extend(Raif::Errors::ModelCompletionAuthorizationError)
        allow(Raif::ModelTools::WikipediaSearch).to receive(:process_invocation).and_raise(veto)
        allow(Rails.error).to receive(:report)
        completions = 0

        stub_raif_agent(agent) do |_messages, model_completion|
          completions += 1
          model_completion.response_tool_calls = [
            search_call,
            search_call.merge("provider_tool_call_id" => "call_search_2", "arguments" => { "query" => "Paris" })
          ]
          nil
        end

        expect { agent.run! }.to raise_error(veto)
        expect(agent.reload).to be_failed
        expect(completions).to eq(1)
        expect(Raif::ModelTools::WikipediaSearch).to have_received(:process_invocation).once
        expect(Rails.error).not_to have_received(:report)
      end

      it "fails the run when the error is not recoverable" do
        allow(agent).to receive(:recoverable_tool_error?).with(tool_error).and_return(false)
        allow(Raif::ModelTools::WikipediaSearch).to receive(:process_invocation).and_raise(tool_error)

        stub_raif_agent(agent) do |_messages, model_completion|
          model_completion.response_tool_calls = [search_call]
          nil
        end

        expect { agent.run! }.to raise_error(tool_error)
        expect(agent.reload).to be_failed
      end
    end

    it "re-formats a stored tool result on every iteration" do
      stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
        .to_return(status: 200, body: { query: { search: [] } }.to_json)

      allow(Raif::ModelTools::WikipediaSearch).to receive(:format_result_for_llm)
        .and_return("snapshot 1", "snapshot 2")

      replayed_outputs = []

      stub_raif_agent(agent) do |messages, model_completion|
        replayed_outputs += messages.select{ |message| message["type"] == "function_call_output" }.map{ |message| message["output"] }

        case messages.length
        when 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_search",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" }
            }
          ]

          "Let me search for that."
        when 3
          model_completion.response_tool_calls = nil

          "Still thinking about it."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_answer",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "The answer is Paris."
        end
      end

      agent.run!

      # The formatter renders live state, so each iteration must send its current
      # value rather than the snapshot taken when the tool ran.
      expect(replayed_outputs).to eq(["snapshot 1", "snapshot 2"])
      invocation = agent.raif_model_tool_invocations.find_by!(tool_type: "Raif::ModelTools::WikipediaSearch")
      expect(agent.conversation_history[2]["result"]).to eq(invocation.result)
    end

    it "handles a tool call with an unavailable tool" do
      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "name" => "unavailable_tool",
              "arguments" => { "query" => "capital of France" }
            }
          ]

          "I'll try to use a non-existent tool."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "Using the final answer tool now."
        end
      end
      agent.max_iterations = 2
      agent.run!

      # The rejected tool call must not be persisted to history - replaying it to the
      # provider on the next iteration would be rejected (no paired tool result).
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "assistant",
          "content" => "I'll try to use a non-existent tool."
        },
        {
          "role" => "user",
          "content" => "Error: Tool 'unavailable_tool' is not a valid tool. Available tools: wikipedia_search, fetch_url, agent_final_answer"
        },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "provider_tool_call_id" => "call_456",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "strips extra tool arguments and proceeds with invocation" do
      stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
        .to_return(status: 200, body: { query: { search: [] } }.to_json)

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_123",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France", "length" => 2000, "offset" => 0 }
            }
          ]
          "Let me search for that."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "The answer is Paris."
        end
      end

      agent.run!

      expect(agent).to be_completed

      # Verify the tool was invoked with only the valid key
      tool_invocation = agent.raif_model_tool_invocations.find_by(tool_type: "Raif::ModelTools::WikipediaSearch")
      expect(tool_invocation).to be_present
      expect(tool_invocation.tool_arguments).to eq("query" => "capital of France")

      # Verify conversation history records the prepared (not raw) arguments
      tool_call_entry = agent.conversation_history.find { |e| e["name"] == "wikipedia_search" }
      expect(tool_call_entry["arguments"]).to eq("query" => "capital of France")
      expect(tool_call_entry["arguments"]).not_to have_key("length")
    end

    it "handles a tool call with invalid tool arguments" do
      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "name" => "wikipedia_search",
              "arguments" => { "search_term" => "jingle bells" }
            }
          ]

          "I'll try to use Wikipedia search with wrong arguments."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "Using the final answer tool now."
        end
      end

      expect(Raif::ModelTools::WikipediaSearch).to receive(:tool_arguments_schema_for_source).with(agent).at_least(:once).and_call_original

      agent.max_iterations = 2
      agent.run!

      expect(agent.conversation_history.length).to eq(5)
      expect(agent.conversation_history[0]).to eq({ "role" => "user", "content" => "What is the capital of France?" })
      expect(agent.conversation_history[1]).to eq({
        "role" => "assistant",
        "content" => "I'll try to use Wikipedia search with wrong arguments."
      })

      error_message = agent.conversation_history[2]
      expect(error_message["role"]).to eq("user")
      expect(error_message["content"]).to start_with("Error: Invalid tool arguments for the tool 'wikipedia_search'.")
      expect(error_message["content"]).to include("Tool arguments schema: {\"type\":\"object\",\"additionalProperties\":false,\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"The query to search Wikipedia for\"}},\"required\":[\"query\"]}") # rubocop:disable Layout/LineLength
      expect(error_message["content"]).to include("Arguments received: {\"search_term\":\"jingle bells\"}")
      expect(error_message["content"]).to include("Validation errors:")
      expect(error_message["content"]).to include("did not contain a required property of 'query'")

      expect(agent.conversation_history[3]).to eq({
        "role" => "user",
        "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
      })
      expect(agent.conversation_history[4]).to eq({
        "provider_tool_call_id" => "call_456",
        "name" => "agent_final_answer",
        "arguments" => { "final_answer" => "Paris is the capital of France." },
        "type" => "tool_call",
        "assistant_message" => "Using the final answer tool now."
      })
    end

    it "discards a tool call whose arguments are an unparseable string and recovers" do
      # Mirrors a model hitting its max output tokens mid-tool-call: the arguments arrive
      # as a truncated, unparseable JSON string (e.g. a runaway "OR site:..." query).
      truncated_arguments = "{\"query\":\"capital of France #{"OR site:example.com " * 40}".strip

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_123",
              "name" => "wikipedia_search",
              "arguments" => truncated_arguments
            }
          ]

          "I'll search with a runaway query."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_completed
      expect(agent).not_to be_failed

      expected_excerpt = "#{truncated_arguments[0, 500]} ... (truncated, #{truncated_arguments.length} characters total)"
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "assistant",
          "content" => "I'll search with a runaway query."
        },
        {
          "role" => "user",
          "content" =>
          "Error: Invalid tool arguments for the tool 'wikipedia_search'. Tool arguments schema: {\"type\":\"object\",\"additionalProperties\":false,\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"The query to search Wikipedia for\"}},\"required\":[\"query\"]}. Arguments received: #{expected_excerpt}" # rubocop:disable Layout/LineLength
        },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "provider_tool_call_id" => "call_456",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "discards tool calls from a truncated model completion and recovers" do
      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_finish_reason = "max_output_tokens"
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_123",
              "name" => "wikipedia_search",
              "arguments" => "{\"query\":\"capital of France OR site:"
            }
          ]

          "I'll search with a runaway query."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_completed
      expect(agent).not_to be_failed
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "assistant",
          "content" => "I'll search with a runaway query."
        },
        {
          "role" => "user",
          "content" => "Error: Your previous response exceeded the maximum output length and was cut off before completing. " \
            "Keep your responses and tool call arguments concise. Avoid very long queries or long, repetitive lists in arguments. " \
            "Prefer multiple smaller tool calls."
        },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "provider_tool_call_id" => "call_456",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "handles an iteration with no tool call" do
      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = nil

          "Maybe I'll just jabber instead of using a tool"
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]

          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "assistant",
          "content" => "Maybe I'll just jabber instead of using a tool"
        },
        {
          "role" => "user",
          "content" => "Error: Previous message contained no tool call. Make a tool call at each step. Available tools: wikipedia_search, fetch_url, agent_final_answer" # rubocop:disable Layout/LineLength
        },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "provider_tool_call_id" => "call_456",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "forces the required tool on an earlier iteration and adds a warning" do
      tool_choices = []

      allow(agent).to receive(:required_tool_for_iteration) { agent.send(:final_answer_tool) }

      stub_raif_agent(agent) do |_messages, model_completion|
        tool_choices << model_completion.tool_choice
        model_completion.response_tool_calls = [
          {
            "provider_tool_call_id" => "call_123",
            "name" => "agent_final_answer",
            "arguments" => { "final_answer" => "Paris is the capital of France." }
          }
        ]

        "Using the final answer tool now."
      end

      agent.max_iterations = 2
      agent.run!

      expect(tool_choices).to eq(["Raif::ModelTools::AgentFinalAnswer"])
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "user",
          "content" => "Warning: This iteration requires the agent_final_answer tool. " \
            "If you do not use it now, the next iteration will be your final chance."
        },
        {
          "provider_tool_call_id" => "call_123",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "memoizes the required tool within a single iteration" do
      required_tool_calls = 0

      allow(agent).to receive(:required_tool_for_iteration) do
        required_tool_calls += 1
        agent.send(:final_answer_tool)
      end

      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = [
          {
            "provider_tool_call_id" => "call_123",
            "name" => "agent_final_answer",
            "arguments" => { "final_answer" => "Paris is the capital of France." }
          }
        ]

        "Using the final answer tool now."
      end

      agent.max_iterations = 1
      agent.run!

      expect(required_tool_calls).to eq(1)
    end

    it "retries when a required tool is missed and another iteration remains" do
      allow(agent).to receive(:required_tool_for_iteration) { agent.send(:final_answer_tool) }

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 2
          model_completion.response_tool_calls = nil
          "Maybe I'll just jabber instead of using a tool"
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_completed
      expect(agent).not_to be_failed
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "user",
          "content" => "Warning: This iteration requires the agent_final_answer tool. " \
            "If you do not use it now, the next iteration will be your final chance."
        },
        {
          "role" => "assistant",
          "content" => "Maybe I'll just jabber instead of using a tool"
        },
        {
          "role" => "user",
          "content" => "Error: This iteration required the tool 'agent_final_answer', but the model response " \
            "contained no tool call. Available tools: wikipedia_search, fetch_url, agent_final_answer"
        },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "provider_tool_call_id" => "call_456",
          "name" => "agent_final_answer",
          "arguments" => { "final_answer" => "Paris is the capital of France." },
          "type" => "tool_call",
          "assistant_message" => "Using the final answer tool now."
        }
      ])
    end

    it "fails when no tool call is returned on the final allowed required-tool attempt" do
      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = nil

        "Maybe I'll just jabber instead of using a tool"
      end

      agent.max_iterations = 1
      agent.run!

      expect(agent).to be_failed
      expect(agent).not_to be_completed
      expect(agent.failure_reason).to eq(
        "Error: This iteration required the tool 'agent_final_answer', but the model response " \
          "contained no tool call. Available tools: wikipedia_search, fetch_url, agent_final_answer"
      )
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "role" => "assistant",
          "content" => "Maybe I'll just jabber instead of using a tool"
        },
        {
          "role" => "user",
          "content" => "Error: This iteration required the tool 'agent_final_answer', but the model response " \
            "contained no tool call. Available tools: wikipedia_search, fetch_url, agent_final_answer"
        }
      ])
    end

    it "fails when a different tool is called on the final allowed required-tool attempt" do
      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = [
          {
            "name" => "wikipedia_search",
            "arguments" => { "query" => "capital of France" }
          }
        ]

        "I'll search instead of using the final answer tool."
      end

      agent.max_iterations = 1
      agent.run!

      expect(agent).to be_failed
      expect(agent).not_to be_completed
      expect(agent.failure_reason).to eq(
        "Error: This iteration required the tool 'agent_final_answer', but the model called 'wikipedia_search' instead."
      )
      expect(agent.conversation_history).to eq([
        { "role" => "user", "content" => "What is the capital of France?" },
        {
          "role" => "user",
          "content" => "Warning: This is your final iteration. You must provide your final answer using the agent_final_answer tool."
        },
        {
          "role" => "assistant",
          "content" => "I'll search instead of using the final answer tool."
        },
        {
          "role" => "user",
          "content" => "Error: This iteration required the tool 'agent_final_answer', but the model called 'wikipedia_search' instead."
        }
      ])
    end

    it "fails if it exhausts iterations without calling agent_final_answer" do
      allow(agent).to receive(:required_tool_for_iteration).and_return(nil)

      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = [
          {
            "name" => "unavailable_tool",
            "arguments" => { "query" => "capital of France" }
          }
        ]

        "I'll try to use a non-existent tool."
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_failed
      expect(agent).not_to be_completed
      expect(agent.failure_reason).to eq("Agent completed without calling agent_final_answer")
    end

    it "defaults tool_choice to :required when no specific tool is required" do
      tool_choices = []

      stub_raif_agent(agent) do |messages, model_completion|
        tool_choices << model_completion.tool_choice

        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_123",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" }
            }
          ]
          "Let me search for that."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "The answer is Paris."
        end
      end

      stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
        .to_return(status: 200, body: { query: { search: [] } }.to_json)

      agent.max_iterations = 5
      agent.run!

      expect(tool_choices.first).to eq("required")
    end

    it "logs once when a required tool downgrades to :required because forced choice is unsupported" do
      tool_choices = []
      allow_any_instance_of(Raif::Llm).to receive(:supports_forced_tool_choice?).and_return(false)
      allow(Raif.logger).to receive(:warn).and_call_original

      stub_raif_agent(agent) do |_messages, model_completion|
        tool_choices << model_completion.tool_choice
        model_completion.response_tool_calls = [
          { "provider_tool_call_id" => "call_final", "name" => "agent_final_answer",
            "arguments" => { "final_answer" => "Paris is the capital of France." } }
        ]
        "The answer is Paris."
      end

      agent.max_iterations = 1
      agent.run!

      expect(agent).to be_completed
      expect(tool_choices).to eq(["required"])
      expect(Raif.logger).to have_received(:warn).with(/cannot force Raif::ModelTools::AgentFinalAnswer on /).once
    end

    context "when the manifest disables forced and required tool choices" do
      let(:llm_model_key){ "anthropic_claude_5_1_fable" }

      before do
        agent.max_iterations = 1
      end

      it "accepts an automatically selected final-answer tool" do
        stub_raif_agent(agent) do |_messages, model_completion|
          expect(model_completion.tool_choice).to be_nil
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_final", "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." } }
          ]
          "The answer is Paris."
        end

        agent.run!

        expect(agent).to be_completed
        expect(agent.final_answer).to eq("Paris is the capital of France.")
      end

      it "still rejects a response that misses the required final-answer tool" do
        stub_raif_agent(agent) do |_messages, model_completion|
          expect(model_completion.tool_choice).to be_nil
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_search", "name" => "wikipedia_search", "arguments" => { "query" => "Paris" } }
          ]
          "Let me search."
        end

        agent.run!

        expect(agent).to be_failed
        expect(agent.failure_reason).to include("required the tool 'agent_final_answer'")
      end
    end

    it "falls back from :required for Google when provider-managed tools are present" do
      tool_choices = []
      agent = described_class.new(
        creator: creator,
        source: creator,
        task: task,
        max_iterations: 2,
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::ProviderManaged::WebSearch],
        llm_model_key: "google_gemini_3_8_flash"
      )

      stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
        .to_return(status: 200, body: { query: { search: [] } }.to_json)

      call_count = 0
      stub_raif_agent(agent) do |_messages, model_completion|
        call_count += 1
        tool_choices << model_completion.tool_choice

        if call_count == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_123",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" }
            }
          ]
          "Let me search for that."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "Using the final answer tool now."
        end
      end

      allow(Raif.logger).to receive(:warn)

      agent.run!

      expect(agent).to be_completed
      expect(tool_choices).to eq([nil, "Raif::ModelTools::AgentFinalAnswer"])
      expect(Raif.logger).to have_received(:warn).with(/falling back to runtime tool-call validation/).once
    end

    it "invokes multiple tool calls from a single iteration, interleaving each call with its result" do
      stub_request(:get, %r{en\.wikipedia\.org/w/api\.php})
        .to_return(status: 200, body: { query: { search: [] } }.to_json)
      stub_request(:get, "https://example.com")
        .to_return(status: 200, body: "<html><body>Example</body></html>")

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_1",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" }
            },
            {
              "provider_tool_call_id" => "call_2",
              "name" => "fetch_url",
              "arguments" => { "url" => "https://example.com" }
            }
          ]
          "Let me search and fetch at the same time."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_completed

      # Both tools were invoked in the single first iteration.
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(1)
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::FetchUrl").count).to eq(1)

      # The first iteration's history is interleaved: call A, result A, call B, result B.
      # Only the first tool call carries the assistant's prose.
      first_iteration = agent.conversation_history[1, 4]
      expect(first_iteration.map { |e| [e["type"], e["name"]] }).to eq([
        ["tool_call", "wikipedia_search"],
        ["tool_call_result", "wikipedia_search"],
        ["tool_call", "fetch_url"],
        ["tool_call_result", "fetch_url"]
      ])
      expect(first_iteration[0]["assistant_message"]).to eq("Let me search and fetch at the same time.")
      expect(first_iteration[2]).not_to have_key("assistant_message")
    end

    it "processes the final answer and drops sibling calls when they are batched together" do
      stub_raif_agent(agent) do |_messages, model_completion|
        model_completion.response_tool_calls = [
          {
            "provider_tool_call_id" => "call_1",
            "name" => "wikipedia_search",
            "arguments" => { "query" => "capital of France" }
          },
          {
            "provider_tool_call_id" => "call_2",
            "name" => "agent_final_answer",
            "arguments" => { "final_answer" => "Paris is the capital of France." }
          }
        ]
        "Searching and answering at once."
      end

      agent.max_iterations = 3
      agent.run!

      expect(agent).to be_completed
      expect(agent.final_answer).to eq("Paris is the capital of France.")

      # The sibling search must never be invoked - it would register documents/results
      # the model never actually observed.
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(0)
      expect(agent.conversation_history.any? { |e| e["name"] == "wikipedia_search" }).to be(false)

      final_answer_entry = agent.conversation_history.find { |e| e["name"] == "agent_final_answer" }
      expect(final_answer_entry["assistant_message"]).to eq("Searching and answering at once.")
    end

    it "atomically rejects the whole batch when any tool call is invalid, invoking none" do
      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_1",
              "name" => "wikipedia_search",
              "arguments" => { "query" => "capital of France" }
            },
            {
              "provider_tool_call_id" => "call_2",
              "name" => "unavailable_tool",
              "arguments" => { "query" => "capital of France" }
            }
          ]
          "Let me try both."
        else
          model_completion.response_tool_calls = [
            {
              "provider_tool_call_id" => "call_456",
              "name" => "agent_final_answer",
              "arguments" => { "final_answer" => "Paris is the capital of France." }
            }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent).to be_completed

      # The valid sibling is NOT invoked when the batch is rejected.
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(0)

      # No tool call from the rejected batch is persisted; the model gets corrective feedback.
      expect(agent.conversation_history.any? { |e| e["type"] == "tool_call" && e["name"] == "wikipedia_search" }).to be(false)
      error_entry = agent.conversation_history.find { |e| e["role"] == "user" && e["content"].to_s.include?("unavailable_tool") }
      expect(error_entry).to be_present
    end

    it "rejects multiple tool calls when parallel tool calls are disabled for the agent class" do
      allow(described_class).to receive(:parallel_tool_calls).and_return(false)

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_1", "name" => "wikipedia_search", "arguments" => { "query" => "France" } },
            { "provider_tool_call_id" => "call_2", "name" => "fetch_url", "arguments" => { "url" => "https://example.com" } }
          ]
          "Let me search and fetch at the same time."
        else
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_456", "name" => "agent_final_answer", "arguments" => { "final_answer" => "Paris." } }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent.conversation_history).to include(
        {
          "role" => "user",
          "content" => "Error: Multiple tool calls received. Only one tool call is allowed per step. Please call exactly one tool at a time."
        }
      )
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(0)
    end

    it "rejects multiple tool calls when the LLM does not support parallel tool calls" do
      allow_any_instance_of(Raif::Llms::OpenAiResponses).to receive(:supports_parallel_tool_calls?).and_return(false)

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_1", "name" => "wikipedia_search", "arguments" => { "query" => "France" } },
            { "provider_tool_call_id" => "call_2", "name" => "fetch_url", "arguments" => { "url" => "https://example.com" } }
          ]
          "Let me search and fetch at the same time."
        else
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_456", "name" => "agent_final_answer", "arguments" => { "final_answer" => "Paris." } }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      expect(agent.conversation_history).to include(
        {
          "role" => "user",
          "content" => "Error: Multiple tool calls received. Only one tool call is allowed per step. Please call exactly one tool at a time."
        }
      )
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(0)
    end

    it "rejects the batch when it exceeds max_tool_calls_per_iteration" do
      allow(described_class).to receive(:max_tool_calls_per_iteration).and_return(1)

      stub_raif_agent(agent) do |messages, model_completion|
        if messages.length == 1
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_1", "name" => "wikipedia_search", "arguments" => { "query" => "France" } },
            { "provider_tool_call_id" => "call_2", "name" => "fetch_url", "arguments" => { "url" => "https://example.com" } }
          ]
          "Let me search and fetch at the same time."
        else
          model_completion.response_tool_calls = [
            { "provider_tool_call_id" => "call_456", "name" => "agent_final_answer", "arguments" => { "final_answer" => "Paris." } }
          ]
          "Using the final answer tool now."
        end
      end

      agent.max_iterations = 2
      agent.run!

      error_entry = agent.conversation_history.find { |e| e["role"] == "user" && e["content"].to_s.include?("Make a single tool call per step") }
      expect(error_entry).to be_present
      expect(agent.raif_model_tool_invocations.where(tool_type: "Raif::ModelTools::WikipediaSearch").count).to eq(0)
    end
  end

  describe "failure handling" do
    let(:agent) do
      described_class.create!(
        creator: creator,
        source: creator,
        task: "What is the capital of France?",
        max_iterations: 1,
        available_model_tools: [Raif::ModelTools::WikipediaSearch],
        llm_model_key: "open_ai_responses_gpt_4_1"
      )
    end

    it "preserves the first failure reason" do
      agent.send(:fail_run!, "First failure")
      first_failed_at = agent.failed_at

      agent.send(:fail_run!, "Second failure")

      expect(agent.failed_at).to eq(first_failed_at)
      expect(agent.failure_reason).to eq("First failure")
    end
  end

  describe "#build_system_prompt" do
    let(:task) { "What is the capital of France?" }
    let(:tools) { [Raif::TestModelTool, Raif::ModelTools::WikipediaSearch] }
    let(:agent) { described_class.new(task: task, available_model_tools: tools, creator: creator) }

    it "builds the system prompt" do
      prompt = <<~PROMPT.strip
        You are an AI agent that follows the ReAct (Reasoning + Acting) framework to complete tasks step by step using tool/function calls.

        At each step, you must:
        1. Think about what to do next.
        2. Choose and invoke one or more tool/function calls based on that thought. You may make several independent tool calls in a single step; when a call depends on another's result, make them in separate steps.
        3. Observe the results of the tool/function call(s).
        4. Use the results to update your thought process.
        5. Repeat steps 1-4 until the task is complete.
        6. Provide a final answer to the user's request.

        For your final answer:
        - You **MUST** use the agent_final_answer tool/function to provide your final answer.
        - Call the agent_final_answer tool by itself - do not combine it with other tool calls in the same step.
        - Your answer should be comprehensive and directly address the user's request.

        Guidelines
        - Always think step by step
        - Be concise in your reasoning but thorough in your analysis
        - If a tool returns an error, try to understand why and adjust your approach
        - If you're unsure about something, explain your uncertainty, but do not make things up
        - Always provide a final answer that directly addresses the user's request

        Remember: Your goal is to be helpful, accurate, and efficient in solving the user's request.
      PROMPT

      expect(agent.build_system_prompt).to eq(prompt)
    end

    it "builds a single-tool-call system prompt when parallel tool calls are disabled" do
      allow(described_class).to receive(:parallel_tool_calls).and_return(false)

      expect(agent.build_system_prompt).to include(
        "Choose and invoke exactly one tool/function call based on that thought."
      )
      expect(agent.build_system_prompt).not_to include("you may make several independent tool calls")
    end

    it "states the per-step cap when max_tool_calls_per_iteration is set" do
      allow(described_class).to receive(:max_tool_calls_per_iteration).and_return(6)

      expect(agent.build_system_prompt).to include(
        "You may make up to 6 independent tool calls in a single step"
      )
      expect(agent.build_system_prompt).not_to include("You may make several independent tool calls")
    end

    it "uses singular wording when the cap is 1" do
      allow(described_class).to receive(:max_tool_calls_per_iteration).and_return(1)

      expect(agent.build_system_prompt).to include("You may make up to 1 independent tool call in a single step")
      expect(agent.build_system_prompt).not_to include("1 independent tool calls")
    end
  end

  describe "validations" do
    it "validates that the LLM supports native tool use" do
      agent = described_class.new(
        creator: creator,
        task: "test",
        llm_model_key: "raif_test_llm"
      )

      agent.llm.supports_native_tool_use = false

      expect(agent).not_to be_valid
      expect(agent.errors[:base]).to include("Raif::Agent#llm_model_key must use an LLM that supports native tool use")
    end
  end

  describe "final answer tool" do
    it "adds the final answer tool to the available model tools" do
      agent = described_class.create!(
        creator: creator,
        task: "What is the capital of France?",
        available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::FetchUrl]
      )

      expect(agent.available_model_tools_map["agent_final_answer"]).to eq(Raif::ModelTools::AgentFinalAnswer)
    end

    it "doesn't add a final answer tool to the available model tools one is already defined" do
      custom_tool_class = Class.new(Raif::ModelTool) do
        # Force the tool_name to collide with the built-in final answer tool
        def self.tool_name
          "agent_final_answer"
        end

        # Define minimal required class methods for a model tool
        def self.tool_description
          "Custom final answer tool"
        end

        def self.example_model_invocation
          { "name" => tool_name, "arguments" => { "final_answer" => "Example" } }
        end

        def self.tool_arguments_schema
          {
            "type" => "object",
            "additionalProperties" => false,
            "properties" => { "final_answer" => { "type" => "string" } },
            "required" => ["final_answer"]
          }
        end

        def self.process_invocation(tool_invocation)
          tool_invocation.update!(result: { "final_answer" => tool_invocation.tool_arguments["final_answer"] })
          tool_invocation.result
        end

        def self.format_result_for_llm(invocation)
          invocation.result&.fetch("final_answer", "")
        end
      end

      stub_const("CustomFinalAnswerTool", custom_tool_class)

      custom_agent = described_class.create!(
        creator: creator,
        task: "What is the capital of France?",
        available_model_tools: [Raif::ModelTools::WikipediaSearch, CustomFinalAnswerTool]
      )

      # The custom tool with name "agent_final_answer" should be used, not the built-in one
      expect(custom_agent.available_model_tools_map["agent_final_answer"]).to eq(CustomFinalAnswerTool)

      # Ensure the built-in tool was NOT auto-added
      tool_class_names = custom_agent.available_model_tools.map { |t| t.is_a?(String) ? t : t.name }
      expect(tool_class_names).to_not include("Raif::ModelTools::AgentFinalAnswer")
    end
  end
end
