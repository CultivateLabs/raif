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

## Streaming Chunk Size Configuration

Raif calls the block each time at least 25 characters have accumulated from the streaming response. To call it more or less often, set `streaming_update_chunk_size_threshold` in your initializer:

```ruby
Raif.configure do |config|
  config.streaming_update_chunk_size_threshold = 50 # default is 25
end
```

## When the Model Completion Is Saved {#streaming-database-writes}

The `model_completion` passed to the block holds the full response so far. The `Raif::ModelCompletion` row in the database is written less often, because each write saves the whole response so far. While the response streams, Raif writes the row only when both of these hold:

- At least `streaming_update_save_interval` seconds have passed since the last write (default `1.0`).
- The response text has grown by `streaming_update_save_growth_ratio` since the last write (default `0.5`, which is 50%).

At the defaults, the response text written during one stream adds up to no more than about 4 times the length of the final text. Each write also rewrites the rest of the row, including any reasoning the provider returns with the text. When the stream ends, including when it fails, Raif writes the final state. A response with no text, such as one with only tool calls, is written only when the stream ends.

Code that reloads the completion from the database while it streams sees the text as of the last write. At the defaults, that text can be a third shorter than the text streamed so far, or shorter still until the interval has passed. To keep the saved row closer to the stream, lower the ratio. Each write saves the whole response, so a lower ratio writes more data:

```ruby
Raif.configure do |config|
  # Write on the interval alone, about once a second.
  config.streaming_update_save_growth_ratio = 0 # default is 0.5

  # With both set to 0, the row is written each time the block is called.
  config.streaming_update_save_interval = 0 # default is 1.0
end
```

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