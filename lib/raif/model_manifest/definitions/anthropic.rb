# frozen_string_literal: true

provider :anthropic do |p|
  p.references(
    models_doc: "https://platform.claude.com/docs/en/models/overview",
    pricing: "https://claude.com/pricing",
    deprecations: "https://platform.claude.com/docs/en/about-claude/model-deprecations",
    api_versions: "https://platform.claude.com/docs/en/api/versioning",
    docs_index: "https://platform.claude.com/llms.txt"
  )

  p.model(
    key: :anthropic_claude_5_6_opus,
    api_name: "claude-opus-5-6",
    display_name: "Anthropic Claude 5.6 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 21)
    }
  )

  p.model(
    key: :anthropic_claude_5_6_sonnet,
    api_name: "claude-sonnet-5-6",
    display_name: "Anthropic Claude 5.6 Sonnet",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.1, input_per_million: 2.0, output_per_million: 10.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 21)
    }
  )

  p.model(
    key: :anthropic_claude_5_5_opus,
    api_name: "claude-opus-5-5",
    display_name: "Anthropic Claude 5.5 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 22)
    }
  )

  p.model(
    key: :anthropic_claude_5_5_sonnet,
    api_name: "claude-sonnet-5-5",
    display_name: "Anthropic Claude 5.5 Sonnet",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.1, input_per_million: 2.0, output_per_million: 10.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 28)
    }
  )

  p.model(
    key: :anthropic_claude_5_5_haiku,
    api_name: "claude-haiku-5-5",
    display_name: "Anthropic Claude 5.5 Haiku",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.01,
      input_per_million: 0.1,
      output_per_million: 0.5,
      note: "Rate for prompts up to 100K tokens. Prompts over 100K tokens bill 0.50 input, 2.50 output, and 0.05 cache read per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 10, 7)
    }
  )

  p.model(
    key: :anthropic_claude_5_opus,
    api_name: "claude-opus-5",
    display_name: "Anthropic Claude 5 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :anthropic_claude_5_1_fable,
    api_name: "claude-fable-5-1",
    display_name: "Anthropic Claude Fable 5.1",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.25, input_per_million: 10.0, output_per_million: 50.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :anthropic_claude_5_fable,
    api_name: "claude-fable-5",
    display_name: "Anthropic Claude Fable 5",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 1.0, input_per_million: 10.0, output_per_million: 50.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_8_opus,
    api_name: "claude-opus-4-8",
    display_name: "Anthropic Claude 4.8 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_5_sonnet,
    api_name: "claude-sonnet-5",
    display_name: "Anthropic Claude 5 Sonnet",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.2, input_per_million: 2.0, output_per_million: 10.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_7_opus,
    api_name: "claude-opus-4-7",
    display_name: "Anthropic Claude 4.7 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_6_opus,
    api_name: "claude-opus-4-6",
    display_name: "Anthropic Claude 4.6 Opus",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_6_sonnet,
    api_name: "claude-sonnet-4-6",
    display_name: "Anthropic Claude 4.6 Sonnet",
    max_completion_tokens: 64_000,
    pricing: { cache_read_per_million: 0.3, input_per_million: 3.0, output_per_million: 15.0 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_5_opus,
    api_name: "claude-opus-4-5",
    display_name: "Anthropic Claude 4.5 Opus",
    max_completion_tokens: 64_000,
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 11, 23),
      retirement_date: Date.new(2027, 1, 22),
      replacement_key: :anthropic_claude_5_5_opus,
      migration_note: "Claude Opus 5.5 does not claim temperature or forced and required tool choice; " \
        "passing tool_choice: to it raises Raif::Errors::UnsupportedFeatureError. " \
        "anthropic_claude_4_6_opus keeps temperature at the same price."
    }
  )

  p.model(
    key: :anthropic_claude_4_5_sonnet,
    api_name: "claude-sonnet-4-5",
    display_name: "Anthropic Claude 4.5 Sonnet",
    max_completion_tokens: 64_000,
    pricing: { cache_read_per_million: 0.3, input_per_million: 3.0, output_per_million: 15.0 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 9, 30),
      retirement_date: Date.new(2026, 11, 30),
      replacement_key: :anthropic_claude_5_5_sonnet,
      migration_note: "Retired by Anthropic on 2026-11-30. Claude Sonnet 5.5 does not claim temperature or forced and " \
        "required tool choice; passing tool_choice: to it raises Raif::Errors::UnsupportedFeatureError."
    }
  )

  p.model(
    key: :anthropic_claude_4_5_haiku,
    api_name: "claude-haiku-4-5",
    display_name: "Anthropic Claude 4.5 Haiku",
    max_completion_tokens: 64_000,
    pricing: { cache_read_per_million: 0.1, input_per_million: 1.0, output_per_million: 5.0 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :anthropic_claude_4_1_opus,
    api_name: "claude-opus-4-1",
    display_name: "Anthropic Claude 4.1 Opus",
    max_completion_tokens: 32_000,
    pricing: { input_per_million: 15.0, output_per_million: 75.0 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: true,
      images: true,
      pdfs: true,
      provider_managed_tools: %i[web_search code_execution]
    },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 5),
      retirement_date: Date.new(2026, 8, 5),
      replacement_key: :anthropic_claude_4_8_opus,
      migration_note: "Retired by Anthropic on 2026-08-05; migrate to Claude Opus 4.8 or Claude Opus 5."
    }
  )
end
