# frozen_string_literal: true

# Mistral's own API, through its OpenAI-format Responses endpoint (Raif::Llms::Mistral).
# Mistral's batch API does not accept /v1/responses, so no model declares batch_inference.
provider :mistral do |p|
  p.references(
    models_doc: "https://docs.mistral.ai/models",
    pricing: "https://docs.mistral.ai/inference/pricing",
    deprecations: "https://docs.mistral.ai/models",
    docs_index: "https://docs.mistral.ai/llms.txt"
  )

  p.model(
    key: :mistral_large_4,
    api_name: "mistral-large-4-0",
    display_name: "Mistral Large 4",
    pricing: {
      cache_read_per_million: 0.07,
      input_per_million: 0.7,
      output_per_million: 2.1,
      note: "Context window is 1M tokens. Reasoning defaults to high effort."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: [],
      # Per https://docs.mistral.ai/models/mistral-large-4-0, checked 2026-12-08.
      reasoning_effort_levels: %i[low medium high]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 8)
    }
  )

  p.model(
    key: :mistral_small_4,
    api_name: "mistral-small-2603",
    display_name: "Mistral Small 4",
    pricing: { input_per_million: 0.15, output_per_million: 0.6 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: [],
      # Per https://docs.mistral.ai/models/mistral-small-4-0-26-03, checked 2026-12-08.
      reasoning_effort_levels: %i[none high]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 8)
    }
  )

  p.model(
    key: :mistral_ministral_3_14b,
    api_name: "ministral-14b-2512",
    display_name: "Ministral 3 14B",
    pricing: { input_per_million: 0.2, output_per_million: 0.2 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 8)
    }
  )

  p.model(
    key: :mistral_ministral_3_8b,
    api_name: "ministral-8b-2512",
    display_name: "Ministral 3 8B",
    pricing: { input_per_million: 0.15, output_per_million: 0.15 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 8)
    }
  )

  p.model(
    key: :mistral_ministral_3_3b,
    api_name: "ministral-3b-2512",
    display_name: "Ministral 3 3B",
    pricing: { input_per_million: 0.1, output_per_million: 0.1 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 8)
    }
  )
end
