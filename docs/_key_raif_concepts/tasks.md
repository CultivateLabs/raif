---
layout: default
title: Tasks
nav_order: 1
description: "Single-shot AI operations for organizing LLM prompts"
---

{% include table-of-contents.md %}

# Tasks Overview
`Raif::Task` is designed for single-shot LLM operations. Each task defines a prompt, system prompt, and response format (`:html`, `:text`, or `:json`). Use the generator to create a new task, which you'll call via `Raif::Task.run`. 

For example, say you have a `Document` model in your app and want to have a summarization task for the LLM:

```bash
rails generate raif:task DocumentSummarization --response-format html
```

This will create a new task in `app/models/raif/tasks/document_summarization.rb` along with a [prompt template](../learn_more/prompt_templates) at `app/views/raif/tasks/document_summarization.prompt.erb`.

If you don't specify a response format, it will default to `:text`, which expects a plaintext response from the LLM. If you want the LLM to return a formatted response, you can specify the response format as `:html` or `:json`. Make sure to include instructions in your prompt to the LLM to return the response in the specified format.

If you specify a response format, Raif will automatically parse the response for you, which is described in more detail in the [Response Formats](../learn_more/response_formats) docs. You can utilize the `parsed_response` method to get the parsed response or `raw_response` to get the raw, unprocessed response.

# Defining Prompts

By default, the generator creates an ERB [prompt template](../learn_more/prompt_templates) for your task. You can also define prompts by overriding the `build_prompt` and `build_system_prompt` methods directly in Ruby. See the [Prompt Templates](../learn_more/prompt_templates) docs for details on precedence and how to mix and match approaches.

# HTML Response Format Tasks

Below is an example task that uses the `:html` response format and the method-based approach for defining prompts:

```ruby
class Raif::Tasks::DocumentSummarization < Raif::ApplicationTask
  llm_response_format :html # :html, :text, or :json
  llm_temperature 0.8 # optional; see Temperature in Customization for what applies when unset
  llm_reasoning_effort :low # optional; see Reasoning Effort. Applies to models that accept the level
  llm_response_allowed_tags %w[p b i div strong] # optional, defaults to Rails::HTML5::SafeListSanitizer.allowed_tags
  llm_response_allowed_attributes %w[style] # optional, defaults to Rails::HTML5::SafeListSanitizer.allowed_attributes

  # run_with defines arguments for your task
  # e.g. Raif::Tasks::DocumentSummarization.run(document: document, creator: user)
  # They can then be used by your task to build the prompt, system prompt, etc.
  run_with :document
  
  def build_system_prompt
    sp = "You are an assistant with expertise in summarizing detailed articles into clear and concise language."
    sp += system_prompt_language_preference if requested_language_key.present?
    sp
  end

  def build_prompt
    <<~PROMPT
      Consider the following information:

      Title: #{document.title}
      Text:
      ```
      #{document.content}
      ```

      Your task is to read the provided article and associated information, and summarize the article concisely and clearly in approximately 1 paragraph. Your summary should include all of the key points, views, and arguments of the text, and should only include facts referenced in the text directly. Do not add any inferences, speculations, or analysis of your own, and do not exaggerate or overstate facts. If you quote directly from the article, include quotation marks.

      Format your response using basic HTML tags.

      If the text does not appear to represent the title, please return the text "Unable to generate summary" and nothing else.
    PROMPT
  end

end
```

And then run the task (typically via a background job):
```
document = Document.first # assumes your app defines a Document model
user = User.first # assumes your app defines a User model
task = Raif::Tasks::DocumentSummarization.run(document: document, creator: user)
summary = task.parsed_response
```

For the asynchronous batched alternative – submit many tasks at once through a provider Batch API in exchange for a per-token discount (50% for most providers, 20% for xAI), with results returned minutes-to-hours later – see [Task Batching](../learn_more/task_batching).

# JSON Response Format Tasks

If you want the LLM to return a JSON response, use `llm_response_format :json` in your task. 

If you're using OpenAI, Raif will set the response to use [JSON mode](https://platform.openai.com/docs/guides/structured-outputs?api-mode=chat#json-mode){:target="_blank"}. If you define a JSON schema using the `json_response_schema` method, it will trigger utilization of OpenAI's [structured outputs](https://platform.openai.com/docs/guides/structured-outputs?api-mode=chat#structured-outputs){:target="_blank"} feature. If you're using Anthropic, Raif will insert a tool for Claude to use to generate a JSON response.

```bash
rails generate raif:task WebSearchQueryGeneration --response-format json
```

This will create a new task in `app/models/raif/tasks/web_search_query_generation.rb`:

```ruby
module Raif
  module Tasks
    class WebSearchQueryGeneration < Raif::ApplicationTask
      llm_response_format :json

      run_with :topic

      json_response_schema do
        array :queries do
          items type: "string"
        end
      end

      def build_prompt
        <<~PROMPT
          Generate a list of 3 search queries that I can use to find information about the following topic:
          #{topic}

          Format your response as JSON.
        PROMPT
      end
    end
  end
end

```

# Using Model Tools

`Raif::Task` supports the use of [model tools](../key_raif_concepts/model_tools). Any model tool that is included in the task's `available_model_tools` array will be available to the LLM when the task is run.

You can provide the tools at runtime:
```ruby
Raif::Tasks::DocumentSummarization.run(
  document: document, 
  creator: user, 
  available_model_tools: ["Raif::ModelTools::GoogleSearch"]
)
```

Or if you want all instances of a task to have the tools available by default:
```ruby
class MyTask < Raif::Task
  before_create ->{
    self.available_model_tools << "Raif::ModelTools::GoogleSearch"
  }
end
```

# Overriding the LLM Model

By default, `Raif::Task`'s will use the model specified in `Raif.config.default_llm_model_key`. You can override in various places. 

By passing a different model key to the `run` method:
```
task = Raif::Tasks::DocumentSummarization.run(
  document: document,
  creator: user,
  llm_model_key: "open_ai_responses_gpt_6_1_terra"
)
```

Or by overriding `default_llm_model_key`in the task definition:
```ruby
class MyTask < Raif::Task
  def default_llm_model_key
    if Rails.env.production?
      :open_ai_responses_gpt_6_1_terra
    else
      :open_ai_responses_gpt_6_luna
    end
  end
end
```


# Limiting Output

A model can loop and generate until it reaches its output cap. Three optional class-level settings limit what a task's model completion may generate, and a fourth lets a Gemini 4 model continue past a single response:

```ruby
class Raif::Tasks::DocumentSummarization < Raif::ApplicationTask
  llm_response_format :json
  llm_max_completion_tokens 8_000 # optional, defaults to the model's max_completion_tokens
  llm_stop_sequences ["END_OF_SUMMARY"] # optional, 1 to 5 non-blank strings
  llm_fail_on_truncation true # optional, defaults to false
  llm_long_decode true # optional, defaults to false; Gemini 4 and Gemini Helium on Google's API only
end
```

- `llm_max_completion_tokens` sets the provider's output token limit for this task, on the synchronous path and the batch path.
- `llm_stop_sequences` sends the strings as Anthropic `stop_sequences` and Google `stopSequences`. Other providers ignore them. Generation ends at the first stop sequence, and the task completes with the response up to that point.
- `llm_fail_on_truncation` fails the task when its completion ends at the output cap. A stop-sequence hit does not fail the task. The model completion gets `failure_error` `Raif::Errors::TruncatedResponseError`, and its `failure_reason` names the finish reason. Without it, a truncated response completes the task, and parsing a truncated JSON response raises.
- `llm_long_decode` lets a Gemini 4 or Gemini Helium model on Google's API continue its response across hops up to `llm_max_completion_tokens`. A streamed request reaches a second hop only when that limit is above the model's default (65,536). A non-streaming request to Gemini 4 Carbon continues at the default, because its hops hold 32,768. Other models and batch requests ignore it. See [Long Decode](../learn_more/customization#long-decode).

# Task Language Preference

Tasks support the ability to specify a language preference for the LLM response. When enabled, Raif will add a line to the system prompt that looks something like:
```
You're collaborating with teammate who speaks Spanish. Please respond in Spanish.
```

You can trigger this behavior in a couple ways:

1. If the `creator` you pass to the `run` method responds to `preferred_language_key`, Raif will use that value.

2. Pass `requested_language_key` as an argument to the `run` method:
```
task = Raif::Tasks::DocumentSummarization.run(
  document: document,
  creator: user,
  requested_language_key: "es"
)
```

The current list of valid language keys can be found [here](https://github.com/CultivateLabs/raif/blob/main/lib/raif/languages.rb). A key can also carry a region, such as `en_gb`, `en-GB`, or `es-419`. Raif validates the language part and names the variant in the prompt, for example "British English". A region without its own name reads as the language plus the region, for example "English (NZ)".

# Running a Task Again

`re_run` sends a task's saved prompt and system prompt to its model again. It does not rebuild them, so the prompt template and `run_with` arguments are not read. Pass a block to stream the response, as with `run`.

```ruby
task = Raif::Tasks::DocumentSummarization.find(task_id)
task.re_run
task.parsed_response
```

When the re-run starts, Raif sets `started_at` and clears `completed_at`, `failed_at` and `raw_response`. While it runs, `status` is `:in_progress` and the task is in the `in_progress` scope. The task then records the re-run's outcome as it records a first run's: `completed_at` on success, `failed_at` on failure. A failed re-run's `raw_response` is whatever the re-run received, which can be nothing, and never the earlier run's response. When the re-run's model completion is recorded on the task, it becomes the task's `raif_model_completion`, and the earlier model completion is deleted.

`Raif::Task.run` rescues the error that fails a run and returns the failed task. `re_run` raises it.

`re_run` raises before it changes the task when the task cannot run again:

| Task | Error |
| --- | --- |
| Redacted | `Raif::Errors::RedactedSourceError` |
| Read-only | `ActiveRecord::ReadOnlyRecord` |
| Invalid | `ActiveRecord::RecordInvalid` |
| Its `llm_model_key` is not registered | `ArgumentError` |
| Its `llm_model_key` is retired | `Raif::Errors::RetiredModelError` |
| Has a model completion in a [batch](../learn_more/task_batching) Raif has not finished processing | `ArgumentError` |
| Refused by `Raif.config.model_completion_authorizer` | The error the authorizer raised |

The authorizer runs once per re-run, after the other checks pass.

A task's completion holds up a re-run until its batch has ended, its results are applied and its completion handler, if it has one, has run. Re-running a batch's tasks from inside that batch's own handler blocks is allowed. The `ArgumentError` names the step the batch is waiting on:

| Batch | To release its tasks |
| --- | --- |
| Not submitted | `batch.submit!`, or `batch.force_fail!(reason: "...")` |
| Still running at the provider | Wait for it to end, or `batch.cancel!` |
| Ended, results not applied | `batch.finalize!` |
| Results applied, completion handler not run | `batch.dispatch_completion_handler!` |

---

**Read next:** [Conversations](conversations)
