# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Evals::CliJudges::Codex do
  let(:cli) { FakeCli.new(version: "codex-cli 0.172.0") }
  let(:judgment) { { "passes" => false, "reasoning" => "It is in French.", "confidence" => 1.0 } }
  let(:completed) { { "type" => "turn.completed", "usage" => { "input_tokens" => 12_000, "cached_input_tokens" => 3_000, "output_tokens" => 46 } } }

  def stream(*events)
    events.map { |event| JSON.generate(event) }.join("\n") + "\n"
  end

  def run_judge
    Raif::Evals::LlmJudges::Binary.run(
      content_to_judge: "Bonjour.",
      criteria: "The content is written in English.",
      llm_model_key: :codex_cli_gpt_6_2_sol
    )
  end

  def expect_failure(error_class, message = //)
    task = run_judge
    expect(task).to be_failed
    completion = Raif::ModelCompletion.last
    expect(completion.failure_error).to eq(error_class.name)
    expect(completion.failure_reason).to match(message)
    completion
  end

  before do
    Raif::Evals::CliJudges.register!
    described_class.reset_version_check!
    allow(described_class).to receive(:executable).and_return(cli.executable)
    allow(Raif.config).to receive(:llm_api_requests_enabled).and_return(true)
    allow(Raif::Utils::TransientRetry).to receive(:sleep_for)
  end

  after do
    cli.cleanup
    Raif::Evals::CliJudges.adapters.flat_map(&:models).each { |model| Raif.llm_registry.delete(model[:key]) }
  end

  it "judges through the CLI, reading the answer from its output file" do
    cli.respond(stdout: stream({ "type" => "thread.started" }, completed), output_file: JSON.generate(judgment))

    task = run_judge

    expect(task).to be_completed
    expect(task.passes?).to be(false)
    completion = task.raif_model_completion
    expect(completion.prompt_tokens).to eq(12_000)
    expect(completion.completion_tokens).to eq(46)
    expect(completion.total_cost).to eq(0)
    expect(completion.cache_read_input_tokens).to eq(3_000)
  end

  it "does not pass the claude CLI's login token to codex" do
    cli.respond(stdout: stream(completed), output_file: JSON.generate(judgment))
    stub_const("ENV", ENV.to_h.merge("CLAUDE_CODE_OAUTH_TOKEN" => "x", "OPENAI_API_KEY" => "x"))

    run_judge

    expect(cli.env_names).not_to include("CLAUDE_CODE_OAUTH_TOKEN", "OPENAI_API_KEY")
  end

  it "reads the prompt from stdin, ignores the user's config and passes the judge's instructions and schema" do
    cli.respond(stdout: stream(completed), output_file: JSON.generate(judgment))

    run_judge

    expect(cli.stdin).to include("Bonjour.")
    argv = cli.argv
    expect(argv.last).to eq("-")
    expect(argv.join(" ")).not_to include("Bonjour.")
    expect(argv).to include("--ignore-user-config", "--ephemeral", "--json")
    expect(argv.each_cons(2)).to include(["-m", "gpt-6.2-sol"], ["-s", "read-only"], ["--disable", "shell_tool"], ["-c", 'web_search="disabled"'])
    expect(argv).to include(a_string_matching(/\Amodel_instructions_file=".+instructions\.md"\z/), 'model_reasoning_effort="high"')
    expect(argv[argv.index("--output-schema") + 1]).to end_with("schema.json")
  end

  it "fails rather than judge without the system prompt when codex ignores model_instructions_file" do
    ignored = { "type" => "item.completed",
                "item" => { "type" => "error", "message" => "session-flags: `model_instructions_file` is ignored." } }
    cli.respond(stdout: stream(ignored, completed), output_file: JSON.generate(judgment))

    expect_failure(Raif::Errors::CliJudgeFailedError, /ignored model_instructions_file/)
  end

  it "does not fail on an error event when the turn still completes" do
    cli.respond(stdout: stream({ "type" => "error", "message" => "Reconnecting... 1/5" }, completed), output_file: JSON.generate(judgment))

    expect(run_judge).to be_completed
  end

  it "says how to sign in when the CLI is signed out" do
    cli.respond(stdout: stream({ "type" => "turn.failed", "error" => { "message" => "401 Unauthorized" } }), exit_status: 1)

    expect_failure(Raif::Errors::CliJudgeNotSignedInError, /codex login/)
  end

  it "does not retry once the account's usage limit is reached" do
    cli.respond(stdout: stream({ "type" => "turn.failed", "error" => { "message" => "You've hit your usage limit" } }), exit_status: 1)
    allow(Raif.config).to receive(:llm_request_max_retries).and_return(1)

    expect(expect_failure(Raif::Errors::CliJudgeUsageLimitError).retry_count).to eq(0)
  end

  it "retries a throttled call" do
    cli.respond(stdout: stream({ "type" => "turn.failed", "error" => { "message" => "429 Too Many Requests" } }), exit_status: 1)
    allow(Raif.config).to receive(:llm_request_max_retries).and_return(1)

    expect(expect_failure(Raif::Errors::CliJudgeRateLimitError).retry_count).to eq(1)
  end

  it "fails when the turn completes without an output file" do
    cli.respond(stdout: stream(completed))

    expect_failure(Raif::Errors::CliJudgeFailedError, /codex exited 0/)
  end
end
