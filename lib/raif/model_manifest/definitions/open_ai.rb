# frozen_string_literal: true

provider :open_ai do |p|
  p.references(
    models_doc: "https://developers.openai.com/api/docs/models",
    pricing: "https://developers.openai.com/api/docs/pricing",
    deprecations: "https://developers.openai.com/api/docs/deprecations",
    docs_index: "https://developers.openai.com/api/docs/llms.txt"
  )

  p.model(
    key_base: :gpt_6_3_astra,
    api_name: "gpt-6.3-astra",
    display_name: "OpenAI GPT-6.3 Astra",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.4,
      input_per_million: 8.0,
      output_per_million: 40.0,
      note: "Above 272K input tokens, input and cache rates double to 16.00 input / 0.80 cached input per million " \
        "and output rises to 60.00 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 12, 21)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Smoke 2026-12-22: Chat Completions accepted low through xhigh and rejected max.
          reasoning_effort_levels: %i[low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models/gpt-6.3-astra, checked 2026-12-22.
          reasoning_effort_levels: %i[low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_2_astra,
    api_name: "gpt-6.2-astra",
    display_name: "OpenAI GPT-6.2 Astra",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.4,
      input_per_million: 8.0,
      output_per_million: 40.0,
      note: "Above 272K input tokens, input and cache rates double to 16.00 input / 0.80 cached input per million " \
        "and output rises to 60.00 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 11, 23)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Probed 2026-12-18: Chat Completions accepts low through xhigh and rejects none and max.
          reasoning_effort_levels: %i[low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/guides/deployment-checklist, checked 2026-12-18.
          reasoning_effort_levels: %i[low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_2_sol,
    api_name: "gpt-6.2-sol",
    display_name: "OpenAI GPT-6.2 Sol",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.1,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Above 272K input tokens, input and cache rates double to 4.00 input / 0.20 cached input per million " \
        "and output rises to 15.00 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 11, 23)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Probed 2026-12-18: Chat Completions accepts low through xhigh and rejects none and max.
          reasoning_effort_levels: %i[low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/guides/deployment-checklist, checked 2026-12-18.
          reasoning_effort_levels: %i[low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_astra,
    api_name: "gpt-6-astra",
    display_name: "OpenAI GPT-6 Astra",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 1.0,
      input_per_million: 10.0,
      output_per_million: 50.0,
      note: "Above 272K input tokens, the full request costs 20.00 input / 75.00 output per million tokens."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 14)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_1_sol,
    api_name: "gpt-6.1-sol",
    display_name: "OpenAI GPT-6.1 Sol",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.1,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Above 272K input tokens, input and cache rates double to 4.00 input / 0.20 cached input per million " \
        "and output rises to 15.00 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 29)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_1_terra,
    api_name: "gpt-6.1-terra",
    display_name: "OpenAI GPT-6.1 Terra",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.05,
      input_per_million: 1.0,
      output_per_million: 5.0,
      note: "Above 272K input tokens, input and cache rates double to 2.00 input / 0.10 cached input per million " \
        "and output rises to 7.50 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 11, 8)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_sol,
    api_name: "gpt-6-sol",
    display_name: "OpenAI GPT-6 Sol",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.2,
      input_per_million: 2.0,
      output_per_million: 10.0,
      note: "Above 272K input tokens, input and cache rates double to 4.00 input / 0.40 cached input per million " \
        "and output rises to 15.00 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 22)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_6_luna,
    api_name: "gpt-6-luna",
    display_name: "OpenAI GPT-6 Luna",
    max_completion_tokens: 128_000,
    pricing: {
      cache_read_per_million: 0.01,
      input_per_million: 0.1,
      output_per_million: 0.5,
      note: "Above 272K input tokens, input and cache rates double to 0.20 input / 0.02 cached input per million " \
        "and output rises to 0.75 per million."
    },
    lifecycle: {
      status: :active,
      added_on: Date.new(2026, 9, 22)
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_6_sol,
    api_name: "gpt-5.6-sol",
    display_name: "OpenAI GPT-5.6 Sol",
    pricing: {
      cache_read_per_million: 0.5,
      input_per_million: 5.0,
      output_per_million: 30.0,
      note: "Above 272K input tokens the full request bills at 10.00 input / 1.00 cached input / 45.00 output per million."
    },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_6_terra,
    api_name: "gpt-5.6-terra",
    display_name: "OpenAI GPT-5.6 Terra",
    pricing: { cache_read_per_million: 0.2, input_per_million: 2.0, output_per_million: 12.0 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_6_luna,
    api_name: "gpt-5.6-luna",
    display_name: "OpenAI GPT-5.6 Luna",
    pricing: { cache_read_per_million: 0.02, input_per_million: 0.2, output_per_million: 1.2 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: false,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18; a live smoke on 2026-12-21
          # showed Chat Completions rejected max, which Responses accepts.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh max]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_5,
    api_name: "gpt-5.5",
    display_name: "OpenAI GPT-5.5",
    pricing: {
      cache_read_per_million: 0.5,
      input_per_million: 5.0,
      output_per_million: 30.0,
      note: "Above 272K input tokens, input and cache rates double to 10.00 input / 1.00 cached input per million " \
        "and output rises to 45.00 per million."
    },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Probed 2026-12-18: Chat Completions rejects function tools at any reasoning effort other than none,
          # so only none is declared here; the Responses key accepts none through xhigh.
          reasoning_effort_levels: %i[none]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_4,
    api_name: "gpt-5.4",
    display_name: "OpenAI GPT-5.4",
    pricing: {
      cache_read_per_million: 0.25,
      input_per_million: 2.5,
      output_per_million: 15.0,
      note: "Above 272K input tokens, input and cache rates double to 5.00 input / 0.50 cached input per million " \
        "and output rises to 22.50 per million."
    },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Probed 2026-12-18: Chat Completions rejects function tools at any reasoning effort other than none,
          # so only none is declared here; the Responses key accepts none through xhigh.
          reasoning_effort_levels: %i[none]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_2,
    api_name: "gpt-5.2",
    display_name: "OpenAI GPT-5.2",
    pricing: { cache_read_per_million: 0.175, input_per_million: 1.75, output_per_million: 14.0 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_3,
    api_name: "gpt-5.3",
    display_name: "OpenAI GPT-5.3",
    pricing: { input_per_million: 1.75, output_per_million: 14.0 },
    lifecycle: {
      status: :retired,
      replacement_key: :open_ai_responses_gpt_5_6_sol,
      migration_note: "No general-purpose gpt-5.3 API model was published; OpenAI only offered gpt-5.3-codex and the shut-down gpt-5.3-chat-latest."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_1,
    api_name: "gpt-5.1",
    display_name: "OpenAI GPT-5.1",
    pricing: { cache_read_per_million: 0.125, input_per_million: 1.25, output_per_million: 10.0 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 1),
      retirement_date: Date.new(2027, 4, 1),
      replacement_key: :open_ai_responses_gpt_6_sol,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6-sol. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_sol for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5,
    api_name: "gpt-5",
    display_name: "OpenAI GPT-5",
    pricing: { cache_read_per_million: 0.125, input_per_million: 1.25, output_per_million: 10.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_2_sol,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6.2-sol. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_2_sol for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_2_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_4_mini,
    api_name: "gpt-5.4-mini",
    display_name: "OpenAI GPT-5.4 Mini",
    pricing: { cache_read_per_million: 0.075, input_per_million: 0.75, output_per_million: 4.5 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      completions: {
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: [],
          # Probed 2026-12-18: Chat Completions rejects function tools at any reasoning effort other than none,
          # so only none is declared here; the Responses key accepts none through xhigh.
          reasoning_effort_levels: %i[none]
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[none low medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_4_nano,
    api_name: "gpt-5.4-nano",
    display_name: "OpenAI GPT-5.4 Nano",
    pricing: { cache_read_per_million: 0.02, input_per_million: 0.2, output_per_million: 1.25 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 1),
      retirement_date: Date.new(2027, 4, 1),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_mini,
    api_name: "gpt-5-mini",
    display_name: "OpenAI GPT-5 Mini",
    pricing: { cache_read_per_million: 0.025, input_per_million: 0.25, output_per_million: 2.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_1_terra,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6.1-terra. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_1_terra for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_1_terra },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_nano,
    api_name: "gpt-5-nano",
    display_name: "OpenAI GPT-5 Nano",
    pricing: { cache_read_per_million: 0.005, input_per_million: 0.05, output_per_million: 0.4 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_4o_mini,
    api_name: "gpt-4o-mini",
    display_name: "OpenAI GPT-4o Mini",
    pricing: { cache_read_per_million: 0.075, input_per_million: 0.15, output_per_million: 0.6 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 14),
      retirement_date: Date.new(2027, 1, 14),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "OpenAI's notice lists the gpt-4o-mini-2024-07-18 snapshot behind this alias. Use gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_4o,
    api_name: "gpt-4o",
    display_name: "OpenAI GPT-4o",
    pricing: { cache_read_per_million: 1.25, input_per_million: 2.5, output_per_million: 10.0 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 14),
      retirement_date: Date.new(2027, 1, 14),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "OpenAI's notice lists the gpt-4o-2024-08-06 and gpt-4o-2024-11-20 snapshots behind this alias. Use gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_3_5_turbo,
    api_name: "gpt-3.5-turbo",
    display_name: "OpenAI GPT-3.5 Turbo",
    pricing: { input_per_million: 0.5, output_per_million: 1.5 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_terra,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-5.6-terra."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_terra },
        capabilities: {
          temperature: true,
          structured_outputs: false,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: false,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: false,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: false,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_4_1,
    api_name: "gpt-4.1",
    display_name: "OpenAI GPT-4.1",
    pricing: { cache_read_per_million: 0.5, input_per_million: 2.0, output_per_million: 8.0 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 14),
      retirement_date: Date.new(2027, 1, 14),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "OpenAI's notice lists the gpt-4.1-2025-04-14 snapshot behind this alias. Use gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_4_1_mini,
    api_name: "gpt-4.1-mini",
    display_name: "OpenAI GPT-4.1 Mini",
    pricing: { cache_read_per_million: 0.1, input_per_million: 0.4, output_per_million: 1.6 },
    lifecycle: {
      status: :deprecated,
      deprecated_on: Date.new(2026, 10, 14),
      retirement_date: Date.new(2027, 1, 14),
      replacement_key: :open_ai_responses_gpt_6_luna,
      migration_note: "OpenAI's notice lists the gpt-4.1-mini-2025-04-14 snapshot behind this alias. Use gpt-6-luna. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_luna for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_luna },
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_4_1_nano,
    api_name: "gpt-4.1-nano",
    display_name: "OpenAI GPT-4.1 Nano",
    pricing: { input_per_million: 0.1, output_per_million: 0.4 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_luna,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-5.6-luna."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_luna },
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :o1,
    api_name: "o1",
    display_name: "OpenAI o1",
    pricing: { input_per_million: 15.0, output_per_million: 60.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_sol,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-5.6-sol."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :o3,
    api_name: "o3",
    display_name: "OpenAI o3",
    pricing: { cache_read_per_million: 0.5, input_per_million: 2.0, output_per_million: 8.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_2_sol,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-6.2-sol. " \
        "Its Chat Completions endpoint does not claim tool calls; use open_ai_responses_gpt_6_2_sol for tools."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_6_2_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :o3_mini,
    api_name: "o3-mini",
    display_name: "OpenAI o3 Mini",
    pricing: { input_per_million: 1.1, output_per_million: 4.4 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_sol,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-5.6-sol."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_sol },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :o4_mini,
    api_name: "o4-mini",
    display_name: "OpenAI o4 Mini",
    pricing: { input_per_million: 1.1, output_per_million: 4.4 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_terra,
      migration_note: "Use the matching Chat Completions or Responses endpoint for gpt-5.6-terra."
    },
    endpoints: {
      completions: {
        lifecycle: { replacement_key: :open_ai_gpt_5_6_terra },
        capabilities: {
          temperature: false,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: false,
          provider_managed_tools: []
        }
      },
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: %i[web_search code_execution image_generation]
        }
      }
    }
  )

  p.model(
    key_base: :o1_pro,
    api_name: "o1-pro",
    display_name: "OpenAI o1 Pro",
    pricing: { input_per_million: 150.0, output_per_million: 600.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 4, 22),
      retirement_date: Date.new(2026, 10, 23),
      replacement_key: :open_ai_responses_gpt_5_6_sol,
      migration_note: "OpenAI suggests gpt-5.6-sol with reasoning.mode: pro, a mode raif does not expose."
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: []
        }
      }
    }
  )

  p.model(
    key_base: :o3_pro,
    api_name: "o3-pro",
    display_name: "OpenAI o3 Pro",
    pricing: { input_per_million: 20.0, output_per_million: 80.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_2_sol,
      migration_note: "OpenAI suggests gpt-6.2-sol on the Responses API with reasoning.mode set to pro, a mode raif does not send."
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: []
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_pro,
    api_name: "gpt-5-pro",
    display_name: "OpenAI GPT-5 Pro",
    pricing: { input_per_million: 15.0, output_per_million: 120.0 },
    lifecycle: {
      status: :retired,
      deprecated_on: Date.new(2026, 6, 11),
      retirement_date: Date.new(2026, 12, 11),
      replacement_key: :open_ai_responses_gpt_6_2_sol,
      migration_note: "OpenAI suggests gpt-6.2-sol on the Responses API with reasoning.mode set to pro, a mode raif does not send."
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: []
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_2_pro,
    api_name: "gpt-5.2-pro",
    display_name: "OpenAI GPT-5.2 Pro",
    pricing: { input_per_million: 21.0, output_per_million: 168.0 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_4_pro,
    api_name: "gpt-5.4-pro",
    display_name: "OpenAI GPT-5.4 Pro",
    pricing: { input_per_million: 30.0, output_per_million: 180.0 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: false,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[medium high xhigh]
        }
      }
    }
  )

  p.model(
    key_base: :gpt_5_5_pro,
    api_name: "gpt-5.5-pro",
    display_name: "OpenAI GPT-5.5 Pro",
    pricing: { input_per_million: 30.0, output_per_million: 180.0 },
    lifecycle: {
      status: :active
    },
    endpoints: {
      responses: {
        capabilities: {
          temperature: false,
          encrypted_reasoning: true,
          structured_outputs: true,
          native_tool_use: true,
          streaming: true,
          batch_inference: true,
          images: true,
          pdfs: true,
          provider_managed_tools: [],
          # Per https://developers.openai.com/api/docs/models, checked 2026-12-18.
          reasoning_effort_levels: %i[medium high xhigh]
        }
      }
    }
  )
end
