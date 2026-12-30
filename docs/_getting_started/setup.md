---
layout: default
title: Setup
nav_order: 2
description: "Setup Raif in your Rails application"
---

{% include table-of-contents.md %}

# Initial Setup

Add Raif to your application's Gemfile:

```ruby
gem "raif"
```

And then execute:
```bash
bundle install
```

Run the install generator:
```bash
rails generate raif:install
```

This will:
- Create a configuration file at `config/initializers/raif.rb`
- Copy Raif's database migrations to your application
- Mount Raif's engine at `/raif` in your application's `config/routes.rb` file

Next, run the migrations. Raif is compatible with both PostgreSQL and MySQL databases.
```bash
rails db:migrate
```

# Configuring LLM Providers & API Keys

You **must configure at least one API key** for an LLM provider ([OpenAI](#openai), [Anthropic](#anthropic), [AWS Bedrock](#aws-bedrock), [OpenRouter](#openrouter), [Google AI](#google-ai), [xAI](#xai), [Mistral](#mistral)). 

By default, the initializer will load them from environment variables (e.g. `ENV["OPENAI_API_KEY"]`, `ENV["ANTHROPIC_API_KEY"]`, `ENV["OPEN_ROUTER_API_KEY"]`, `ENV["GOOGLE_AI_API_KEY"]`, `ENV["XAI_API_KEY"]`, `ENV["MISTRAL_API_KEY"]`). Alternatively, you can set them directly in `config/initializers/raif.rb`.

## OpenAI

### OpenAI Responses API

Use this adapter to utilize OpenAI's newer [Responses API](https://platform.openai.com/docs/api-reference/responses){:target="_blank"}, which supports [provider-managed tools](../key_raif_concepts/model_tools#provider-managed-tools), including web search, code execution, and image generation.

Note: OpenAI's [GPT-OSS models](https://openai.com/index/introducing-gpt-oss/){:target="_blank"} are not supported by OpenAI's API, but are available via [OpenRouter](#openrouter).

Raif sends `store: false` on every Responses API request, so OpenAI does not keep the response object. See [Provider Data Retention](../learn_more/provider_data_retention) for what that does and does not cover.

```ruby
Raif.configure do |config|
  config.open_ai_models_enabled = true
  config.open_ai_api_key = ENV["OPENAI_API_KEY"]
  config.default_llm_model_key = "open_ai_responses_gpt_6_1_terra"
end
```

The OpenAI models Raif ships, with their pricing and capabilities, are defined in [`open_ai.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/open_ai.rb). Responses API keys use the `open_ai_responses_` prefix. `Raif.available_llm_keys` lists what your app has registered.

### OpenAI Completions API

This adapter utilizes OpenAI's legacy [Completions API](https://platform.openai.com/docs/api-reference/chat){:target="_blank"}. This API does not support [provider-managed tools](../key_raif_concepts/model_tools#provider-managed-tools) like web search, code execution, and image generation. To utilize those, use the newer [Responses API](#openai-responses-api) instead.

```ruby
Raif.configure do |config|
  config.open_ai_models_enabled = true
  config.open_ai_api_key = ENV["OPENAI_API_KEY"]
  config.default_llm_model_key = "open_ai_gpt_6_1_terra"
end
```

Completions API keys use the `open_ai_` prefix and are defined in the same [`open_ai.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/open_ai.rb). Some models accept fewer [reasoning effort](../learn_more/reasoning_effort#supported-models) levels through this API than through the Responses API.

## Anthropic

The Anthropic adapter provides access to [provider-managed tools](../key_raif_concepts/model_tools#provider-managed-tools) for web search and code execution.

```ruby
Raif.configure do |config|
  config.anthropic_models_enabled = true
  config.anthropic_api_key = ENV["ANTHROPIC_API_KEY"]
  config.default_llm_model_key = "anthropic_claude_5_sonnet"
end
```

The Anthropic models Raif ships, with their pricing and capabilities, are defined in [`anthropic.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/anthropic.rb). `Raif.available_llm_keys` lists what your app has registered.

## AWS Bedrock

Note: Raif utilizes the [AWS Bedrock gem](https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/BedrockRuntime/Client.html){:target="_blank"} and AWS credentials should be configured via the AWS SDK (environment variables, IAM role, etc.)

```ruby
Raif.configure do |config|
  config.bedrock_models_enabled = true
  config.aws_bedrock_region = "us-east-1"
  config.default_llm_model_key = "bedrock_claude_5_sonnet"
end
```

The Bedrock models Raif ships are defined in [`bedrock.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/bedrock.rb).

Claude Fable 5 and Fable 5.1 on Bedrock (`bedrock_claude_5_fable`, `bedrock_claude_5_1_fable`) require the AWS account or Bedrock project to use the `aws_review` [data retention mode](https://docs.aws.amazon.com/bedrock/latest/userguide/data-retention.html). With the default mode every request fails with a `ValidationException` reading "data retention mode 'default' is not available for this model". This is an account-level setting (`bedrock:PutAccountDataRetention`); no request parameter changes it. Until the setting allows them, `bin/smoke` reports these models as SKIP rather than FAIL.

### Bedrock Mantle

`bedrock_grok_4_3` and `bedrock_grok_4_6` use the OpenAI-compatible Chat Completions API on Bedrock Mantle. They use the same AWS SDK credential chain and `aws_bedrock_region` setting as the Converse adapter:

```ruby
Raif.configure do |config|
  config.bedrock_models_enabled = true
  config.aws_bedrock_region = "us-west-2"
  config.default_llm_model_key = "bedrock_grok_4_6"
end
```

Requests are signed with AWS SigV4 using credentials from the AWS SDK, including environment variables, profiles, and IAM roles. No separate Mantle API key is needed. The IAM identity needs Mantle inference permissions in addition to Converse permissions; see the [Mantle API documentation](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions-mantle.html) for the required IAM actions.

The Mantle base URL is derived from `aws_bedrock_region` when read. An explicit `config.bedrock_mantle_base_url` overrides it; setting that override to `nil` restores the derived URL. The signing region remains `aws_bedrock_region`, so any endpoint override must match that region.

Grok 4.6's documented Mantle region is `us-west-2`; configure that region explicitly, or use `AWS_REGION=us-west-2` with `bin/smoke`. The default `aws_bedrock_region` is `us-east-1`, which does not serve Grok 4.6: with the default region the model still registers and appears in model lists, and every request to it fails with a client error from the Mantle endpoint. Mantle uses regional model IDs without the Converse inference-profile prefix. This adapter supports streaming, function tools, images, and native JSON schemas. It does not implement batch inference, PDFs, or provider-managed tools. See the [AWS Grok 4.6 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-xai-grok-4-6.html) and [Mantle API documentation](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions-mantle.html).

DeepSeek V3.1 (`bedrock_deepseek_v3_1`) has the same region trap on the Converse adapter. AWS offers `deepseek.v3-v1:0` in `us-west-2` and `us-east-2` but not in `us-east-1`, the default `aws_bedrock_region`. With the default region the model still registers and appears in model lists, and every request to it fails with `ValidationException: The provided model identifier is invalid`. Set `config.aws_bedrock_region` to `us-west-2` or `us-east-2`, or use `AWS_REGION=us-west-2` with `bin/smoke`. See the [AWS DeepSeek-V3.1 model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-deepseek-deepseek-v3-1.html).

## OpenRouter
[OpenRouter](https://openrouter.ai/){:target="_blank"} is a unified API that provides access to multiple AI models from different providers including Anthropic, Meta, Google, and more.

See [Adding LLM Models](../learn_more/customization#adding-llm-models) for more information on adding new OpenRouter models to your application.

Raif sends `provider: { data_collection: "deny" }` on every OpenRouter request, so routing avoids providers that train on prompts. See [Provider Data Retention](../learn_more/provider_data_retention) for that setting and for zero data retention routing.

```ruby
Raif.configure do |config|
  config.open_router_models_enabled = true
  config.open_router_api_key = ENV["OPEN_ROUTER_API_KEY"]
  config.open_router_app_name = "Your App Name" # Optional
  config.open_router_site_url = "https://yourdomain.com" # Optional
  config.default_llm_model_key = "open_router_claude_5_sonnet"
end
```

The OpenRouter models Raif ships are defined in [`open_router.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/open_router.rb).

## Google AI

The Google AI adapter provides access to Google's Gemini models with support for [provider-managed tools](../key_raif_concepts/model_tools#provider-managed-tools) for web search and code execution.

When `tool_choice: :required` is used, Google can provider-enforce it only for developer-managed function tools. Requests that include Google provider-managed tools fall back to runtime validation and emit a warning.

```ruby
Raif.configure do |config|
  config.google_models_enabled = true
  config.google_api_key = ENV["GOOGLE_AI_API_KEY"].presence || ENV["GOOGLE_API_KEY"]
  config.default_llm_model_key = "google_gemini_3_5_flash_lite"
end
```

The Google AI models Raif ships are defined in [`google.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/google.rb).

Google embedding models use the same API key, but remain opt-in. See [Embedding Models](../learn_more/embedding_models) to enable `config.google_embedding_models_enabled`.

## xAI

The xAI adapter provides access to [Grok models](https://docs.x.ai/docs/models){:target="_blank"} via xAI's chat completions API, with support for streaming, developer-managed tools, and [batch inference](../learn_more/task_batching).

```ruby
Raif.configure do |config|
  config.x_ai_models_enabled = true
  config.x_ai_api_key = ENV["XAI_API_KEY"].presence || ENV["X_AI_API_KEY"]
  config.default_llm_model_key = "x_ai_grok_4_3"
end
```

The xAI models Raif ships are defined in [`x_ai.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/x_ai.rb).

## Mistral

The Mistral adapter calls Mistral's own API through its [Conversations API](https://docs.mistral.ai/api/endpoint/beta/conversations){:target="_blank"} (`POST /v1/conversations`). Mistral lists that API as beta. Setting `MISTRAL_API_KEY` enables it. If Mistral is your only provider, also set `default_llm_model_key` (or `RAIF_DEFAULT_LLM_MODEL_KEY`) to a Mistral key, as in the example.

```ruby
Raif.configure do |config|
  config.mistral_models_enabled = true
  config.mistral_api_key = ENV["MISTRAL_API_KEY"]
  config.default_llm_model_key = "mistral_large_4"
end
```

The adapter supports streaming, developer-managed tools, JSON responses with a schema, image inputs, PDF inputs given as file content, [reasoning effort](../learn_more/reasoning_effort), [batch inference](../learn_more/task_batching) at half price, and [web search](../key_raif_concepts/model_tools#provider-managed-tools) on `mistral_large_4` and `mistral_small_4`; Mistral rejects web search for the Ministral models. Files given by URL raise `Raif::Errors::UnsupportedFeatureError`.

Mistral's API differs from the other providers in ways that change what Raif records:

- **Tool choice.** Mistral accepts only `auto`, `none` and `required`, so its models declare no forced tool choice and `supports_forced_tool_choice?` is false. An agent that names a tool through `required_tool_for_iteration` sends `required` and checks that the reply calls that tool. A specific tool class as `tool_choice`, whether passed to `chat` or returned from an agent's own `tool_choice_for_iteration`, raises `Raif::Errors::UnsupportedFeatureError`. Mistral rejects `required` alongside web search, so Raif then leaves `tool_choice` out and logs a warning. An agent still checks the reply for a tool call; a direct `chat` call does not, so check the completion's tool calls yourself. Mistral has no setting for parallel tool calls.
- **Truncation.** Mistral reports no finish reason. Raif records a response as `length` (truncated) when its completion tokens reach `max_completion_tokens`, and as `completed` otherwise.
- **Web search tokens.** Mistral bills the search results it reads into the model (`connector_tokens`) as input tokens, so Raif adds them to `prompt_tokens`. Mistral also charges a fee per search call, which Raif does not record in `total_cost`.
- **Citations.** Mistral returns search results but no citations of its own. `citations` lists the search results the answer links to, as a markdown link or a bare URL, in the order it links them. An answer that contains no search-result URL has no citations; a JSON answer has one only when a value holds such a URL. `web_search_source_urls` lists every page a search returned, cited or not.
- **Timeouts.** A request that searches can return nothing for longer than Net::HTTP's 60-second read timeout. Raise `request_read_timeout` before using web search without streaming.

Every request sends `store: false`, so Mistral is never asked to keep the conversation. Raif sends the conversation's messages with each request, within the [history limit](../key_raif_concepts/conversations#limiting-conversation-history) you set.

`mistral_base_url` defaults to `https://api.mistral.ai/v1`.

Mistral's API reaches only the models your Mistral plan includes. A model outside your plan fails with a 403 (forbidden) client error. Mistral models are also available through [OpenRouter](#openrouter) under `open_router_mistral_*` keys.

The Mistral models Raif ships are defined in [`mistral.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/mistral.rb).

## Embedding Models

Raif also supports generating vector embeddings. See [Embedding Models](../learn_more/embedding_models) for configuration details and usage. The embedding models Raif ships are defined in [`embeddings.rb`](https://github.com/CultivateLabs/raif/blob/main/lib/raif/model_manifest/definitions/embeddings.rb). `Raif.available_embedding_model_keys` lists what your app has registered.

---

**Read next:** [Chatting with the LLM](chatting_with_the_llm)
