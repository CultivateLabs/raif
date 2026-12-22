---
layout: default
title: Customization
nav_order: 7
description: "Customizing Raif for your application"
---

{% include table-of-contents.md %}

# Customizing Controllers

You can override Raif's controllers by creating your own that inherit from Raif's base controllers:

```ruby
class ConversationsController < Raif::ConversationsController
  # Your customizations here
end

class ConversationEntriesController < Raif::ConversationEntriesController
  # Your customizations here
end
```

Then update the configuration:
```ruby
Raif.configure do |config|
  config.conversations_controller = "ConversationsController"
  config.conversation_entries_controller = "ConversationEntriesController"
end
```

# Customizing Models

By default, Raif models inherit from `ApplicationRecord`. You can change this:

```ruby
Raif.configure do |config|
  config.model_superclass = "CustomRecord"
end
```

# Customizing Views

You can customize Raif's views by copying them to your application and modifying them. To copy the conversation-related views, run:

```bash
rails generate raif:views
```

This will copy all conversation and conversation entry views to your application in:
- `app/views/raif/conversations/`
- `app/views/raif/conversation_entries/`

These views will automatically override Raif's default views. You can customize them to match your application's look and feel while maintaining the same functionality.

To change only the indicator shown while a response is generating, override the `raif/shared/_loader` partial by adding `app/views/raif/shared/_loader.html.erb` to your application. You do not need to copy the conversation entry views for that. Raif renders the partial as it is, not through the sanitizer that message content goes through, so it can use SVG and `role`, `aria-*` and `data-*` attributes.

# Customizing System Prompts

If you don't want to override the system prompt entirely in your task/conversation subclasses, you can customize the intro portion of the system prompts for conversations and tasks:

```ruby
Raif.configure do |config|
  config.conversation_system_prompt_intro = "You are a helpful assistant who specializes in customer support."
  config.task_system_prompt_intro = "You are a helpful assistant who specializes in data analysis."

  # or with a lambda
  config.task_system_prompt_intro = ->(task) { "You are a helpful assistant who specializes in #{task.name}." }
  config.conversation_system_prompt_intro = ->(conversation) { "You are a helpful assistant talking to #{conversation.creator.email}. Today's date is #{Date.today.strftime('%B %d, %Y')}." }
end
```

# Authorizing Model Completions

You can register a lambda that is called at the start of `Raif::Llm#chat`, before the `Raif::ModelCompletion` record is created or any provider API call is made. It receives `llm:` (the `Raif::Llm` instance) and `source:` (the completion's source - typically a conversation entry, task, or agent). To veto the request, raise an exception - it propagates to the caller. Return values are ignored.

This is useful for enforcing per-account usage limits (e.g. a monthly inference spend budget):

```ruby
Raif.configure do |config|
  config.model_completion_authorizer = ->(llm:, source:) {
    account = source.account if source.respond_to?(:account)
    raise MyApp::UsageLimitExceededError if account && !account.within_llm_usage_limits?
  }
end
```

Notes:

- The authorizer runs before the `llm_api_requests_enabled` guard, so it applies even when API requests are disabled.
- Because agents call `Raif::Llm#chat` on every iteration, raising from the authorizer also stops in-progress agent runs.
- The veto propagates to the caller even through `Raif::Task.run`, which otherwise rescues `StandardError`: the task is marked `failed` and then the original exception is re-raised (rather than being logged and reported as an ordinary model failure), so callers can distinguish an intentional veto from a model error.
- Conversation responses run in a background job (`Raif::ConversationEntryJob`), so there is no host caller to receive a raise. A veto there surfaces as a failed `Raif::ConversationEntry` (marked `failed` and broadcast to the UI) rather than propagating.
- It does not apply to embedding generation or batch API submissions, which do not go through `Raif::Llm#chat`.


# Authorizing Tool Calls

You can register a lambda that is called immediately before every tool execution, whether the tool runs in a task, an agent, a conversation, or a tool job. It receives `invocation:`, the `Raif::ModelToolInvocation`, so it can check the tool (`invocation.tool`), the arguments (`invocation.tool_arguments`), and the source (`invocation.source`). To veto the call, raise an exception. Return values are ignored.

```ruby
Raif.configure do |config|
  config.model_tool_invocation_authorizer = ->(invocation:) {
    raise MyApp::ToolNotAllowedError unless MyApp::ToolPolicy.allowed?(invocation.tool, invocation.source)
  }
end
```

Notes:

- The authorizer runs at execution time, inside [`with_run_context`](durable_agent_runs#restoring-host-context), so it sees the state the tool would see.
- A veto fails an agent run by default and fails a conversation entry. See [Authorizing tool calls](durable_agent_runs#authorizing-tool-calls).
- Provider-managed tools are run by the provider and are not covered.

# Inference Cost Events

Each time a `Raif::ModelCompletion` reaches a terminal state (completed or failed), Raif creates a durable `Raif::InferenceCostEvent` - a slim record of the completion's token counts and costs. Cost events survive deletion of the completion row (and, later, its source), so cost reporting keeps working even after old completions are culled. This is enabled by default and can be disabled:

```ruby
Raif.configure do |config|
  config.inference_cost_events_enabled = false
end
```

You can attach host application context (e.g. account or workflow ids) to each event via a metadata resolver. It receives `model_completion:` and returns a hash that is merged into the event's `metadata` column:

```ruby
Raif.configure do |config|
  config.inference_cost_event_metadata = ->(model_completion:) {
    source = model_completion.source
    { account_id: source.account_id } if source.respond_to?(:account_id)
  }
end
```

Notes:

- Events are created for terminal completions only. Failed completions get events too (their cost columns are usually `NULL`, so cost sums are unaffected).
- A sync failure never fails the completion save. The error is reported via `Rails.error` and the idempotent `Raif::RepairInferenceCostEventsJob` is enqueued to self-heal.
- After upgrading, run `rails raif:backfill_inference_cost_events` to create events for existing completions. Raif's admin stats read from events, so they show partial history until the backfill completes.

# Prompt Caching

Anthropic and AWS Bedrock support prompt caching on supported Claude models. Raif does not enable prompt caching by default. To enable it on a per-class basis, use the `enable_anthropic_prompt_caching` and/or `enable_bedrock_prompt_caching` class directives on your `Raif::Task`, `Raif::Conversation`, or `Raif::Agent` subclasses:

```ruby
class Raif::Tasks::DocumentSummarization < Raif::Task
  enable_anthropic_prompt_caching
  enable_bedrock_prompt_caching

  # ...
end
```

When enabled, Raif will set `cache_control: { type: "ephemeral" }` on the Anthropic request and add a `cache_point` to the system prompt and last message on Bedrock requests. Cached vs. fresh input tokens are tracked on `Raif::ModelCompletion` (as `cache_read_input_tokens` and `cache_creation_input_tokens`) and cost estimates in the admin account for the provider's cached-token pricing.

# Temperature

Raif sends a temperature only when something sets one. It uses the first value that is set, in this order, for tasks, conversations, agents, and direct `chat` calls alike:

1. A per-call `temperature:` passed to `Raif::Llm#chat`.
2. A task's `llm_temperature`.
3. A custom model registration's `temperature:` (see [Adding LLM Models](#adding-llm-models)).
4. `Raif.config.default_llm_temperature`, which defaults to `nil` and can also be set with `ENV["RAIF_DEFAULT_LLM_TEMPERATURE"]`.

When none is set, the request leaves the field out and the provider applies its own default. A model whose registration says it does not accept a temperature never receives one.

```ruby
Raif.configure do |config|
  config.default_llm_temperature = 0.7 # every request that sets no temperature of its own
end

class Raif::Tasks::DocumentSummarization < Raif::ApplicationTask
  llm_temperature 0.2 # this task only
end

class Raif::Tasks::FreeformDraft < Raif::Tasks::DocumentSummarization
  llm_temperature nil # clears the inherited 0.2, so the steps after it apply
end

Raif.llm(:anthropic_claude_4_6_sonnet).chat(message: "Hello", temperature: 0.0) # this call only
```

# Long Decode

Gemini 4 and Gemini Helium models on Google's API (`google_gemini_4_neon`, `google_gemini_4_hydrogen`, `google_gemini_4_carbon`, `google_gemini_helium`) produce a long response in hops. A hop holds up to 65,536 output tokens when streamed, and 32,768 for a non-streaming request to Carbon. A hop that ends with the finish reason `CONTINUATION` returns a continuation token, and sending the same request again with that token continues the response.

Raif continues the response only when the caller opts in, either with `long_decode: true` on `Raif::Llm#chat` or with `llm_long_decode true` on a task:

```ruby
class Raif::Tasks::LongReport < Raif::ApplicationTask
  llm_max_completion_tokens 200_000
  llm_long_decode true
end

llm = Raif.llm(:google_gemini_4_carbon)
llm.chat(message: "Write the full report", max_completion_tokens: 200_000, long_decode: true) do |model_completion, delta, sse_event|
  print delta
end
```

With long decode on, Raif sends the request again with each hop's token until a hop ends any other way, and records the whole response on one `Raif::ModelCompletion`:

- `max_completion_tokens` is the total across all hops, thinking tokens included. A non-streaming request to Carbon is not lowered to 32,768.
- Every hop is billed, and each later hop bills the original prompt plus all earlier output as input. The completion's token counts and cost include every billed hop, including a hop that a retry replaced. `Raif::ModelCompletion#long_decode_hops` records how many hops the response holds.
- A retry resumes from the last hop that ended in `CONTINUATION` rather than starting over.
- Citations are collected from every hop, streamed or not.
- Raise `request_read_timeout` before using long decode. Its default leaves Net::HTTP's 60-second read timeout, and a hop can send nothing for longer than that. A non-streaming hop returns nothing until it ends, which can take many minutes. A streamed hop can be slow to start too: in a test on 2026-12-02, Gemini 4 Carbon's second streamed hop sent its first byte after 212 seconds. Streaming is still recommended, because a streamed hop sends text as it goes once it starts.
- Without `max_completion_tokens`, the model's default applies (65,536 for these models). A streamed request reaches it in one hop, so set a higher limit for long decode to continue past it. A non-streaming request to Carbon continues at the default, because its hops hold 32,768.

Without the opt-in, a request gets one hop, as before: a response cut off at the hop size ends with `MAX_TOKENS` or `CONTINUATION`, and Raif treats both as truncated. Other models and Gemini 4 through OpenRouter ignore the setting and log a warning once per model. Batch requests ignore it.

# Adding LLM Models

You can easily add new LLM models to Raif. The first argument is the [provider adapter class](https://github.com/CultivateLabs/raif/tree/main/app/models/raif/llms){:target="_blank"} to use and the second argument is a hash defining the specifics of the model:

```ruby
# Register the model in Raif's LLM registry
Raif.register_llm(Raif::Llms::OpenRouter, {
  key: :open_router_gemini_flash_1_5_8b, # a unique key for the model
  api_name: "google/gemini-flash-1.5-8b", # name of the model to be used in API calls - needs to match the provider's API name
  input_token_cost: 0.038 / 1_000_000, # the cost per input token
  output_token_cost: 0.15 / 1_000_000, # the cost per output token
  model_provider_settings: { supports_temperature: false }, # per-model overrides of provider-level defaults, e.g. models that reject the temperature param
  supported_provider_managed_tools: [Raif::ModelTools::ProviderManaged::WebSearch] # provider-hosted tools this model supports, if any
})

# Then use the model
llm = Raif.llm(:open_router_gemini_flash_1_5_8b)
llm.chat(message: "Hello, world!")

# Or set it as the default LLM model in your initializer
Raif.configure do |config|
  config.default_llm_model_key = "open_router_gemini_flash_1_5_8b"
end
```

Contributing a model to Raif itself is different: the models that ship with Raif are not registered by hand. They are defined in `lib/raif/model_manifest/definitions/*.rb` (one file per provider, a constrained declarative Ruby DSL recording each model's pricing, capabilities, and lifecycle status) and Raif builds its registry from those files at boot. Editing a definition is the whole change; `spec/lib/raif/model_manifest_validity_spec.rb` checks it is coherent and `bin/smoke <key> --record` records live evidence for its capability claims.

Tool-choice support can vary independently of native tool use. Manifest capabilities `forced_tool_choice` (select a specific tool) and `required_tool_choice` (require any tool) default to the entry's `native_tool_use` value when omitted. Set either to `false` for a model that only supports automatic selection. The registry translates these declarations into `model_provider_settings[:supports_forced_tool_choice]` and `[:supports_required_tool_choice]`; custom registrations can set those settings directly, and otherwise retain support when native tool use is enabled.

The manifest capability `encrypted_reasoning` becomes `model_provider_settings[:supports_encrypted_reasoning]`. A custom registration of an OpenAI Responses reasoning model can pass `supports_encrypted_reasoning: true`. The setting defaults to `false`. Only `Raif::Agents::NativeToolCallingAgent` uses it, to replay the model's encrypted reasoning between tool-calling steps.

The manifest capability `strict_structured_outputs` becomes `model_provider_settings[:supports_strict_structured_outputs]`. When it is set, `Raif::Llms::Bedrock` sends `additional_model_request_fields: { text: { format: { strict: true } } }` with a native structured output request, which the Bedrock model cards for OpenAI GPT models call for. A custom registration of one of those models on `Raif::Llms::Bedrock` can pass `supports_strict_structured_outputs: true`. The setting defaults to `false`, and no other adapter reads it.

The manifest capability `long_decode` becomes `model_provider_settings[:supports_long_decode]`. Only `Raif::Llms::Google` reads it, to continue a Gemini 4 or Gemini Helium response across hops when a caller opts in (see [Long decode](#long-decode)). The setting defaults to `false`.

Use `llm.supports_forced_tool_choice?` and `llm.supports_required_tool_choice?` to inspect these settings. Agents also consult `supports_faithful_required_tool_choice?(tools)` for provider restrictions tied to the available tool types. Unsupported explicit choices raise `Raif::Errors::UnsupportedFeatureError` before a request is sent. Agents use automatic selection when neither constraint is supported and still validate that the expected tool was called.

Some Batch APIs accept fewer output tokens than the synchronous endpoint for the same model. A manifest entry declares this with `batch_max_completion_tokens:`, and custom registrations can pass `batch_max_completion_tokens:` to `Raif.register_llm`. When a completion is built for a batch, Raif lowers its `max_completion_tokens` to that cap, whether the value came from the caller or from the model default. Synchronous and streaming completions are not affected by this cap.

Some models also stop a non-streaming response sooner than a streamed one. A manifest entry declares this with `non_streaming_max_completion_tokens:`, and custom registrations can pass `non_streaming_max_completion_tokens:` to `Raif.register_llm`. When `Raif::Llm#chat` sends a request without streaming, including when streaming falls back because the model key is in `Raif.config.streaming_unsupported_model_keys`, Raif lowers `max_completion_tokens` to that cap, whether the value came from the caller or from the model default, and the completion records the lowered value. Streamed requests keep the full `max_completion_tokens`. Batch completions use `batch_max_completion_tokens` instead.

---

**Read next:** [Testing](testing)