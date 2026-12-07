---
name: write-docs
description: Create, update, or review Raif's documentation site (docs.raif.ai, the Jekyll site in `docs/`), including deciding whether a branch's changes need docs. Covers what needs documenting, writing for the reader's goal, selecting relevant details, checking reader understanding, and the page, link, screenshot, and preview mechanics.
allowed-tools:
  - Bash
  - Read
  - Write
  - Edit
  - Glob
  - Grep
---

# Writing Raif Documentation

The docs site at [docs.raif.ai](https://docs.raif.ai) is a Jekyll site in `docs/`. A pull request that changes what a host app can do or must do updates the docs in the same pull request.

The reader is a Rails developer adding Raif to their own app. They know Rails and Ruby. They may not know Raif's internals, the provider APIs behind it, or the discussion that led to a change.

## When a Change Needs Docs

Review the branch's changes (`git diff origin/main...HEAD` and the commits) and ask whether a host app developer would act differently, or expect something different, because of them.

Usually needs docs:

- A new or changed `Raif.config` option, or a changed default.
- A change to the task, conversation, agent, or model tool DSL (`llm_*` declarations, `run_with`, response formats, tool definitions).
- A new or changed generator, or a change to what a generator writes.
- A new or changed admin page that a host app user would visit.
- A change to evals: the eval DSL, judges, or how eval runs are invoked.
- Provider behaviour a host app must act on: a new error class it should rescue, a model capability it should check, a setting it must supply.
- A new public method or class a host app is expected to call.

Usually needs no docs page:

- Manifest price corrections, new model keys that follow an existing pattern, and model retirements. The CHANGELOG covers these.
- Internal refactors, performance work, and test-only changes.
- Bug fixes that make the code match what the docs already say.

If nothing needs docs, say so and stop. Search `docs/` for an existing page that covers the topic before creating a new one; extending an existing page is the usual result.

### Docs and the CHANGELOG

`CHANGELOG.md` records the change: what was added, fixed, or broken, and what an upgrading app must do. The docs page states current behaviour. When a CHANGELOG entry adds or changes something a page documents, the entry links the page with its full URL, for example `[Reasoning Effort](https://docs.raif.ai/learn_more/reasoning_effort)`. The page does not repeat the change history.

## Start With the Reader's Need

Help a particular reader accomplish something or answer a question. Use the code, specs, and the dummy app to verify behaviour; organize the page around the reader's work. Development effort, implementation novelty, and discussion during coding do not establish reader relevance.

Before drafting, make a brief working note identifying:

- The intended reader and their prior knowledge: for example, a developer writing their first task, or one deciding which model a conversation should use.
- Their task or question, and what a successful outcome looks like.
- A few realistic questions the page must answer, including any prerequisite or likely obstacle.

Infer these from the request, existing docs, and the code. Ask only when uncertainty materially changes the content. Keep this note out of the published page. A code change with no relevant change to the reader's actions or expectations may need no documentation.

Choose the page's primary purpose:

| Purpose | Organize around |
| --- | --- |
| Tutorial | A guided first success, with observable milestones and minimal choices. |
| How-to guide | A real task, with prerequisites, actions in working order, and the expected result. |
| Reference | Facts readers need to look up, such as config options, DSL arguments, and errors. |
| Explanation | A concept readers need to interpret results or make informed choices. |

Keep that purpose clear. Link to substantial reference material or conceptual explanations when they would interrupt a task. Headings should help the reader find an action or answer; they need not mirror Raif's class layout or the order of the diff.

## Decide What Belongs

Include a detail when it helps the intended reader:

- Write code or configuration, or make a relevant choice.
- Understand a result or predict what will happen.
- Avoid or recover from a likely problem.

If removing a detail would not affect any of these, omit it. Accuracy alone does not make a fact worth including. Describe the finished behaviour; leave out coding history, rejected implementations, and internal mechanisms unless the reader needs them for the page's purpose. Raif's readers are developers, so technical detail belongs when it changes what they write: a precedence order, an error class to rescue, a value saved on a record they will query.

### Current Behaviour Only

A docs page states how Raif works today. It does not record how Raif used to work or that something changed. A pull request description or CHANGELOG entry describes a change ("a Google completion stopped for a safety reason now raises `Raif::Errors::RefusalError` on the first attempt"); restate it as the current rule ("A Google completion stopped for a safety reason raises `Raif::Errors::RefusalError` on the first attempt"). Cut "now", "no longer", "instead of", "previously", "new", and "changed" when they compare with older behaviour. The CHANGELOG is the place for change history.

Translate mechanisms into consequences without inventing benefits or guarantees. Preserve meaningful limits, errors, and surprising behaviour.

Examples from the reasoning effort page illustrate this editorial judgment:

| Detail under review | Reader-focused treatment | Reason |
| --- | --- | --- |
| How the resolver walks the `chat` argument, the class declaration, and the host default internally. | "A level can come from three places. The first one that gives a level wins:" followed by the three sources in order. | The precedence decides which level a request carries; the resolver's structure does not. |
| The level a batched task resolves is saved in `request_settings` when the completion is prepared. | Keep the consequence: a host default added after preparation does not change the prepared batch, and `refresh_pending_model_completion!` resolves it again. | It explains a result that would otherwise look like a bug, and gives the fix. |
| A level for every model is skipped on a model that does not accept it, with a logged warning. | Keep it beside the per-class declaration. | It tells the reader why a level had no effect and where to look. |
| Which spec file covers the validation. | Omit. | A host app developer does not read Raif's specs to use the setting. |

## Draft, Verify, and Test the Page

Lead with the answer or outcome. For instructions, give the action before supporting explanation and include the expected result where readers need confirmation. Use Raif's names exactly as the code defines them. Keep prerequisites and consequential warnings beside the relevant code sample.

Check every option name, method signature, generator argument, default value, and error class against the code (`lib/raif/configuration.rb`, `lib/generators/raif/`, `app/models/raif/`) and the specs. Do not invent options, arguments, or guarantees to fill gaps. A code sample must run as written in a host app; where you can, run it in the dummy app (`bin/rails console` from the repo root) or confirm a spec exercises the same call. Distinguish verified behaviour from unresolved questions in your report.

Two checks catch most factual errors in docs:

- **Absolutes.** For each "always", "once", "never", "each", "any", or "only", find the code branch that could break it: another adapter, a streaming path, a batch path, a provider that is not enabled. If one exists, restate the claim so it is true, or cut the detail. Do not add a caveat paragraph.
- **Names.** Copy each config option, method, DSL keyword, generator name, and error class from the code that defines it, not from the pull request description or memory.

After drafting, make a relevance pass: identify the reader question each paragraph answers. Cut passages justified only by completeness, implementation history, or something that interested the developer. Check that the page still answers the questions in your working note.

For a new page or substantial rewrite, use a fresh reader subagent when available. Give it only the draft, the intended reader, realistic tasks or questions, and any linked material an ordinary reader would need. Do not give it the coding conversation, the implementation, or the expected answers. Ask it to:

- Answer the questions using passages from the page, explicitly identifying missing information instead of guessing.
- Identify the next action and expected result for a task guide, or explain the relevant concept or setting for other page types.
- Flag unexplained terms, assumed knowledge, and details that do not help with the stated need.

Compare its answers with verified behaviour and fix material gaps or distractions. A reader test checks whether the prose works; it does not establish factual correctness. For a small edit, review the affected passage in context. If delegation is unavailable, perform the same checks yourself and do not claim an independent reader test.

## Voice: Document Behaviour, Not Opinions About It

Address the reader as "you", in the present tense. Explain actions and consequences in factual language. Conditional guidance tied to the reader's goal is useful: "To let a level vary from run to run, declare a lambda." Avoid unsupported judgments about what readers should value or which option is universally best.

Do not write:

- **Significance claims.** "This is one of Raif's most powerful features", "This matters more than it sounds."
- **Unsupported recommendations.** "the safest default", "Use sparingly", "the right choice for most apps", "so choose it deliberately."
- **Reader-flattering asides.** "as any experienced Rails developer knows", "which you will appreciate."

Replace unsupported advice with the factual consequence that motivated it:

| Instead of | Write |
| --- | --- |
| "Use per-call levels sparingly; class declarations are easier to maintain." | "A `reasoning_effort:` argument to `chat` takes precedence over the class declaration and the host default." |
| "Be careful with named entries, since they are strict." | "A named model's level is strict: a level that model does not accept raises `ArgumentError`." |

This rule does **not** forbid:

- **Relevant design rationale.** Include a reason only when it helps the reader predict behaviour, interpret a result, choose an option, or avoid a likely mistake.
- **Example configurations.** A worked combination of settings is fine when it is framed as an illustration of how they interact, not as an endorsement.
- **Preferred-path labels.** Where two routes reach the same result and one is less error-prone, a "(Recommended)" label is useful information, not product opinion.

Check your own rewrites as well as the text you inherited. Neutralizing opinionated copy tends to introduce negative parallelism ("X, not Y") and participial tack-ons (", making it easy to ..."); state the fact directly instead.

## Where Docs Live

```
docs/
  _config.yml            # site config, collections, and their sidebar names
  index.md               # home page
  _getting_started/      # "Getting Started": install, setup, first chat
  _key_raif_concepts/    # "Key Raif Concepts": tasks, conversations, agents, model tools, evals
  _learn_more/           # "Learn More": everything else (admin, streaming, batching, testing, ...)
  _includes/             # table-of-contents.md and other includes
  assets/images/screenshots/
```

Each top-level `_` directory is a Jekyll collection and a sidebar section. Put a page in the collection whose section a reader would look in: the core abstractions in `_key_raif_concepts`, setup and first steps in `_getting_started`, and features and options in `_learn_more`. Adding a collection also means adding it to `collections` and `just_the_docs.collections` in `_config.yml`; prefer an existing one.

A page's URL is `https://docs.raif.ai/<collection>/<file name without .md>`, for example `docs/_learn_more/reasoning_effort.md` is `https://docs.raif.ai/learn_more/reasoning_effort`.

### Front matter and page shape

Every page starts with:

```markdown
---
layout: default
title: Reasoning Effort
nav_order: 6.8
description: "Set how much a model reasons before it answers, per model, per class, or per call"
---

{% include table-of-contents.md %}

# Reasoning Effort
```

- `nav_order` sets the page's position within its section. Check the siblings (`grep -n nav_order docs/_learn_more/*.md`) and use a decimal to slot between two pages rather than renumbering them.
- `description` is one sentence, used in search results and link previews.
- The table-of-contents include builds the page's contents box from its headings.

### Links

- Between pages, use relative links without `.html`: `[model tools](../key_raif_concepts/model_tools)` from another collection, `[agents](agents)` within the same one, with an anchor where useful (`../getting_started/setup#openai`).
- Do not link to `docs.raif.ai` from inside the site; use relative links so local previews and the deployed site both work.
- From outside the site (`README.md`, `CHANGELOG.md`, error messages), use the full `https://docs.raif.ai/...` URL.

### Screenshots

Screenshots live in `docs/assets/images/screenshots/` with kebab-case names (`admin-tasks-index.png`). Take them from the dummy app (`bin/rails server` from the repo root, admin at `/raif/admin`) with realistic, non-sensitive data, at a size where text is readable. Embed them with the bordered style the site uses:

```markdown
![Tasks index](../assets/images/screenshots/admin-tasks-index.png){:class="img-border"}
```

Alt text describes what the screenshot shows. Replace an outdated screenshot when a change alters the page it shows.

## Preview and Build

From the repo root:

```bash
bin/docs        # installs the docs gems if needed, then serves at http://127.0.0.1:4000/raif/
```

The site has its own `docs/Gemfile`, separate from the gem's. The deploy workflow builds it on Ruby 3.4. Before finishing, run the build the deploy runs:

```bash
cd docs && bundle install && bundle exec jekyll build
```

The theme prints many Sass deprecation warnings; they are expected. A Liquid error, a front matter error, or a non-zero exit is not. Jekyll does not check links, so open each page you changed in the served site and follow its new links and anchors.

The site deploys from `main` when a change under `docs/` merges (`.github/workflows/build-deploy-docs.yml`). The API reference at `/api` is generated from YARD comments at deploy time and is not part of this skill.
