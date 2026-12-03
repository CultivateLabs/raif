# frozen_string_literal: true

provider :x_ai do |p|
  p.references(
    models_doc: "https://docs.grok.com/developers/models",
    pricing: "https://docs.grok.com/developers/models",
    deprecations: "https://docs.grok.com/developers/models",
    docs_index: "https://docs.grok.com/llms.txt"
  )

  p.model(
    key: :x_ai_grok_4_7,
    api_name: "grok-4.7",
    display_name: "xAI Grok 4.7",
    pricing: {
      cache_read_per_million: 0.5,
      input_per_million: 2.0,
      output_per_million: 6.0,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $4.00 input and $12.00 output " \
        "per million. Cached input is $0.50 per million ($1.00 at long context). Context window is 500K tokens."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 21)
    }
  )

  p.model(
    key: :x_ai_grok_4_6,
    api_name: "grok-4.6",
    display_name: "xAI Grok 4.6",
    pricing: {
      cache_read_per_million: 0.5,
      input_per_million: 2.0,
      output_per_million: 6.0,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $4.00 input and $12.00 output " \
        "per million. Cached input is $0.50 per million ($1.00 at long context). No promotional pricing was documented at launch."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 8, 26)
    }
  )

  p.model(
    key: :x_ai_grok_4_5,
    api_name: "grok-4.5",
    display_name: "xAI Grok 4.5",
    pricing: {
      cache_read_per_million: 0.3,
      input_per_million: 2.0,
      output_per_million: 6.0,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $4.00 input and $12.00 output " \
        "per million. Cached input is $0.30 per million ($0.60 at long context). Context window is 500K tokens."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :x_ai_grok_4_3,
    api_name: "grok-4.3",
    display_name: "xAI Grok 4.3",
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 1.25,
      output_per_million: 2.5,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $2.50 input and $5.00 output " \
        "per million. Cached input is $0.20 per million ($0.40 at long context). Context window is 1M tokens."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :x_ai_grok_4_20_reasoning,
    api_name: "grok-4.20-0309-reasoning",
    display_name: "xAI Grok 4.20 (reasoning)",
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 1.25,
      output_per_million: 2.5,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $2.50 input and $5.00 output " \
        "per million. Cached input is $0.20 per million ($0.40 at long context). Context window is 1M tokens."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :x_ai_grok_4_20_non_reasoning,
    api_name: "grok-4.20-0309-non-reasoning",
    display_name: "xAI Grok 4.20 (non-reasoning)",
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 1.25,
      output_per_million: 2.5,
      note: "Long context surcharge: prompts of 200K tokens or more bill the whole request at $2.50 input and $5.00 output " \
        "per million. Cached input is $0.20 per million ($0.40 at long context). Context window is 1M tokens."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )
end
