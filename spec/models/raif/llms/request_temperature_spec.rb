# frozen_string_literal: true

require "rails_helper"

# build_request_parameters builds synchronous, streaming, and Batch API bodies alike, so
# these examples cover all three; the batch specs check submitted bodies end to end.
RSpec.describe "Request temperature", type: :model do
  temperature_paths = {
    Raif::Llms::Anthropic => [:temperature],
    Raif::Llms::Bedrock => [:inference_config, :temperature],
    Raif::Llms::BedrockMantle => [:temperature],
    Raif::Llms::Google => [:generationConfig, :temperature],
    Raif::Llms::OpenAiCompletions => [:temperature],
    Raif::Llms::OpenAiResponses => [:temperature],
    Raif::Llms::OpenRouter => [:temperature],
    Raif::Llms::XAi => [:temperature]
  }

  temperature_paths.each do |llm_class, path|
    describe llm_class do
      let(:temperature_path) { path }
      let(:registered_temperature) { nil }
      let(:llm) do
        llm_class.new(key: :raif_temperature_fixture, api_name: "temperature-fixture", temperature: registered_temperature)
      end

      def sent_temperature(temperature:, stream_response:)
        attributes = llm.pending_model_completion_attributes(
          messages: [{ "role" => "user", "content" => "Hello" }],
          temperature: temperature,
          stream_response: stream_response
        )
        params = llm.send(:build_request_parameters, Raif::ModelCompletion.new(attributes))
        *parents, field = temperature_path
        container = parents.empty? ? params : params.dig(*parents)
        container.key?(field) ? container[field] : :omitted
      end

      [false, true].each do |stream_response|
        context(stream_response ? "when streaming" : "when not streaming") do
          it "leaves the field out when nothing sets a temperature" do
            expect(sent_temperature(temperature: nil, stream_response: stream_response)).to eq(:omitted)
          end

          it "sends an explicit 0.0" do
            expect(sent_temperature(temperature: 0.0, stream_response: stream_response)).to eq(0.0)
          end

          it "sends Raif.config.default_llm_temperature when nothing else sets one" do
            allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

            expect(sent_temperature(temperature: nil, stream_response: stream_response)).to eq(0.3)
          end

          context "when the registration sets a temperature" do
            let(:registered_temperature) { 0.4 }

            it "prefers the registration to the config default" do
              allow(Raif.config).to receive(:default_llm_temperature).and_return(0.3)

              expect(sent_temperature(temperature: nil, stream_response: stream_response)).to eq(0.4)
            end

            it "prefers the caller's temperature to the registration" do
              expect(sent_temperature(temperature: 0.0, stream_response: stream_response)).to eq(0.0)
            end
          end
        end
      end
    end
  end
end
