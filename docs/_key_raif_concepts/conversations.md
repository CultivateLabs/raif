---
layout: default
title: Conversations
nav_order: 2
description: "Full-stack LLM chat interfaces with built-in [streaming responses](#real-time-streaming-responses)"
---

{% include table-of-contents.md %}

# Conversations Overview {#overview}

Raif provides a full-stack (models, views, & controllers) LLM chat interface with built-in [streaming support](#real-time-streaming-responses). 

If you use the `raif_conversation` view helper, it will automatically set up a chat interface that looks something like:

![Conversation Interface](../assets/images/screenshots/conversation-interface.png){:class="img-border"}

This feature utilizes Turbo Streams, Stimulus controllers, and ActiveJob, so your application must have those set up first. 

# Setup
First set up the css and javascript in your application. In the `<head>` section of your layout file:
```erb
<%= stylesheet_link_tag "raif" %>
```

In an app using import maps, add the following to your `application.js` file:
```js
import "raif"
```

In your initializer, configure who can access the conversation controllers (you'll need to restart your server for this to take effect):
```ruby
Raif.configure do |config|
  config.authorize_controller_action = ->{ current_user.present? }
end
```

In a controller serving the conversation view:
```ruby
class ExampleConversationController < ApplicationController
  def show
    @conversation = Raif::Conversation.where(creator: current_user).order(created_at: :desc).first

    if @conversation.nil?
      @conversation = Raif::Conversation.new(creator: current_user)
      @conversation.save!
    end
  end
end
```

And then in the view where you'd like to display the conversation interface:
```erb
<%= raif_conversation(@conversation) %>
```

By default, the conversation interface will use Bootstrap styles. If your app does not include Bootstrap, you can [override the views](../learn_more/customization#customizing-views) to update styles.

# Conversation Types

You can create custom conversation types using the generator, which gives you more control over the conversation's system prompt, initial greeting message, and available [model tools](#using-model-tools).

For example, say you are implementing a customer support chatbot in your application and want to a specialized system prompt and initial message for that conversation type:

```bash
rails generate raif:conversation CustomerSupport
```

This will create a new conversation type in `app/models/raif/conversations/customer_support.rb` along with a system prompt [template](../learn_more/prompt_templates) at `app/views/raif/conversations/customer_support.system_prompt.erb`.

You can define the system prompt either in the template or by overriding methods in the class. You can also customize the initial message and available [model tools](model_tools):

```ruby
class Raif::Conversations::CustomerSupport < Raif::Conversation
  before_create ->{
    self.available_model_tools = [
      "Raif::ModelTools::SearchKnowledgeBase",
      "Raif::ModelTools::FileSupportTicket" 
    ]
  }

  before_prompt_model_for_entry_response do |entry|
    # Any processing you want to do just before the model is prompted for a response to an entry
  end

  def system_prompt_intro
    <<~PROMPT
      You are a helpful assistant who specializes in customer support. You're working with a customer who is experiencing an issue with your product.
    PROMPT
  end
  
  # The initial message is used to greet the user when the conversation is created.
  def initial_chat_message
    I18n.t("#{self.class.name.underscore.gsub("/", ".")}.initial_chat_message")
  end
end
```

You'll also need to add the conversation type to your initializer:

```ruby
Raif.configure do |config|
  config.conversation_types += [
    "Raif::Conversations::CustomerSupport"
  ]
end
```

# Conversation Entries

Each time the user submits a message, a `Raif::ConversationEntry` record is created to store the user's message & the LLM's response. By default, Raif will:
1. Queue a `Raif::ConversationEntryJob` to process the entry
2. Make the API call to the LLM
3. Call `Raif::Conversation#process_model_response_message` on the associated conversation to [pre-process the response](#pre-processing-conversation-entry-responses)
4. Validate any tool calls the LLM produced. If any are malformed (unknown tool name, missing/invalid arguments), Raif will re-prompt the model with corrective feedback up to `Raif.config.conversation_entry_max_retries` times (default: 2) before marking the entry as failed. See [Tool-Call Repair Loop](#tool-call-repair-loop) below
5. Invoke any tools called by the LLM & create corresponding `Raif::ModelToolInvocation` records
6. Call `Raif::Conversation#on_entry_finalized` to run any [post-finalization side effects](#post-finalization-side-effects)
7. Broadcast the completed conversation entry via Turbo Streams

## Adding Actions to a Model Response {#model-response-actions}

After a completed model response, Raif renders the `raif/conversation_entries/_model_response_actions` partial with the `conversation_entry` local. It is empty by default. To add your own actions, such as a copy button or a link that saves the response, create `app/views/raif/conversation_entries/_model_response_actions.html.erb` in your app:

```erb
<%# locals: (conversation_entry:) %>
<div class="px-3">
  <%= button_to "Save", main_app.saved_replies_path(entry_id: conversation_entry.id) %>
</div>
```

The partial can render inside Raif's own controllers, which do not see your app's routes, so reach them through `main_app.`.

The partial is rendered only for a completed entry that has a response message. It is not rendered while a response is generating, for a failed entry, or for tool invocations.

# Using Model Tools

You can make [model tools](../key_raif_concepts/model_tools) available to the LLM in your conversations by including them in the `Raif::Conversation#available_model_tools` array.

Here's an example that provides `Raif::ModelTools::SearchKnowledgeBase` and `Raif::ModelTools::FileSupportTicket` tools to the LLM in our `CustomerSupport` conversation:

```ruby
class Raif::Conversations::CustomerSupport < Raif::Conversation
  before_create ->{
    self.available_model_tools = [
      "Raif::ModelTools::SearchKnowledgeBase",
      "Raif::ModelTools::FileSupportTicket" 
    ]
  }

  def system_prompt_intro
    <<~PROMPT
      You are a helpful assistant who specializes in customer support. You're working with a customer who is experiencing an issue with your product.
    PROMPT
  end
end
```

## Displaying Model Tool Invocations in a Conversation

When you generate a new model tool, Raif will automatically create a corresponding view partial for you in `app/views/raif/model_tool_invocations`. The conversation interface will then use that partial to render the `Raif::ModelToolInvocation` record that is created when the LLM invokes your tool.

Here is an example of the LLM invoking a `SuggestNewScenarios` tool in a conversation and displaying it using its `app/views/raif/model_tool_invocations/_suggest_new_scenarios.html.erb` partial:

![Model Tool Invocation in Conversation](../assets/images/screenshots/conversation-tool-invocation.png){:class="img-border"}

If your tool should not be displayed to the user, you can override the `renderable?` method in your model tool class to return false:

```ruby
class Raif::ModelTools::SuggestNewScenarios < Raif::ModelTool
  def renderable?
    false
  end
end
```

## Providing Tool Results to the LLM

Once the tool invocation is completed (via the tool's [`process_invocation` method](../key_raif_concepts/model_tools#processing-model-tool-invocations)), the result is sent back to the LLM in the tool-call-result message of every subsequent turn. By default the raw `tool_invocation.result` jsonb is what the model sees. To send a different shape (for example, a formatted string instead of a hash, or a live snapshot computed at message-build time), override `format_result_for_llm` on your model tool class:

```ruby
class Raif::ModelTools::GoogleSearch < Raif::ModelTool
  class << self
    def format_result_for_llm(invocation)
      JSON.pretty_generate(invocation.result)
    end
  end
end
```

`format_result_for_llm` is called lazily each time the conversation is sent to the LLM, so the return value can reflect the current state of any persisted side effects (e.g. whether a queued Suggestion has since been accepted by the user).

If you also want the model to be prompted again **immediately** after the tool runs — so it can keep reasoning in the same turn rather than waiting for the next user message — override `triggers_immediate_llm_follow_up?(invocation)` to return `true`. This is what most search/read tools want; it's not what suggestion-queueing tools want.

```ruby
class Raif::ModelTools::GoogleSearch < Raif::ModelTool
  class << self
    def triggers_immediate_llm_follow_up?(_invocation)
      true
    end
  end
end
```

## Tool Jobs {#tool-jobs}

When the model's response contains tool calls, the entry saves the response, creates one `Raif::ModelToolInvocation` per call, and waits for them:

- A single tool call runs in the entry's job.
- Several tool calls each run in their own `Raif::ModelToolInvocationJob`, in parallel. The entry stays in its "generating" state (`entry.waiting_on_tools?`) and completes when the last call ends. The results are sent to the model in call order.
- A tool that declares [`defers_completion`](model_tools#tools-that-complete-later) keeps the entry waiting until your code calls `invocation.complete!` or `invocation.fail!`.

A tool that raises fails the entry. A call whose deadline passes, or that your code fails with `fail!(message)`, completes the entry with an error result for that call, and Raif prompts the model again so it can tell the user.

Tool code runs in a job, outside the request that created the entry, and no longer inside one transaction with the other calls of the entry. A tool that needs its writes to be atomic opens its own transaction. To restore per-request state for tool code, override `with_run_context` on your conversation class; the entry carries its own [`execution_context`](#host-execution-context):

```ruby
class MyConversation < Raif::ApplicationConversation
  def with_run_context(entry:)
    Current.set(account_id: entry.execution_context["account_id"]) { yield }
  end
end
```

Schedule [`Raif::RecoverStalledRunsJob`](../learn_more/durable_agent_runs#recovery) so an entry whose tool job was lost does not wait forever.

## Retrying a Failed Entry

To retry the last message in a conversation, call `reset_for_retry!` on its failed entry. Enqueue the entry only if the method returns `true`. It returns `false` if another request already reset the entry, the entry has not failed, or a later entry exists. Keep new messages from arriving while you process the retry so the model sees the intended history.

```ruby
if entry.reset_for_retry!
  Raif::ConversationEntryJob.perform_later(conversation_entry: entry)
end
```

The reset preserves the message, creator, and execution context. It clears the previous answer and excludes the previous tool calls from the next reply. You can still inspect earlier model completions and tool calls. In the admin interface, a **Superseded** badge beside **Completed** or **Failed** identifies results from an earlier attempt.

Offer a retry only when repeating the work is safe. A reset cannot undo a tool's side effects or stop code that is already running.

# Adding Context to User Messages {#adding-context-to-user-messages}

Each user message the model receives is the entry's `user_message` by default. Override `llm_user_message_content(entry)` to send more than that, such as context your app recorded on the entry when it was created. The conversation still shows `user_message`.

```ruby
class Raif::Conversations::SupportChat < Raif::Conversation
  def llm_user_message_content(entry)
    page = entry.execution_context&.dig("page_title")
    return entry.user_message if page.blank?

    "<page>#{page}</page>\n\n#{entry.user_message}"
  end
end
```

Raif calls this method for every entry it replays, including older entries whose `execution_context` is `nil`, so handle a missing value as the example does. Entries with a blank `user_message`, such as follow-up turns after a tool call, send no user message and never reach the method.

Every later prompt replays earlier messages through this method, so return the same text for an entry each time. Build the text from what the entry stored, not from records that can change afterwards: a provider's prompt cache only reuses a history whose earlier messages are unchanged.

# Filtering Replies and Tool Calls on Replay {#filtering-replies-and-tool-calls}

Override these methods on your conversation subclass to control what a later prompt includes. Both return the stored values by default. The saved conversation and the messages shown in chat stay unchanged.

- `llm_assistant_message_content(entry)` returns the assistant's reply or the text before its first tool call. Return a replacement string, or return `nil` or a blank string to omit the text.
- `llm_tool_call_arguments(invocation)` returns a hash for each tool call, including calls after the first. An empty hash sends an empty argument object. Return `nil` to replace that call and its result with the assistant message "Tool exchange withheld." Other calls keep their order and their paired results. The text before the first call is still sent, so if it could reveal a withheld call, omit it with `llm_assistant_message_content` too.

Changing arguments leaves tool results alone. A tool's `format_result_for_llm` still receives the original invocation and may repeat its arguments. Return a nonblank replacement from that formatter to hide a result. A blank return or a formatter error falls back to the stored result. Withhold the whole exchange if you cannot safely replay the result.

# Pre-processing Conversation Entry Responses

You may want to manipulate the LLM's response before it's displayed to the user. For example, say your system prompt instructs the LLM to include citations in its response, formatted like `[DocumentID 123]`. You then want to replace those citations with links to the relevant documents.

You can do this by overriding the `process_model_response_message` method in your conversation class:

```ruby
class Raif::Conversations::CustomerSupport < Raif::Conversation
  def process_model_response_message(message:, entry:)
    message.gsub(/\[DocumentID (\d+)\]/i, '<a href="/documents/\1">\1</a>')
  end
end
```

{: .warning }
`process_model_response_message` is invoked on **every streaming chunk** and on **every retry attempt** made by the [tool-call repair loop](#tool-call-repair-loop). Treat it as a pure text transformation. Do **not** put persistent side effects (database writes, Turbo broadcasts, external API calls, enqueued jobs, etc.) in here — they will run repeatedly for a single user turn and will run for attempts that are ultimately discarded. Side effects belong in [`on_entry_finalized`](#post-finalization-side-effects).

# Post-finalization Side Effects {#post-finalization-side-effects}

For per-entry side effects — creating dependent records, enqueuing follow-up work, broadcasting UI updates tied to the final response, etc. — override `on_entry_finalized` in your conversation class. This hook is called once per `Raif::ConversationEntry`, immediately after the entry has been successfully finalized (model response saved, tool calls validated and invoked, entry transitioned to `completed`). It is never invoked for attempts that were discarded by the retry loop.

```ruby
class Raif::Conversations::CustomerSupport < Raif::Conversation
  def on_entry_finalized(entry:)
    SupportTicketSyncJob.perform_later(entry.id)
  end
end
```

# Tool-Call Repair Loop {#tool-call-repair-loop}

When the LLM emits a tool call, Raif validates it before invoking the tool: the tool must be in `available_model_tools`, arguments must be a hash, and the hash must match the tool's argument schema. If validation fails for any reason, Raif appends a synthetic user-role feedback message to the request (naming the offending tool and describing what was wrong) and re-prompts the model. Each retry produces a new `Raif::ModelCompletion` attached to the same `Raif::ConversationEntry`, which is visible in the [web admin](../learn_more/web_admin) for debugging.

The number of retries is bounded by `Raif.config.conversation_entry_max_retries` (default: 2 — meaning up to 3 completions per entry). If all attempts fail validation, the entry is marked failed and the job exits normally (no Sidekiq-level retry is triggered). Set the config to `0` to disable the repair loop entirely:

```ruby
Raif.configure do |config|
  config.conversation_entry_max_retries = 2 # default
end
```

# Real-time Streaming Responses

Raif conversations include built-in support for streaming responses, where the LLM's response is displayed progressively as it's being generated.

Each time a conversation entry is updated during the streaming response, Raif will call `broadcast_replace_to(conversation)` (where `conversation` is the `Raif::Conversation` associated with the conversation entry).

When using the `raif_conversation` view helper, it will automatically set up the Turbo Streams subscription for you.

## Updating Your Own Entry and Form

By default, Raif broadcasts `raif/conversations/entry_processed` to replace the entry and its form after processing. Override `broadcast_entry_processed(entry:)` to refresh your own UI, or leave the method empty if your app handles these updates elsewhere.

```ruby
class Raif::Conversations::CustomerSupport < Raif::Conversation
  def broadcast_entry_processed(entry:)
    entry.broadcast_replace_to(self, partial: "support/reply", locals: { entry: entry })
  end
end
```

The example replaces the entry with your `support/_reply.html.erb` partial and leaves the form alone. Give the replacement the same `dom_id(entry)` so later updates can find it.

The hook receives completed and failed entries, including failures in a separate tool job. A failed tool can trigger the hook twice, so make the update safe to repeat. If the hook raises, Raif reports a warning to `Rails.error` and leaves the saved entry's status unchanged. Streaming updates still replace the entry as the response arrives. Keep work that requires a successful response in `on_entry_finalized`.

## Streaming Chunk Size Configuration

By default, Raif will update the conversation entry's associated `Raif::ModelCompletion` and call `broadcast_replace_to(conversation)` after 25 characters have been accumulated from the streaming response. If you want this to happen more or less frequently,
you can change the `streaming_update_chunk_size_threshold` configuration option in your initializer:

```ruby
Raif.configure do |config|
  config.streaming_update_chunk_size_threshold = 100 # default is 25
end
```

# Limiting Conversation History {#limiting-conversation-history}

For long-running conversations, the full conversation history can grow quite large, leading to higher API costs, context window limits, and slower responses.

Raif provides `llm_messages_max_length` to limit how many conversation entries are sent to the LLM when processing the next entry. This can help you keep costs predictable and stay within context window limits.

## Global Configuration

Set a default limit for all conversations in your initializer:

```ruby
Raif.configure do |config|
  # Limit to the last 50 conversation entries (default)
  config.conversation_llm_messages_max_length_default = 50

  # Or set to nil to include all entries
  config.conversation_llm_messages_max_length_default = nil
end
```

## Per-Conversation Configuration

Override the limit for specific conversations:

```ruby
# Limit to last 20 entries for this conversation
conversation = Raif::Conversation.create(
  creator: current_user,
  llm_messages_max_length: 20
)

# Or remove the limit entirely for this conversation
conversation.update(llm_messages_max_length: nil)
```

## Host execution context

Each conversation entry has an `execution_context` JSON object for application metadata
such as the configuration version or capabilities captured for that entry. New entries
default to independent empty objects. Historical rows with a database `NULL` retain
`nil` when loaded or updated, preserving the distinction between uncaptured historical
context and a new empty object. Assigned metadata must be a JSON object; scalar and
array values are rejected.

The same entry retains its context when processing is retried. Later entries, including
automatic immediate follow-up turns, start with fresh empty context. Follow-up entries
run the normal ActiveRecord creation callbacks before they are enqueued. Hosts can
populate entry-specific metadata in those callbacks.

```ruby
entry = conversation.entries.create!(
  creator: current_user,
  user_message: "Review the latest figures",
  execution_context: { "configuration_ref" => configuration.uuid }
)
entry.reload.execution_context # => { "configuration_ref" => "..." }
```

Raif persists this object but does not interpret it, and sends it to a model only if your
`llm_user_message_content` override does (see [Adding Context to User Messages](#adding-context-to-user-messages)). The host
application owns validation, authorization, and any rules about changing its values.
After upgrading, copy the engine migration with `bin/rails raif:install:migrations`
and migrate before application processes using the upgraded gem create or load
conversation entries, even if the host does not assign execution context.

---

**Read next:** [Agents](agents)
