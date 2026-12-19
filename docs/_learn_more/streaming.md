---
layout: default
title: Streaming Responses
nav_order: 3
description: "Streaming responses from the LLM"
---

# Streaming Responses

You can enable streaming for any chat call by passing a block to the `chat` method. When streaming is enabled, the block will be called with partial responses as they're received from the LLM. 

Streaming is enabled by default in [conversations](../key_raif_concepts/conversations).

```ruby
llm = Raif.llm(:open_ai_responses_gpt_6_1_terra)
model_completion = llm.chat(message: "Tell me a story") do |model_completion, delta, sse_event|
  # This block is called multiple times as the response streams in.
  # You could broadcast these updates via Turbo Streams, WebSockets, etc.
  Turbo::StreamsChannel.broadcast_replace_to(
    :my_channel,
    target: "chat-response",
    partial: "my_partial_displaying_chat_response",
    locals: { model_completion: model_completion, delta: delta, sse_event: sse_event }
  )
end

# The final complete response is available in the model_completion
puts model_completion.raw_response
```

## Streaming from Tasks

`Raif::Task` subclasses also support streaming. Pass a block to `.run` and it will be called with the same `|model_completion, delta, sse_event|` arguments:

```ruby
Raif::Tasks::DocumentSummarization.run(document: document, creator: current_user) do |model_completion, delta, sse_event|
  Turbo::StreamsChannel.broadcast_replace_to(
    :my_channel,
    target: "task-response",
    partial: "my_partial_displaying_task_response",
    locals: { model_completion: model_completion, delta: delta, sse_event: sse_event }
  )
end
```

The task's `raw_response` is kept in sync on each streaming update, so you can render it directly from the task record.

## Streaming Chunk Size and Database Write Configuration

By default, Raif will call the streaming block and update the in-memory `Raif::ModelCompletion` after 25 characters have been accumulated from the streaming response. If you want this to happen more or less frequently, you can change the `streaming_update_chunk_size_threshold` configuration option in your initializer:

```ruby
Raif.configure do |config|
  # Control how often the streaming block is called and the in-memory model completion is updated.
  # Lower values = more frequent block calls and in-memory updates.
  # Higher values = less frequent block calls and in-memory updates.
  config.streaming_update_chunk_size_threshold = 50 # default is 25
end
```

Database writes have their own throttling and are not controlled by the chunk threshold alone. Raif persists the `Raif::ModelCompletion` mid-stream only after both the time floor (`streaming_update_save_interval`, default 1.0 second) has elapsed since the last save and the response has grown by at least 50% since the last save. The time floor limits how often a burst writes, while the growth requirement keeps the total bytes written close to linear in the response length instead of rewriting the full response on every interval. Terminal events — blank data/`[DONE]`, a finish reason, stream end, refusals, and errors — always persist the complete final state.

```ruby
Raif.configure do |config|
  # Minimum seconds between mid-stream database writes of the ModelCompletion.
  # Defaults to 1.0.
  config.streaming_update_save_interval = 1.0
end
```

Because mid-stream saves are throttled, a reader that reloads the `Raif::ModelCompletion` from the database mid-stream may see text up to one save interval old, and longer when the response has not yet grown by the required proportion since the last save. Use the `model_completion` passed to your streaming block when you need the latest text without re-querying.

## Unreliable Streaming Endpoints {#streaming-unsupported-model-keys}

Some provider + model combinations have streaming endpoints that are known to be unreliable — for example, Bedrock's Converse streaming API delivers corrupted/truncated `tool_use` deltas for the `openai.gpt-oss-*` models (the streamed chunks do not reconstruct to valid JSON even when the non-streaming path returns a well-formed tool call for the same prompt).

Raif maintains a list of model keys whose streaming path should be treated as broken via the `streaming_unsupported_model_keys` configuration option. When a caller passes a block to `Raif::Llm#chat` for a model key matching the list, Raif transparently falls back to the non-streaming path (the block is never invoked, and `ModelCompletion#stream_response` is `false` on the resulting record). This sidesteps provider streaming bugs without requiring callers to special-case them.

Each entry in the list may be a `String`, `Symbol`, or `Regexp` matched against the Raif model key:

```ruby
Raif.configure do |config|
  # Default — fences off both Bedrock gpt-oss-120b and gpt-oss-20b.
  config.streaming_unsupported_model_keys = [/\Abedrock_gpt_oss_/]

  # Add an individual model:
  config.streaming_unsupported_model_keys += [:some_other_broken_model]

  # Or disable the workaround entirely:
  config.streaming_unsupported_model_keys = []
end
```

### Diagnosing streaming issues

`bin/smoke` is shipped with Raif for investigating suspected streaming problems with a given model, checking it against the streaming capabilities claimed for it in `lib/raif/model_manifest/definitions/*.rb`:

- `bin/smoke bedrock_gpt_oss_120b --only streaming` runs the same prompt through the model in both streaming and non-streaming modes and reports whether the streamed response came through with deltas. Temporarily clears `streaming_unsupported_model_keys` so the streaming path is always exercised.
- `bin/smoke bedrock_gpt_oss_120b --only streaming_tool_calls --iterations 5` runs a tool-call prompt through the model in both streaming and non-streaming modes across multiple iterations and reports per-iteration failures, useful for the intermittent tool_use corruption described above.

Run `bin/smoke` with no arguments to print usage details.

---

**Read next:** [Task Batching](task_batching)