# frozen_string_literal: true

provider :open_router do |p|
  p.references(
    models_doc: "https://openrouter.ai/models",
    pricing: "https://openrouter.ai/models",
    deprecations: "https://openrouter.ai/docs/guides/overview/models"
  )

  p.model(
    key: :open_router_gemini_4_hydrogen,
    api_name: "google/gemini-4-hydrogen",
    display_name: "Gemini 4 Hydrogen (via OpenRouter)",
    max_completion_tokens: 65_536,
    pricing: {
      cache_read_per_million: 0.075,
      input_per_million: 1.5,
      output_per_million: 7.5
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
      added_on: Date.new(2026, 11, 12)
    }
  )

  p.model(
    key: :open_router_gemini_4_carbon,
    api_name: "google/gemini-4-carbon",
    display_name: "Gemini 4 Carbon (via OpenRouter)",
    max_completion_tokens: 65_536,
    non_streaming_max_completion_tokens: 32_768,
    pricing: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 },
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
      added_on: Date.new(2026, 11, 12)
    }
  )

  p.model(
    key: :open_router_gemini_4_argon,
    api_name: "google/gemini-4-argon",
    display_name: "Gemini 4 Argon (via OpenRouter)",
    max_completion_tokens: 65_536,
    non_streaming_max_completion_tokens: 32_768,
    pricing: {
      cache_read_per_million: 0.1,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Mirrors Google's introductory rate through 2026-11-30; followed_by is Google's standard rate from 2026-12-01",
      valid_until: Date.new(2026, 11, 30),
      followed_by: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 }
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
      status: :retired,
      added_on: Date.new(2026, 10, 14),
      deprecated_on: Date.new(2026, 12, 1),
      retirement_date: Date.new(2026, 12, 15),
      replacement_key: :open_router_gemini_4_carbon,
      migration_note: "Retired on 2026-12-15, when Google began to route gemini-4-argon requests to gemini-4-carbon."
    }
  )

  p.model(
    key: :open_router_gemini_3_8_flash,
    api_name: "google/gemini-3.8-flash",
    display_name: "Gemini 3.8 Flash (via OpenRouter)",
    max_completion_tokens: 65_536,
    pricing: {
      cache_read_per_million: 0.075,
      input_per_million: 0.75,
      output_per_million: 3.75,
      note: "Mirrors Google's introductory rate through 2026-12-31; followed_by is Google's standard rate from 2027-01-01",
      valid_until: Date.new(2026, 12, 31),
      followed_by: { cache_read_per_million: 0.15, input_per_million: 1.5, output_per_million: 7.5 }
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
    key: :open_router_claude_5_6_opus,
    api_name: "anthropic/claude-opus-5.6",
    display_name: "Anthropic Claude 5.6 Opus (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 },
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
    key: :open_router_claude_5_6_sonnet,
    api_name: "anthropic/claude-sonnet-5.6",
    display_name: "Anthropic Claude 5.6 Sonnet (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.1, input_per_million: 2.0, output_per_million: 10.0 },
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
    key: :open_router_claude_5_5_opus,
    api_name: "anthropic/claude-opus-5.5",
    display_name: "Anthropic Claude 5.5 Opus (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.2, input_per_million: 4.0, output_per_million: 20.0 },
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
      added_on: Date.new(2026, 11, 11)
    }
  )

  p.model(
    key: :open_router_claude_5_1_fable,
    api_name: "anthropic/claude-fable-5.1",
    display_name: "Anthropic Claude Fable 5.1 (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: { cache_read_per_million: 0.25, input_per_million: 10.0, output_per_million: 50.0 },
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
      added_on: Date.new(2026, 11, 11)
    }
  )

  p.model(
    key: :open_router_claude_5_fable,
    api_name: "anthropic/claude-fable-5",
    display_name: "Anthropic Claude Fable 5 (via OpenRouter)",
    pricing: { cache_read_per_million: 1.0, input_per_million: 10.0, output_per_million: 50.0 },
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
    key: :open_router_claude_4_8_opus,
    api_name: "anthropic/claude-opus-4.8",
    display_name: "Anthropic Claude 4.8 Opus (via OpenRouter)",
    pricing: { cache_read_per_million: 0.5, input_per_million: 5.0, output_per_million: 25.0 },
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
    key: :open_router_claude_5_sonnet,
    api_name: "anthropic/claude-sonnet-5",
    display_name: "Anthropic Claude 5 Sonnet (via OpenRouter)",
    pricing: { cache_read_per_million: 0.2, input_per_million: 2.0, output_per_million: 10.0 },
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
    key: :open_router_deepseek_chat_v3,
    api_name: "deepseek/deepseek-chat-v3-0324",
    display_name: "DeepSeek Chat v3 (via OpenRouter)",
    pricing: { input_per_million: 0.24, output_per_million: 0.9 },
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
    key: :open_router_deepseek_v3_1,
    api_name: "deepseek/deepseek-chat-v3.1",
    display_name: "DeepSeek v3.1 (via OpenRouter)",
    pricing: { input_per_million: 0.25, output_per_million: 0.95 },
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
    key: :open_router_deepseek_v3_2,
    api_name: "deepseek/deepseek-v3.2",
    display_name: "DeepSeek v3.2 (via OpenRouter)",
    pricing: {
      input_per_million: 0.2088,
      output_per_million: 0.3096,
      note: "28% off promotional price shown on openrouter.ai as of 2026-09-01; no end date documented"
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
      status: :active
    }
  )

  p.model(
    key: :open_router_deepseek_v4_flash,
    api_name: "deepseek/deepseek-v4-flash-0731",
    display_name: "DeepSeek V4 Flash (via OpenRouter)",
    pricing: {
      input_per_million: 0.04998,
      output_per_million: 0.09996,
      note: "64% off promotional price shown on openrouter.ai as of 2026-09-01 (base approximately 0.14 in / 0.28 out); no end date documented"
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
      status: :active,
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_deepseek_v4_pro,
    api_name: "deepseek/deepseek-v4-pro-0813",
    display_name: "DeepSeek V4 Pro (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.022,
      input_per_million: 0.66,
      output_per_million: 1.98,
      note: "Rate of the DeepSeek endpoint on OpenRouter. OpenRouter can route a request to another host at a different rate."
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
      status: :active,
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_gemini_2_5_flash,
    api_name: "google/gemini-2.5-flash",
    display_name: "Gemini 2.5 Flash (via OpenRouter)",
    pricing: { cache_read_per_million: 0.03, input_per_million: 0.3, output_per_million: 2.5 },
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
      status: :retired,
      deprecated_on: Date.new(2026, 11, 9),
      retirement_date: Date.new(2026, 12, 1),
      replacement_key: :open_router_gemini_3_5_flash_lite,
      migration_note: "Retired on 2026-12-01, when Google began to route gemini-2.5-flash requests to " \
        "gemini-3.5-flash-lite and bill them at Gemini 3.5 Flash-Lite rates."
    }
  )

  p.model(
    key: :open_router_gemini_3_7_flash,
    api_name: "google/gemini-3.7-flash",
    display_name: "Gemini 3.7 Flash (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.075,
      input_per_million: 0.75,
      output_per_million: 3.75,
      note: "Mirrors Google's introductory rate through 2026-12-31 (followed_by is Google's standard rate from 2027-01-01); " \
        "OpenRouter's Vertex-backed endpoint is currently discounted a further 75% to 0.375 / 1.875 depending on routing",
      valid_until: Date.new(2026, 12, 31),
      followed_by: { cache_read_per_million: 0.15, input_per_million: 1.5, output_per_million: 7.5 }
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
      status: :retired,
      added_on: Date.new(2026, 8, 26),
      deprecated_on: Date.new(2026, 11, 10),
      retirement_date: Date.new(2026, 12, 1),
      replacement_key: :open_router_gemini_3_8_flash,
      migration_note: "Retired on 2026-12-01. OpenRouter serves this model through Google, which routes gemini-3.7-flash " \
        "requests to gemini-3.8-flash and gives no shutdown date."
    }
  )

  p.model(
    key: :open_router_gemini_3_6_flash,
    api_name: "google/gemini-3.6-flash",
    display_name: "Gemini 3.6 Flash (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.075,
      input_per_million: 0.75,
      output_per_million: 3.75,
      note: "Mirrors Google's introductory rate through 2026-12-31; followed_by is Google's standard rate from 2027-01-01",
      valid_until: Date.new(2026, 12, 31),
      followed_by: { cache_read_per_million: 0.15, input_per_million: 1.5, output_per_million: 7.5 }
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
      added_on: Date.new(2026, 8, 26)
    }
  )

  p.model(
    key: :open_router_gemini_3_5_flash,
    api_name: "google/gemini-3.5-flash",
    display_name: "Gemini 3.5 Flash (via OpenRouter)",
    pricing: { cache_read_per_million: 0.15, input_per_million: 1.5, output_per_million: 9.0 },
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
      status: :retired,
      deprecated_on: Date.new(2026, 11, 10),
      retirement_date: Date.new(2026, 12, 1),
      replacement_key: :open_router_gemini_3_6_flash,
      migration_note: "Retired on 2026-12-01. OpenRouter serves this model through Google, which routes gemini-3.5-flash " \
        "requests to gemini-3.6-flash and gives no shutdown date."
    }
  )

  p.model(
    key: :open_router_gemini_3_5_flash_lite,
    api_name: "google/gemini-3.5-flash-lite",
    display_name: "Gemini 3.5 Flash-Lite (via OpenRouter)",
    pricing: { cache_read_per_million: 0.03, input_per_million: 0.3, output_per_million: 2.5 },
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
      added_on: Date.new(2026, 8, 26)
    }
  )

  p.model(
    key: :open_router_gemini_2_5_pro,
    api_name: "google/gemini-2.5-pro",
    display_name: "Gemini 2.5 Pro (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.125,
      input_per_million: 1.25,
      output_per_million: 10.0,
      note: "Above 200K input tokens, input and cache rates double to 2.50 input / 0.25 cached input per million " \
        "and output rises to 15.00 per million."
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
      status: :retired,
      deprecated_on: Date.new(2026, 9, 28),
      retirement_date: Date.new(2026, 12, 1),
      replacement_key: :open_router_gemini_3_8_flash,
      migration_note: "Retired on 2026-12-01, when Google began to route gemini-2.5-pro requests to gemini-3.8-flash " \
        "and bill them at Gemini 3.8 Flash rates."
    }
  )

  p.model(
    key: :open_router_gemini_3_1_pro_preview,
    api_name: "google/gemini-3.1-pro-preview",
    display_name: "Gemini 3.1 Pro Preview (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 2.0,
      output_per_million: 12.0,
      note: "Above 200K input tokens, input and cache rates double to 4.00 input / 0.40 cached input per million " \
        "and output rises to 18.00 per million."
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
    key: :open_router_gemini_3_1_flash_lite_preview,
    api_name: "google/gemini-3.1-flash-lite-preview",
    display_name: "Gemini 3.1 Flash-Lite Preview (via OpenRouter)",
    pricing: { cache_read_per_million: 0.025, input_per_million: 0.25, output_per_million: 1.5 },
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
      status: :retired,
      deprecated_on: Date.new(2026, 9, 28),
      retirement_date: Date.new(2026, 10, 28),
      replacement_key: :open_router_gemini_3_5_flash_lite,
      migration_note: "Google shut down gemini-3.1-flash-lite-preview on 2026-05-25. OpenRouter still listed it on 2026-12-18, " \
        "with an expiration date of 2026-12-28."
    }
  )

  p.model(
    key: :open_router_glm_5_2,
    api_name: "z-ai/glm-5.2",
    display_name: "GLM 5.2 (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.26,
      input_per_million: 1.4,
      output_per_million: 4.4,
      note: "Rate of the Z.AI endpoint on OpenRouter. OpenRouter can route a request to another host at a different rate."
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
      status: :active,
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_glm_5_3,
    api_name: "z-ai/glm-5.3",
    display_name: "GLM 5.3 (via OpenRouter)",
    pricing: { cache_read_per_million: 0.26, input_per_million: 1.4, output_per_million: 4.4 },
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
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_glm_5_3_flash,
    api_name: "z-ai/glm-5.3-flash",
    display_name: "GLM 5.3 Flash (via OpenRouter)",
    pricing: { cache_read_per_million: 0.03, input_per_million: 0.15, output_per_million: 0.5 },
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
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_kimi_k2_thinking,
    api_name: "moonshotai/kimi-k2-thinking",
    display_name: "Kimi K2 Thinking (via OpenRouter)",
    # Explicit cap because OpenRouter's default for this model (its advertised 100352 max
    # output) exceeds what its current endpoints actually enforce (98304/102400 as of
    # 2026-09-01), so requests without max_tokens are rejected upstream.
    max_completion_tokens: 98_304,
    pricing: { input_per_million: 0.6, output_per_million: 2.5 },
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
    key: :open_router_kimi_k2_5,
    api_name: "moonshotai/kimi-k2.5",
    display_name: "Kimi K2.5 (via OpenRouter)",
    pricing: { input_per_million: 0.45, output_per_million: 2.25 },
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
      status: :active
    }
  )

  p.model(
    key: :open_router_kimi_k2_6,
    api_name: "moonshotai/kimi-k2.6",
    display_name: "Kimi K2.6 (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.16,
      input_per_million: 0.95,
      output_per_million: 4.0,
      note: "Rate of the Moonshot AI endpoint on OpenRouter. OpenRouter can route a request to another host at a different rate."
    },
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
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_kimi_k3,
    api_name: "moonshotai/kimi-k3",
    display_name: "Kimi K3 (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.3,
      input_per_million: 3.0,
      output_per_million: 15.0,
      note: "Rate of the Moonshot AI endpoint on OpenRouter. OpenRouter can route a request to another host at a different rate."
    },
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
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_llama_3_3_70b_instruct,
    api_name: "meta-llama/llama-3.3-70b-instruct",
    display_name: "Meta Llama 3.3 70B Instruct (via OpenRouter)",
    pricing: { input_per_million: 0.1, output_per_million: 0.25 },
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
    key: :open_router_llama_3_1_8b_instruct,
    api_name: "meta-llama/llama-3.1-8b-instruct",
    display_name: "Meta Llama 3.1 8B Instruct (via OpenRouter)",
    pricing: { input_per_million: 0.02, output_per_million: 0.03 },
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
    key: :open_router_llama_4_maverick,
    api_name: "meta-llama/llama-4-maverick",
    display_name: "Meta Llama 4 Maverick (via OpenRouter)",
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
      status: :active
    }
  )

  p.model(
    key: :open_router_llama_4_scout,
    api_name: "meta-llama/llama-4-scout",
    display_name: "Meta Llama 4 Scout (via OpenRouter)",
    pricing: { input_per_million: 0.08, output_per_million: 0.3 },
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
    key: :open_router_minimax_m2,
    api_name: "minimax/minimax-m2",
    display_name: "Minimax M2 (via OpenRouter)",
    pricing: { input_per_million: 0.255, output_per_million: 1.02 },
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
      status: :retired,
      replacement_key: :open_router_minimax_m2_5,
      migration_note: "OpenRouter no longer serves minimax/minimax-m2: on 2026-11-11 requests returned 404 \"no provider serves " \
        "this model anymore\", and the model listed no endpoints. Migrate to MiniMax M2.5."
    }
  )

  p.model(
    key: :open_router_minimax_m2_1,
    api_name: "minimax/minimax-m2.1",
    display_name: "Minimax M2.1 (via OpenRouter)",
    pricing: { input_per_million: 0.27, output_per_million: 0.95 },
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
      status: :retired,
      replacement_key: :open_router_minimax_m2_5,
      migration_note: "OpenRouter no longer serves minimax/minimax-m2.1: on 2026-11-11 requests returned 404 \"no provider serves " \
        "this model anymore\", and the model listed no endpoints. Migrate to MiniMax M2.5."
    }
  )

  p.model(
    key: :open_router_minimax_m2_5,
    api_name: "minimax/minimax-m2.5",
    display_name: "Minimax M2.5 (via OpenRouter)",
    pricing: { input_per_million: 0.27, output_per_million: 0.95 },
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
    key: :open_router_mistral_large_3_2512,
    api_name: "mistralai/mistral-large-2512",
    display_name: "Mistral Large 3 (via OpenRouter)",
    pricing: { cache_read_per_million: 0.05, input_per_million: 0.5, output_per_million: 1.5 },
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
      deprecated_on: Date.new(2026, 10, 31),
      retirement_date: Date.new(2027, 4, 30),
      migration_note: "Mistral deprecated mistral-large-2512 on 2026-10-31 and retires it on 2027-04-30, naming " \
        "Mistral Large 4 as the replacement. Raif has Mistral Large 4 on the Mistral API as mistral_large_4 and " \
        "has no OpenRouter key for it."
    }
  )

  p.model(
    key: :open_router_mistral_medium_3_5,
    api_name: "mistralai/mistral-medium-3-5",
    display_name: "Mistral Medium 3.5 (via OpenRouter)",
    pricing: { input_per_million: 1.5, output_per_million: 7.5 },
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
      added_on: Date.new(2026, 9, 1),
      deprecated_on: Date.new(2026, 10, 31),
      retirement_date: Date.new(2027, 4, 30),
      migration_note: "Mistral deprecated mistral-medium-3-5 on 2026-10-31 and retires it on 2027-04-30, naming " \
        "Mistral Large 4 as the replacement. Raif has Mistral Large 4 on the Mistral API as mistral_large_4 and " \
        "has no OpenRouter key for it. OpenRouter listed no expiration date for mistralai/mistral-medium-3-5 on 2026-12-21."
    }
  )

  p.model(
    key: :open_router_mistral_small_4,
    api_name: "mistralai/mistral-small-2603",
    display_name: "Mistral Small 4 (via OpenRouter)",
    pricing: { cache_read_per_million: 0.015, input_per_million: 0.15, output_per_million: 0.6 },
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
      added_on: Date.new(2026, 9, 1)
    }
  )

  p.model(
    key: :open_router_mistral_small_3_2_24b,
    api_name: "mistralai/mistral-small-3.2-24b-instruct",
    display_name: "Mistral Small 3.2 24B (via OpenRouter)",
    pricing: { input_per_million: 0.075, output_per_million: 0.2 },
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
      status: :active
    }
  )

  p.model(
    key: :open_router_muse_wonder,
    api_name: "meta/muse-wonder",
    display_name: "Meta Muse Wonder (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 4.0,
      output_per_million: 20.0
    },
    capabilities: {
      temperature: true,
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
      added_on: Date.new(2026, 10, 14)
    }
  )

  p.model(
    key: :open_router_open_ai_gpt_6_astra,
    api_name: "openai/gpt-6-astra",
    display_name: "OpenAI GPT-6 Astra (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 1.0,
      input_per_million: 10.0,
      output_per_million: 50.0,
      note: "Above 272K input tokens, the full request costs 20.00 input / 75.00 output per million tokens."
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
      added_on: Date.new(2026, 11, 11)
    }
  )

  p.model(
    key: :open_router_open_ai_gpt_6_1_sol,
    api_name: "openai/gpt-6.1-sol",
    display_name: "OpenAI GPT-6.1 Sol (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.1,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Above 272K input tokens, input and cache rates double to 4.00 input / 0.20 cached input per million " \
        "and output rises to 15.00 per million."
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
      added_on: Date.new(2026, 11, 11)
    }
  )

  p.model(
    key: :open_router_open_ai_gpt_6_1_terra,
    api_name: "openai/gpt-6.1-terra",
    display_name: "OpenAI GPT-6.1 Terra (via OpenRouter)",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.05,
      input_per_million: 1.0,
      output_per_million: 5.0,
      note: "Above 272K input tokens, input and cache rates double to 2.00 input / 0.10 cached input per million " \
        "and output rises to 7.50 per million."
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
      added_on: Date.new(2026, 11, 11)
    }
  )

  p.model(
    key: :open_router_open_ai_gpt_oss_120b,
    api_name: "openai/gpt-oss-120b",
    display_name: "OpenAI GPT-OSS 120B (via OpenRouter)",
    pricing: { input_per_million: 0.037, output_per_million: 0.17 },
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
    key: :open_router_open_ai_gpt_oss_20b,
    api_name: "openai/gpt-oss-20b",
    display_name: "OpenAI GPT-OSS 20B (via OpenRouter)",
    pricing: { input_per_million: 0.05, output_per_million: 0.2 },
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
    key: :open_router_grok_4_20,
    api_name: "x-ai/grok-4.20",
    display_name: "Grok 4.20 (via OpenRouter)",
    pricing: { cache_read_per_million: 0.2, input_per_million: 1.25, output_per_million: 2.5 },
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
    key: :open_router_grok_4_5,
    api_name: "x-ai/grok-4.5",
    display_name: "Grok 4.5 (via OpenRouter)",
    pricing: { cache_read_per_million: 0.3, input_per_million: 2.0, output_per_million: 6.0 },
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
    key: :open_router_grok_4_6,
    api_name: "x-ai/grok-4.6",
    display_name: "Grok 4.6 (via OpenRouter)",
    pricing: {
      cache_read_per_million: 0.5,
      input_per_million: 2.0,
      output_per_million: 6.0,
      note: "Rates are for OpenRouter default routing to the standard xAI endpoint. The xAI priority endpoint is $4.00 / $12.00 " \
        "and the Amazon Bedrock endpoint is $2.20 / $6.60 per million. Prompts of 200K tokens or more bill at double rates on every endpoint. " \
        "No promotional pricing was documented at launch."
    },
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
      added_on: Date.new(2026, 8, 26)
    }
  )

  p.model(
    key: :open_router_google_gemma_4_31b_it,
    api_name: "google/gemma-4-31b-it",
    display_name: "Google Gemma 4 31B IT (via OpenRouter)",
    pricing: { input_per_million: 0.09, output_per_million: 0.34 },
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
    key: :open_router_qwen_qwen3_8_27b,
    api_name: "qwen/qwen3.8-27b",
    display_name: "Qwen3.8 27B (via OpenRouter)",
    max_completion_tokens: 32_768,
    pricing: {
      cache_read_per_million: 0.085,
      input_per_million: 0.425,
      output_per_million: 2.55,
      note: "Rate of the Alibaba endpoint on OpenRouter. OpenRouter can route a request to another host at a different rate."
    },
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
      added_on: Date.new(2026, 9, 15)
    }
  )

  p.model(
    key: :open_router_meta_muse_glimmer_30b,
    api_name: "meta/muse-glimmer-30b",
    display_name: "Meta Muse Glimmer 30B (via OpenRouter)",
    max_completion_tokens: 32_768,
    pricing: { input_per_million: 0.35, output_per_million: 1.5 },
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
      added_on: Date.new(2026, 9, 15)
    }
  )

  p.model(
    key: :open_router_qwen_qwen3_8_max,
    api_name: "qwen/qwen3.8-max-0902",
    display_name: "Qwen3.8 Max (via OpenRouter)",
    max_completion_tokens: 131_072,
    pricing: { cache_read_per_million: 0.25, input_per_million: 2.0, output_per_million: 6.0 },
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
      added_on: Date.new(2026, 9, 21)
    }
  )
end
