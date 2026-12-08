# frozen_string_literal: true

# == Schema Information
#
# Table name: raif_agents
#
#  id                     :bigint           not null, primary key
#  available_model_tools  :jsonb            not null
#  completed_at           :datetime
#  conversation_history   :jsonb            not null
#  creator_type           :string           not null
#  failed_at              :datetime
#  failure_reason         :text
#  final_answer           :text
#  iteration_count        :integer          default(0), not null
#  llm_model_key          :string           not null
#  max_iterations         :integer          default(10), not null
#  requested_language_key :string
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

  describe "#run!" do
    context "with Mistral" do
      let(:agent) do
        described_class.new(
          creator: creator,
          source: creator,
          task: "Tell me some interesting facts from the James Webb Space Telescope's Wikipedia page",
          max_iterations: 5,
          available_model_tools: [Raif::ModelTools::WikipediaSearch, Raif::ModelTools::FetchUrl],
          llm_model_key: "mistral_large_4"
        )
      end

      before do
        allow(Raif.config).to receive(:mistral_api_key){ ENV.fetch("MISTRAL_API_KEY", "placeholder-mistral-api-key") }
      end

      # Match on method+URI rather than the full request body: the request body embeds
      # non-deterministic provider tool-call ids and Wikipedia search results.
      #
      # Mistral returns its reasoning as plaintext items with no encrypted_content, and
      # Raif replays only encrypted reasoning, so each step goes back without the
      # reasoning that led to its tool call. This recording shows Mistral accepts that.
      it "uses tools across iterations and reaches a final answer",
        vcr: { cassette_name: "native_tool_calling_agent/mistral", match_requests_on: [:method, :uri] } do
        agent.run!

        expect(agent).to be_completed
        expect(agent.failed_at).to be_nil
        expect(agent.final_answer).to match(/James Webb|JWST/i)

        tool_steps = agent.conversation_history.select { |e| e["type"] == "tool_call" && e["name"] != "agent_final_answer" }
        expect(tool_steps.size).to be >= 2
        expect(agent.conversation_history.last).to include("type" => "tool_call", "name" => "agent_final_answer")

        # Every developer-tool call is paired with a result (valid to replay to the provider).
        results = agent.conversation_history.select { |e| e["type"] == "tool_call_result" }
        expect(results.map { |r| r["provider_tool_call_id"] }).to match_array(tool_steps.map { |c| c["provider_tool_call_id"] })

        # No reasoning item was replayed in any request.
        requests = agent.raif_model_completions.map(&:messages)
        expect(requests.flatten.none? { |item| item.is_a?(Hash) && item["type"] == "reasoning" }).to be(true)
      end
    end
  end
end
