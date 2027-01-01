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
| Mistral      | Yes (Batch API, Conversations) | 50% |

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
| `provider_batch_id` present | Follow the existing batch. When automatic polling is enabled, Raif saves the first poll time together with the provider ID. |
| `pending` after a local error, a connection that never opened or a definite rejection such as HTTP 429 | Handle the exception. Fix the request or wait as appropriate before submitting again. |
| `submitting` or `submission_unknown` | Keep the tasks pending. Avoid a replacement batch or synchronous fallback, because both can duplicate billable work. Raif gives up after `model_completion_batch_submission_timeout` and runs your completion handler, which can then fall back. |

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

`Raif::ModelCompletionBatch.submission_unresolved` lists both unresolved states. A worker that stops during the create request leaves `submitting` behind. A read timeout, connection reset, server error or missing batch ID leaves `submission_unknown`. A worker shutdown while preparing or uploading the input, or a connection that never opened (refused, failed DNS lookup or connect timeout), returns the batch to `pending` and raises. Raif keeps the original work in both cases and does not poll until acceptance is confirmed.

Reconciling by hand is optional. `Raif::ExpireStuckModelCompletionBatchesJob` gives up on a submission that started longer ago than `Raif.config.model_completion_batch_submission_timeout` (default 1 hour). It marks the batch and its children `failed` and runs your completion handler, as for any other failed batch. If the provider did accept the batch, a handler that runs the work again pays for it twice. Raif has no provider ID to cancel. If the provider did return an ID and only saving it failed, Raif follows that batch instead. A handler that raises runs again on each later run until the batch failed longer ago than `model_completion_batch_max_age`, so make its external effects idempotent. Raif reports a batch the provider accepts after the timeout through `Rails.error`. Set the timeout to `nil` to wait until you confirm the outcome yourself.

To settle one sooner:

1. Check that the submitting worker has stopped. Save `key = batch.submission_key` for the attempt you are investigating. In the admin batch details, **Provider response** includes this local key and the submission time. Look for `input_file_id` on file uploads or `reported_batch_id` if saving an accepted response failed.
2. Verify the outcome with the provider. The local key guards against applying a decision to a later attempt. It does not guarantee that the provider can look up or deduplicate a request. An elapsed timeout or an empty search alone cannot prove rejection.
3. For confirmed acceptance, call `batch.confirm_submission!(submission_key: key, provider_batch_id: verified_id)`. Use the bare ID, without Google's `batches/` prefix. This starts polling unless you pass `enqueue_poll: false`.
4. For confirmed nonacceptance, call `batch.confirm_nonacceptance!(submission_key: key)`. The batch returns to `pending`. You can retry or use your fallback. If the outcome remains uncertain, leave it for the timeout.

`batch.force_fail!` raises `Raif::Errors::InvalidBatchError` on an unresolved batch, because the provider may still be running it. Confirm nonacceptance first.

Both confirmation methods raise `Raif::Errors::InvalidBatchError` if the key differs or the attempt is already resolved. Raif retries transient errors on status and result reads. It sends each batch create request once, even when you configure extra retries.

# The polling lifecycle

By default, `submit!` and `confirm_submission!` save `next_poll_at` in the same transaction as the provider ID, then queue the first poll. If the worker stops before enqueueing, the recovery sweep below can start polling the accepted batch. A terminal create response schedules immediate finalization.

Pass `enqueue_poll: false` to manage polling yourself. The sweep skips batches with a blank `next_poll_at`. To start automatic polling on a confirmed, non-terminal batch, call `batch.enqueue_first_poll!`.

1. `Raif::PollModelCompletionBatchJob` is enqueued with a delay from `Raif.config.model_completion_batch_poll_schedule` (default: `[1m, 2m, 5m, 10m, 30m]`, repeating the last entry).
2. Each poll calls `batch.fetch_status!`. Transient provider errors (the classes in `Raif.config.llm_request_retriable_exceptions`) cause the chain to self-reschedule rather than fail the job.
3. When the batch hits a terminal status:
   - **`ended`** (success): `batch.fetch_results!` streams the per-entry payload back from the provider. Each child completion is updated in place via `apply_batch_result` (token usage, costs, raw response, completed/failed transition).
   - **`canceled` / `expired` / `failed`**: every still-pending child is force-failed with the batch status as the reason. No per-entry fetch happens.
4. `batch.dispatch_completion_handler!` runs your handler.

If a batch outlives `Raif.config.model_completion_batch_max_age` (default 26 hours) without resolving, it's expired: raif issues a best-effort provider-side cancel via `batch.cancel!` and then force-fails the batch locally so any waiting workflow can advance. If the cancel call fails (network, 5xx, etc.), the local force-fail still happens — the provider-side batch may continue running and be billed, but raif logs and moves on.

**Schedule both recovery jobs in your app.**

1. Run `Raif::ResumeStalledModelCompletionBatchPollsJob` every five minutes. It requeues work on confirmed batches when the scheduled poll is at least five minutes overdue. On a terminal batch it resumes any missing result fetch or completion handler without requesting provider status again. A handler that raises can run again, so make its external effects idempotent. Retries on a terminal batch are spaced further apart each time and stop once the batch finished longer ago than `model_completion_batch_max_age`. After that, call `batch.force_fail!(reason: "...")` to fail the children whose results never arrived, then `batch.dispatch_completion_handler!`.
2. Run `Raif::ExpireStuckModelCompletionBatchesJob` hourly. It expires non-terminal batches whose `submitted_at` is older than `model_completion_batch_max_age`, and [gives up on submissions](#reconciling-a-submission) the provider has not confirmed within `model_completion_batch_submission_timeout`.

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

Both sweeps select only non-terminal batches. A batch whose results fetch raised an error that is not transient stays `ended` with `results_fetched_at` nil, and neither sweep picks it up. Enqueue its poll again to fetch the results and run the handler:

```ruby
Raif::ModelCompletionBatch.where(status: "ended", results_fetched_at: nil).find_each do |batch|
  Raif::PollModelCompletionBatchJob.perform_later(batch.id)
end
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
- To [run a task again](../key_raif_concepts/tasks#running-a-task-again) from a block, queue a job that calls `re_run`, and set the job to enqueue after the transaction commits. Blocks run inside a transaction that locks the batch. A `re_run` called in the block holds that lock during the model call, and if one raises, the results applied to every task are rolled back.

If you're attaching non-task completions to a batch via `Raif::Llm#build_pending_model_completion` directly, override `handle_batch_completion(batch)` instead of using these macros – you'll skip the task hydration step and read children off `batch.raif_model_completions`.

# Cancellation

Cancellation is provider-side and asynchronous on both Anthropic and OpenAI: the request is acknowledged with a transitional status, and the next poll picks up the final `canceled` state. Raif fails remaining children and dispatches the handler through the same path as other terminal statuses.

```ruby
batch.cancel!
```

Refuses to cancel a batch that's already terminal or hasn't been submitted yet (no `provider_batch_id`).

# When a batch's model is retired

A batch submitted before its model was retired keeps working after you upgrade Raif: it is polled, its results are fetched, and it can be canceled or expired. Its completions are costed at the retired model's recorded prices. If your app registers the retired key again itself, that registration is used instead, including its prices.

A batch that has not been submitted cannot be submitted once its model is retired. `submit!` raises `Raif::Errors::RetiredModelError`, a subclass of `ArgumentError` whose message names the replacement model key and, when Raif records one, the retirement date. The same check applies to each child completion's own key. Raif makes no provider request, and the batch stays `pending`. `Raif::Task#refresh_pending_model_completion!` raises the same error for that batch's completions. To run the work, create a batch for the replacement model and build its tasks there:

```ruby
batch = Raif.llm(:replacement_model_key).create_batch(completion_handler_class_name: "MyApp::DocumentSummaryBatchHandler")
```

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

  # How long to wait for confirmation that the provider accepted a batch before
  # the hourly sweep fails it and runs its handler. Keep it longer than your
  # slowest submission, including a retried file upload. nil waits for you to
  # confirm the outcome.
  config.model_completion_batch_submission_timeout = 1.hour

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
