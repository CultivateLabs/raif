---
layout: default
title: Task Batching
nav_order: 3.5
description: "Submit many tasks through a provider Batch API in exchange for a per-token discount"
---

{% include table-of-contents.md %}

# Task Batching

Anthropic, OpenAI, Google, and xAI expose a Batch API: you submit a JSONL of requests, the provider processes them asynchronously (typically minutes, with a 24-hour ceiling), and you fetch results in one go in exchange for a discount on the per-token rate (50% for most providers, 20% for xAI). Raif wraps them behind a single `Raif::ModelCompletionBatch` primitive so your task code doesn't have to care which provider it's talking to.

## Provider support

| Provider     | Batch support | Discount |
|--------------|---------------|----------|
| Anthropic    | Yes (Messages Batches API) | 50% |
| OpenAI       | Yes (Batch API, Completions and Responses) | 50% |
| Google       | Yes (Gemini Batch API) | 50% |
| xAI          | Yes (Batch API) | 20% |
| Bedrock      | No | – |
| OpenRouter   | No | – |
| Mistral      | No | – |

Batch support can also vary per model within a provider. xAI batches can take about an hour to finish.

Guard with `Raif.llm(model_key).supports_batch_inference?` if you need to fall back to `Raif::Task.run` for non-batch-capable providers.

# Producing a batch

Three steps: ask the LLM for a batch, build your tasks, attach them.

```ruby
llm = Raif.llm(:anthropic_claude_4_6_sonnet)

batch = llm.create_batch(
  completion_handler_class_name: "MyApp::DocumentSummaryBatchHandler",
  metadata: {
    "campaign_id" => campaign.id,
    "requested_by_user_id" => current_user.id
  }
)

documents.each do |document|
  task = Raif::Tasks::DocumentSummarization.new(
    creator: current_user,
    document: document
  )
  batch.add_task(task, batch_custom_id: "doc_#{document.id}")
end

batch.submit!
```

`batch.add_task(task, batch_custom_id: ...)` saves the task if it isn't already and routes it through `Raif::Task#prepare_for_batch!` to build the pending `Raif::ModelCompletion` attached to the batch. No LLM request is made until `batch.submit!`.

The tasks above have no `llm_model_key`, so each takes the batch's (`anthropic_claude_4_6_sonnet`), not `Raif.config.default_llm_model_key`. A task class that [overrides `default_llm_model_key`](../key_raif_concepts/tasks#overriding-the-llm-model) keeps its own model. A task whose `llm_model_key` differs from the batch's raises `ArgumentError`, because its completion would be built for one model and submitted through another. If attaching a task raises, nothing it saved is kept, so no task is left without a completion. Inside a transaction of your own, retry with a new task object rather than the one that failed.

A few details worth knowing:

- **`batch_custom_id`** must be unique within a single batch. It's the identifier the provider echoes back on each per-entry result so Raif can match it to the right child completion. Raif enforces a unique partial index on `(raif_model_completion_batch_id, batch_custom_id)`. Defaults to `"raif_task_<task.id>"` if you don't pass one explicitly – pass your own when the task ID alone isn't meaningful for debugging.
- **`metadata`** is a `json` column. Use it to carry whatever context your completion handler needs to resolve domain records (account, workflow, campaign, etc.). It is not sent to the provider.
- **`completion_handler_class_name`** is the class that runs once the batch reaches a terminal state. See [Consuming a batch](#consuming-a-batch).

Call `batch.submit!` outside a database transaction. Raif commits a submission key before contacting the provider. A concurrent submitter that finds the attempt in flight returns the batch without sending another create request. Once the provider ID is saved, a further `submit!` raises `Raif::Errors::InvalidBatchError`.

Check `batch.submission_unresolved?` after `submit!`. A return from this method can mean Raif is waiting for confirmation. When handling an exception, reload the batch before deciding whether to retry. The same rules apply to `llm.submit_batch!(batch)`, which leaves polling to you.

| State | What to do |
| --- | --- |
| `provider_batch_id` present | Follow the existing batch. By default `submit!` starts polling. If your job stopped before it could start polling, call `batch.enqueue_first_poll!` on the non-terminal batch. |
| `pending` after a local error or a definite rejection such as HTTP 429 | Handle the exception. Fix the request or wait as appropriate before submitting again. |
| `submitting` or `submission_unknown` | Keep the tasks pending. Avoid a replacement batch or synchronous fallback. Both can duplicate billable work. |

## One-call shortcut

If you don't need a separate handle on the task before attaching it, `Raif::Task.build_for_batch` collapses construction + save + attachment into a single call:

```ruby
documents.each do |document|
  Raif::Tasks::DocumentSummarization.build_for_batch(
    batch: batch,
    batch_custom_id: "doc_#{document.id}",
    creator: current_user,
    document: document
  )
end
```

Equivalent to the `new` + `add_task` pair above; reach for it when the loop body is the entire task lifecycle.

## Reconciling a submission {#reconciling-a-submission}

`Raif::ModelCompletionBatch.submission_unresolved` lists both unresolved states. A worker that stops during submission leaves `submitting` behind. A timeout, connection loss, server error or missing batch ID leaves `submission_unknown`. Raif keeps the original work in both cases and skips polling and expiry until acceptance is confirmed.

1. Check that the submitting worker has stopped. Save `key = batch.submission_key` for the attempt you are investigating. In the admin batch details, **Provider response** includes this local key and the submission time. Look for `input_file_id` on file uploads or `reported_batch_id` if saving an accepted response failed.
2. Verify the outcome with the provider. The local key guards against applying a decision to a later attempt. It does not guarantee that the provider can look up or deduplicate a request. An elapsed timeout or an empty search alone cannot prove rejection.
3. For confirmed acceptance, call `batch.confirm_submission!(submission_key: key, provider_batch_id: verified_id)`. Use the bare ID, without Google's `batches/` prefix. This starts polling unless you pass `enqueue_poll: false`.
4. For confirmed nonacceptance, call `batch.confirm_nonacceptance!(submission_key: key)`. The batch returns to `pending`. You can retry or use your fallback. If the outcome remains uncertain, leave it unresolved.

Both confirmation methods raise `Raif::Errors::InvalidBatchError` if the key differs or the attempt is already resolved. Raif retries transient errors on status and result reads. It sends each batch create request once, even when you configure extra retries.

# The polling lifecycle

When the create response already reports a terminal state, Raif queues the job immediately to finalize the batch. Other confirmed submissions follow the polling schedule.

1. `Raif::PollModelCompletionBatchJob` is enqueued with a delay from `Raif.config.model_completion_batch_poll_schedule` (default: `[1m, 2m, 5m, 10m, 30m]`, repeating the last entry).
2. Each poll calls `batch.fetch_status!`. Transient provider errors (the classes in `Raif.config.llm_request_retriable_exceptions`) cause the chain to self-reschedule rather than fail the job.
3. When the batch hits a terminal status:
   - **`ended`** (success): `batch.fetch_results!` streams the per-entry payload back from the provider. Each child completion is updated in place via `apply_batch_result` (token usage, costs, raw response, completed/failed transition).
   - **`canceled` / `expired` / `failed`**: every still-pending child is force-failed with the batch status as the reason. No per-entry fetch happens.
4. `batch.dispatch_completion_handler!` runs your handler.

If a batch outlives `Raif.config.model_completion_batch_max_age` (default 26 hours) without resolving, it's expired: raif issues a best-effort provider-side cancel via `batch.cancel!` and then force-fails the batch locally so any waiting workflow can advance. If the cancel call fails (network, 5xx, etc.), the local force-fail still happens — the provider-side batch may continue running and be billed, but raif logs and moves on.

The self-rescheduling poll chain can be lost if a scheduled job is evicted (queue backend restart, deploy that drains the queue, ActiveJob retries exhausted). Raif provides two safety sweeps that host apps should schedule together:

1. `Raif::ResumeStalledModelCompletionBatchPollsJob` (run every ~5 minutes) finds non-terminal batches whose `next_poll_at` is more than 5 minutes in the past (a `POLL_GRACE` window that keeps the sweep from racing a normally-firing poll) and re-enqueues `Raif::PollModelCompletionBatchJob` for each. The next poll calls `fetch_status!`, so if the provider has already finished the batch, results are reclaimed instead of being thrown away.
2. `Raif::ExpireStuckModelCompletionBatchesJob` (run hourly) force-fails non-terminal batches whose `submitted_at` is older than `model_completion_batch_max_age` through the expiry path described above.

**Schedule both in your host app's cron.** The resume sweep recovers happy-path batches whose chain dropped; the expire sweep cleans up batches the provider can't or won't finalize.

```yaml
# config/schedule.yml (sidekiq-cron example)
resume_stalled_model_completion_batch_polls:
  cron: "*/5 * * * *"
  class: "Raif::ResumeStalledModelCompletionBatchPollsJob"
  queue: "default"

expire_stuck_model_completion_batches:
  cron: "every hour"
  class: "Raif::ExpireStuckModelCompletionBatchesJob"
  queue: "default"
```

# Consuming a batch

Subclass `Raif::TaskBatchCompletionHandler` and register one or more lifecycle blocks. Inside any block, `batch` and `tasks` are exposed as readers, plus any helper methods you define on the subclass.

Three macros are available:

- `on_batch_success` fires only when `batch.successful?` (status is `"ended"`). Tasks have been hydrated with real provider results — `parsed_response` populated, tool invocations processed. This is where you aggregate.
- `on_batch_failure` fires only when the batch reached a non-success terminal status (`canceled` / `expired` / `failed`). The per-entry fetch was skipped, so tasks are all in `failed` state with no useful `parsed_response` — the meaningful state is on the batch itself: `batch.failure_reason`, `batch.failure_error`, `batch.status`, `batch.metadata`.
- `on_batch_completion` fires for every terminal status. Use it for unconditional logging or as a one-block catchall when you don't need to branch on outcome.

When all three are registered, `on_batch_completion` fires first, then exactly one of `on_batch_success` / `on_batch_failure`.

```ruby
class MyApp::DocumentSummaryBatchHandler < Raif::TaskBatchCompletionHandler
  on_batch_success do
    campaign = Campaign.find_by(id: batch.metadata["campaign_id"])
    next unless campaign

    tasks.select(&:completed?).each do |task|
      campaign.summaries.create!(
        document_id: task.run_with["document"].id,
        text: task.parsed_response["summary"]
      )
    end
  end

  on_batch_failure do
    campaign = Campaign.find_by(id: batch.metadata["campaign_id"])
    next unless campaign

    Rails.error.report(
      RuntimeError.new("Document summary batch ##{batch.id} failed: #{batch.status}"),
      context: { campaign_id: campaign.id, failure_reason: batch.failure_reason }
    )
  end
end
```

If your success and failure paths share most of their work, the catchall is fine too — the macros are independent and you can use any subset:

```ruby
class MyApp::SimpleBatchHandler < Raif::TaskBatchCompletionHandler
  on_batch_completion do
    next unless batch.successful?
    # ... aggregate ...
  end
end
```

Things to know about the handlers:

- The base class hydrates each child `Raif::ModelCompletion` through its source `Raif::Task#process_completion!` *before* any block runs. By the time blocks execute, every task is in its terminal state (`completed?` or `failed?`).
- Blocks are `instance_exec`'d on a handler instance, so helper methods on the subclass are reachable:

  ```ruby
  class MyApp::DocumentSummaryBatchHandler < Raif::TaskBatchCompletionHandler
    on_batch_success do
      next if successful_tasks.empty?
      persist!(successful_tasks)
    end

    def successful_tasks
      tasks.select(&:completed?)
    end

    def persist!(completed_tasks)
      # ...
    end
  end
  ```

- Use `next` (not `return`) for early exit. Blocks are defined at class-body scope, so `return` would raise `LocalJumpError`.
- Per-task hydration errors are caught and logged so one bad task doesn't block the rest of the batch. Errors raised from inside a registered block propagate to `Raif::PollModelCompletionBatchJob` – handle them yourself if you need different semantics.

If you're attaching non-task completions to a batch via `Raif::Llm#build_pending_model_completion` directly, override `handle_batch_completion(batch)` instead of using these macros – you'll skip the task hydration step and read children off `batch.raif_model_completions`.

# Cancellation

Cancellation is provider-side and asynchronous on both Anthropic and OpenAI: the request is acknowledged with a transitional status, and the next poll picks up the final `canceled` state. Force-failing remaining children and dispatching the handler happens through the same path as any other terminal status, so the handler always runs once.

```ruby
batch.cancel!
```

Refuses to cancel a batch that's already terminal or hasn't been submitted yet (no `provider_batch_id`).

# Configuration

```ruby
Raif.configure do |config|
  # Backoff between polls of a non-terminal batch. The Nth poll waits
  # poll_schedule[N], clamping to the last entry once exhausted.
  config.model_completion_batch_poll_schedule = [
    60.seconds,
    2.minutes,
    5.minutes,
    10.minutes,
    30.minutes
  ]

  # Hard ceiling on a submitted non-terminal batch. The hourly safety sweep
  # force-fails older batches so the workflow can advance.
  config.model_completion_batch_max_age = 26.hours

  # OpenAI-only: the completion_window passed when creating an OpenAI batch.
  # OpenAI currently only accepts "24h".
  config.open_ai_batch_completion_window = "24h"

  # Anthropic-only: beta header for the Messages Batches API.
  config.anthropic_message_batches_beta_header = "message-batches-2024-09-24"
end
```

# Schema and accessors

```ruby
batch.status                # pending, submitting, submission_unknown, submitted, in_progress, ended, canceled, expired, failed
batch.submission_unresolved?
batch.submission_key
batch.terminal?             # true once status is ended/canceled/expired/failed
batch.successful?           # true only when status == "ended"
batch.provider_batch_id     # the provider's id for the batch
batch.submitted_at
batch.ended_at
batch.failure_error
batch.failure_reason
batch.request_counts        # provider-reported per-status counts (jsonb)
batch.metadata              # whatever you put on it (jsonb)
batch.raif_model_completions
batch.tasks                 # convenience: Raif::Task records attached via their child completions
batch.total_cost            # aggregated after results are applied
batch.prompt_token_cost
batch.output_token_cost
```

Costs reflect the provider's batch discount – each child completion's per-token cost is multiplied by the provider's `batch_inference_cost_multiplier` (0.5 for most providers, 0.8 for xAI) before it is persisted, and `recalculate_costs!` rolls the children up to the batch.

# Testing

The synchronous path of a task is exercised by `Raif::Task.run`. The batch path can be exercised by building a batch + children with `Task.build_for_batch`, populating each child completion's `raw_response` directly, marking it `completed!` (or `failed!`), and then calling `YourHandler.handle_batch_completion(batch)`. The handler's hydration step will route each child through `Raif::Task#process_completion!` exactly as the polling job would, so the resulting tasks (and any side records your handler creates) match production output.

---

**Read next:** [Images/Files/PDFs](images_files_pdfs)
