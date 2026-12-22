# frozen_string_literal: true

provider :bedrock do |p|
  p.references(
    mantle_api: "https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions.html",
    model_cards: "https://docs.aws.amazon.com/bedrock/latest/userguide/model-cards.html",
    regional_lifecycle: "https://docs.aws.amazon.com/bedrock/latest/userguide/models-region-compatibility.html",
    models_doc: "https://docs.aws.amazon.com/bedrock/latest/userguide/models-supported.html",
    pricing: "https://aws.amazon.com/bedrock/pricing/",
    deprecations: "https://docs.aws.amazon.com/bedrock/latest/userguide/model-lifecycle.html"
  )

  p.model(
    key: :bedrock_claude_5_6_opus,
    api_name: "anthropic.claude-opus-5-6",
    display_name: "Anthropic Claude 5.6 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.22,
      input_per_million: 4.4,
      output_per_million: 22.0,
      note: "Regional inference rate including the 10% premium; global routing costs 4.00 / 20.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 21)
    }
  )

  p.model(
    key: :bedrock_claude_5_6_sonnet,
    api_name: "anthropic.claude-sonnet-5-6",
    display_name: "Anthropic Claude 5.6 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.11,
      input_per_million: 2.2,
      output_per_million: 11.0,
      note: "Regional inference rate including the 10% premium; global routing costs 2.00 / 10.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 21)
    }
  )

  p.model(
    key: :bedrock_claude_5_5_opus,
    api_name: "anthropic.claude-opus-5-5",
    display_name: "Anthropic Claude 5.5 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.22,
      input_per_million: 4.4,
      output_per_million: 22.0,
      note: "Regional inference rate including the 10% premium; global routing costs 4.00 / 20.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 22)
    }
  )

  p.model(
    key: :bedrock_claude_5_5_sonnet,
    api_name: "global.anthropic.claude-sonnet-5-5",
    display_name: "Anthropic Claude 5.5 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.1,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Global cross-region inference rate. Bedrock offers no US geo or in-region profile for this model on bedrock-runtime, " \
        "so the api_name carries the global profile and aws_bedrock_model_name_prefix does not apply."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 28)
    }
  )

  p.model(
    key: :bedrock_claude_5_5_haiku,
    api_name: "anthropic.claude-haiku-5-5",
    display_name: "Anthropic Claude 5.5 Haiku (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.011,
      input_per_million: 0.11,
      output_per_million: 0.55,
      note: "Geo and in-region inference rate including the 10% premium, for prompts up to 100K tokens; global routing costs " \
        "0.10 / 0.50 per million. Prompts over 100K tokens bill 0.55 / 2.75 per million (0.50 / 2.50 with global routing)."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 10, 7)
    }
  )

  p.model(
    key: :bedrock_claude_5_opus,
    api_name: "anthropic.claude-opus-5",
    display_name: "Anthropic Claude 5 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 5.5,
      output_per_million: 27.5,
      note: "Regional inference rate including the 10% premium; global routing costs 5.00 / 25.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :bedrock_claude_5_1_fable,
    api_name: "anthropic.claude-fable-5-1",
    display_name: "Anthropic Claude Fable 5.1 (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.275,
      input_per_million: 11.0,
      output_per_million: 55.0,
      note: "Regional inference rate including the 10% premium; global routing costs 10.00 / 50.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      forced_tool_choice: false,
      required_tool_choice: false,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :bedrock_grok_4_7,
    api_name: "xai.grok-4.7",
    display_name: "xAI Grok 4.7 (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 2.2,
      output_per_million: 6.6,
      note: "US geo cross-region inference rate; global routing costs 2.00 / 6.00 per million (0.50 cache read). No in-region inference; " \
        "aws_bedrock_model_name_prefix must name a profile Bedrock offers for this model (us or global)."
    },
    capabilities: {
      temperature: false,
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
      added_on: Date.new(2026, 11, 8)
    }
  )

  p.model(
    key: :bedrock_grok_4_3,
    adapter: :mantle,
    api_name: "xai.grok-4.3",
    display_name: "xAI Grok 4.3 (via AWS Bedrock Mantle)",
    pricing: { cache_read_per_million: 0.2, input_per_million: 1.25, output_per_million: 2.5 },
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
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :bedrock_grok_4_6,
    adapter: :mantle,
    api_name: "xai.grok-4.6",
    display_name: "xAI Grok 4.6 (via AWS Bedrock Mantle)",
    pricing: { cache_read_per_million: 0.55, input_per_million: 2.2, output_per_million: 6.6 },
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
      added_on: Date.new(2026, 9, 14)
    }
  )

  p.model(
    key: :bedrock_claude_5_fable,
    api_name: "anthropic.claude-fable-5",
    display_name: "Anthropic Claude Fable 5 (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 1.1,
      input_per_million: 11.0,
      output_per_million: 55.0,
      note: "Regional inference rate including the 10% premium; global routing costs 10.00 / 50.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_8_opus,
    api_name: "anthropic.claude-opus-4-8",
    display_name: "Anthropic Claude 4.8 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 5.5,
      output_per_million: 27.5,
      note: "Regional inference rate including the 10% premium; global routing costs 5.00 / 25.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_5_sonnet,
    api_name: "anthropic.claude-sonnet-5",
    display_name: "Anthropic Claude 5 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.22,
      input_per_million: 2.2,
      output_per_million: 11.0,
      note: "Regional inference rate including the 10% premium; global routing costs 2.00 / 10.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_7_opus,
    api_name: "anthropic.claude-opus-4-7",
    display_name: "Anthropic Claude 4.7 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 5.5,
      output_per_million: 27.5,
      note: "Regional inference rate including the 10% premium; global routing costs 5.00 / 25.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_6_opus,
    api_name: "anthropic.claude-opus-4-6-v1",
    display_name: "Anthropic Claude 4.6 Opus (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 5.5,
      output_per_million: 27.5,
      note: "Regional inference rate including the 10% premium; global routing costs 5.00 / 25.00 per million."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_6_sonnet,
    api_name: "anthropic.claude-sonnet-4-6",
    display_name: "Anthropic Claude 4.6 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 64_000,
    pricing: {
      cache_read_per_million: 0.33,
      input_per_million: 3.3,
      output_per_million: 16.5,
      note: "Regional inference rate including the 10% premium; global routing costs 3.00 / 15.00 per million."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_5_opus,
    api_name: "anthropic.claude-opus-4-5-20251101-v1:0",
    display_name: "Anthropic Claude 4.5 Opus (via AWS Bedrock)",
    max_completion_tokens: 64_000,
    pricing: {
      cache_read_per_million: 0.55,
      input_per_million: 5.5,
      output_per_million: 27.5,
      note: "Regional inference rate including the 10% premium; global routing costs 5.00 / 25.00 per million."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_5_sonnet,
    api_name: "anthropic.claude-sonnet-4-5-20250929-v1:0",
    display_name: "Anthropic Claude 4.5 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 64_000,
    pricing: {
      cache_read_per_million: 0.33,
      input_per_million: 3.3,
      output_per_million: 16.5,
      note: "Regional inference rate including the 10% premium; global routing costs 3.00 / 15.00 per million."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 11, 9),
      retirement_date: Date.new(2027, 4, 8),
      replacement_key: :bedrock_claude_5_5_sonnet,
      migration_note: "Bedrock sets its own schedule: Claude Sonnet 4.5 is Legacy on Bedrock with an end of life of " \
        "2027-04-08, later than Anthropic's 2026-11-30 retirement on the Claude API. bedrock_claude_5_5_sonnet does " \
        "not claim temperature or forced and required tool choice: Raif sends no temperature, and passing tool_choice: " \
        "raises Raif::Errors::UnsupportedFeatureError."
    }
  )

  p.model(
    key: :bedrock_claude_4_5_haiku,
    api_name: "anthropic.claude-haiku-4-5-20251001-v1:0",
    display_name: "Anthropic Claude 4.5 Haiku (via AWS Bedrock)",
    max_completion_tokens: 64_000,
    pricing: {
      cache_read_per_million: 0.11,
      input_per_million: 1.1,
      output_per_million: 5.5,
      note: "Regional inference rate including the 10% premium; global routing costs 1.00 / 5.00 per million."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_claude_4_1_opus,
    api_name: "anthropic.claude-opus-4-1-20250805-v1:0",
    display_name: "Claude 4.1 Opus (via AWS Bedrock)",
    max_completion_tokens: 32_000,
    pricing: { cache_read_per_million: 1.5, input_per_million: 15.0, output_per_million: 75.0 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 11, 10),
      retirement_date: Date.new(2027, 1, 8),
      replacement_key: :bedrock_claude_4_8_opus,
      migration_note: "Claude Opus 4.1 has been Legacy on Bedrock since 2026-07-08 and reaches end of life on 2027-01-08. " \
        "While it is Legacy, an account that stops calling it can lose access. Claude Opus 4.8 on Bedrock costs 5.50 " \
        "input / 27.50 output per million, against 15.00 / 75.00. Claude Opus 4.8 does not claim temperature, so Raif " \
        "does not send one."
    }
  )

  p.model(
    key: :bedrock_claude_4_sonnet,
    api_name: "anthropic.claude-sonnet-4-20250514-v1:0",
    display_name: "Anthropic Claude 4 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 64_000,
    pricing: { input_per_million: 3.0, output_per_million: 15.0 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :retired,
      retirement_date: Date.new(2026, 10, 14),
      replacement_key: :bedrock_claude_4_6_sonnet,
      migration_note: "Bedrock ended Claude Sonnet 4 on 2026-10-14, and requests to it fail with \"This model version has " \
        "reached the end of its life\" (observed 2026-11-09). Claude Sonnet 4.6 on Bedrock has the same price and also " \
        "claims temperature, plus native structured outputs."
    }
  )

  p.model(
    key: :bedrock_claude_3_7_sonnet,
    api_name: "anthropic.claude-3-7-sonnet-20250219-v1:0",
    display_name: "Anthropic Claude 3.7 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 8192,
    pricing: { input_per_million: 3.0, output_per_million: 15.0 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :retired,
      retirement_date: Date.new(2026, 7, 30),
      replacement_key: :bedrock_claude_5_sonnet,
      migration_note: "Retired from Raif on 2026-09-14 after the US inference-profile end-of-life on 2026-07-30, the removal " \
        "date announced in the v1.5.0 changelog; a few non-US regions still list the model. Migrate to Claude Sonnet 5."
    }
  )

  p.model(
    key: :bedrock_claude_3_5_sonnet,
    api_name: "anthropic.claude-3-5-sonnet-20241022-v2:0",
    display_name: "Anthropic Claude 3.5 Sonnet (via AWS Bedrock)",
    max_completion_tokens: 8192,
    pricing: { input_per_million: 3.0, output_per_million: 15.0 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: true,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :retired,
      retirement_date: Date.new(2026, 7, 30),
      replacement_key: :bedrock_claude_5_sonnet,
      migration_note: "Retired from Raif on 2026-09-14 after the US inference-profile end-of-life on 2026-07-30, the removal " \
        "date announced in the v1.5.0 changelog; a few non-US regions still list the model. Migrate to Claude Sonnet 5."
    }
  )

  p.model(
    key: :bedrock_amazon_nova_micro,
    api_name: "amazon.nova-micro-v1:0",
    display_name: "Amazon Nova Micro (via AWS Bedrock)",
    max_completion_tokens: 4096,
    pricing: { input_per_million: 0.035, output_per_million: 0.14 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_amazon_nova_lite,
    api_name: "amazon.nova-lite-v1:0",
    display_name: "Amazon Nova Lite (via AWS Bedrock)",
    max_completion_tokens: 4096,
    pricing: { input_per_million: 0.06, output_per_million: 0.24 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_amazon_nova_pro,
    api_name: "amazon.nova-pro-v1:0",
    display_name: "Amazon Nova Pro (via AWS Bedrock)",
    max_completion_tokens: 4096,
    pricing: { input_per_million: 0.8, output_per_million: 3.2 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_deepseek_v3_2,
    api_name: "deepseek.v3.2",
    display_name: "DeepSeek v3.2 (via AWS Bedrock)",
    max_completion_tokens: 8192,
    pricing: { input_per_million: 0.62, output_per_million: 1.85 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_deepseek_r1,
    api_name: "us.deepseek.r1-v1:0",
    display_name: "DeepSeek R1 (via AWS Bedrock)",
    max_completion_tokens: 8192,
    pricing: { input_per_million: 1.35, output_per_million: 5.4 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: false,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 9, 1),
      retirement_date: Date.new(2027, 3, 30),
      replacement_key: :bedrock_deepseek_v3_2,
      migration_note: "DeepSeek-R1 has been Legacy on Bedrock since 2026-09-30 and reaches end of life on 2027-03-30. " \
        "While it is Legacy, an account that stops calling it can lose access. DeepSeek v3.2 on Bedrock " \
        "is newer, cheaper, and supports tool calling and structured outputs."
    }
  )

  p.model(
    key: :bedrock_gpt_oss_120b,
    api_name: "openai.gpt-oss-120b-1:0",
    display_name: "OpenAI GPT-OSS 120B (via AWS Bedrock)",
    max_completion_tokens: 32_768,
    pricing: { input_per_million: 0.15, output_per_million: 0.6 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: false,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_gpt_oss_20b,
    api_name: "openai.gpt-oss-20b-1:0",
    display_name: "OpenAI GPT-OSS 20B (via AWS Bedrock)",
    max_completion_tokens: 32_768,
    pricing: { input_per_million: 0.07, output_per_million: 0.3 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: false,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active
    }
  )

  p.model(
    key: :bedrock_gpt_6_1_sol,
    api_name: "openai.gpt-6.1-sol",
    display_name: "OpenAI GPT-6.1 Sol (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.11,
      input_per_million: 2.2,
      output_per_million: 11.0,
      note: "US geo inference rate including the 10% fee; global routing costs 2.00 / 10.00 per million (0.10 cache read). Above 272K input " \
        "tokens, the full request costs 4.40 / 16.50 per million (0.22 cache read). " \
        "No in-region inference; aws_bedrock_model_name_prefix must name a profile Bedrock offers for this model (us or global)."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 11, 8)
    }
  )

  p.model(
    key: :bedrock_gpt_6_1_terra,
    api_name: "openai.gpt-6.1-terra",
    display_name: "OpenAI GPT-6.1 Terra (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.055,
      input_per_million: 1.1,
      output_per_million: 5.5,
      note: "US geo inference rate including the 10% fee; global routing costs 1.00 / 5.00 per million (0.05 cache read). Above 272K input " \
        "tokens, the full request costs 2.20 / 8.25 per million (0.11 cache read). " \
        "No in-region inference; aws_bedrock_model_name_prefix must name a profile Bedrock offers for this model (us or global)."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 11, 8)
    }
  )

  p.model(
    key: :bedrock_gpt_6_astra,
    api_name: "openai.gpt-6-astra",
    display_name: "OpenAI GPT-6 Astra (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 1.1,
      input_per_million: 11.0,
      output_per_million: 55.0,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 10.00 / 50.00 per million. Above 272K input tokens, " \
        "the full request costs 22.00 / 82.50 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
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
    key: :bedrock_gpt_6_sol,
    api_name: "openai.gpt-6-sol",
    display_name: "OpenAI GPT-6 Sol (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.22,
      input_per_million: 2.2,
      output_per_million: 11.0,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 2.00 / 10.00 per million. Above 272K input tokens, " \
        "the full request costs 4.40 / 16.50 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 28)
    }
  )

  p.model(
    key: :bedrock_gpt_6_luna,
    api_name: "openai.gpt-6-luna",
    display_name: "OpenAI GPT-6 Luna (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.011,
      input_per_million: 0.11,
      output_per_million: 0.55,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 0.10 / 0.50 per million. Above 272K input tokens, " \
        "the full request costs 0.22 / 0.825 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: true,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 28)
    }
  )

  p.model(
    key: :bedrock_gpt_5_6_sol,
    api_name: "openai.gpt-5.6-sol",
    display_name: "OpenAI GPT-5.6 Sol (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.44,
      input_per_million: 4.4,
      output_per_million: 22.0,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 4.00 / 20.00 per million. Above 272K input tokens, the " \
        "full request costs 8.80 / 33.00 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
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
    key: :bedrock_gpt_5_6_terra,
    api_name: "openai.gpt-5.6-terra",
    display_name: "OpenAI GPT-5.6 Terra (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.22,
      input_per_million: 2.2,
      output_per_million: 13.2,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 2.00 / 12.00 per million. Above 272K input tokens, the " \
        "full request costs 4.40 / 19.80 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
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
    key: :bedrock_gpt_5_6_luna,
    api_name: "openai.gpt-5.6-luna",
    display_name: "OpenAI GPT-5.6 Luna (via AWS Bedrock)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.022,
      input_per_million: 0.22,
      output_per_million: 1.32,
      note: "Regional and US geo inference rate including the 10% fee; global routing costs 0.20 / 1.20 per million. Above 272K input tokens, the " \
        "full request costs 0.44 / 1.98 per million."
    },
    capabilities: {
      temperature: false,
      structured_outputs: true,
      strict_structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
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
    key: :bedrock_gpt_oss_safeguard_120b,
    api_name: "openai.gpt-oss-safeguard-120b",
    display_name: "OpenAI GPT-OSS Safeguard 120B (via AWS Bedrock)",
    max_completion_tokens: 32_768,
    pricing: { input_per_million: 0.15, output_per_million: 0.6 },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 21)
    }
  )

  p.model(
    key: :bedrock_gpt_oss_safeguard_20b,
    api_name: "openai.gpt-oss-safeguard-20b",
    display_name: "OpenAI GPT-OSS Safeguard 20B (via AWS Bedrock)",
    max_completion_tokens: 32_768,
    pricing: { input_per_million: 0.07, output_per_million: 0.2 },
    capabilities: {
      temperature: true,
      structured_outputs: false,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 21)
    }
  )

  p.model(
    key: :bedrock_deepseek_v3_1,
    api_name: "deepseek.v3-v1:0",
    display_name: "DeepSeek V3.1 (via AWS Bedrock)",
    max_completion_tokens: 8192,
    pricing: {
      input_per_million: 0.58,
      output_per_million: 1.68,
      note: "Standard on-demand rate in US West (Oregon). Bedrock does not offer this model in us-east-1, raif's default aws_bedrock_region, so " \
        "set the region to us-west-2 or us-east-2 before using this key."
    },
    capabilities: {
      temperature: true,
      structured_outputs: true,
      native_tool_use: true,
      streaming: true,
      batch_inference: false,
      images: false,
      pdfs: false,
      provider_managed_tools: []
    },
    lifecycle: {
      status: :deprecated,
      added_on: Date.new(2026, 9, 21),
      deprecated_on: Date.new(2026, 11, 10),
      retirement_date: Date.new(2027, 3, 30),
      replacement_key: :bedrock_deepseek_v3_2,
      migration_note: "DeepSeek-V3.1 has been Legacy on Bedrock since 2026-09-30 and reaches end of life on 2027-03-30. " \
        "While it is Legacy, an account that stops calling it can lose access. DeepSeek v3.2 claims the " \
        "same capabilities and is also offered in us-east-1. It costs 0.62 input / 1.85 output per million, " \
        "against 0.58 / 1.68."
    }
  )
end
