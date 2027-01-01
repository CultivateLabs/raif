# frozen_string_literal: true

require "rails_helper"

RSpec.describe Raif::Evals::CliJudges::Claude do
  let(:cli) { FakeCli.new(version: "2.1.334 (Claude Code)") }
  let(:judgment) { { "passes" => true, "reasoning" => "It is in English.", "confidence" => 0.9 } }

  def result_event(**attributes)
    {
      "type" => "result",
      "is_error" => false,
      "result" => JSON.generate(judgment),
      "structured_output" => judgment,
      "usage" => { "input_tokens" => 10, "cache_creation_input_tokens" => 1000, "cache_read_input_tokens" => 5, "output_tokens" => 40 }
    }.merge(attributes)
  end

  def stream(*events)
    events.map { |event| JSON.generate(event) }.join("\n") + "\n"
  end

  def expect_failure(error_class, message = //)
    task = run_judge
    expect(task).to be_failed
    completion = Raif::ModelCompletion.last
    expect(completion.failure_error).to eq(error_class.name)
    expect(completion.failure_reason).to match(message)
    completion
  end

  def run_judge(model_key = :claude_cli_sonnet_5_5)
    Raif::Evals::LlmJudges::Binary.run(
      content_to_judge: "Hello there.",
      criteria: "The content is written in English.",
      llm_model_key: model_key
    )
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

  it "judges through the CLI and records the structured output, tokens and a zero cost" do
    cli.respond(stdout: stream({ "type" => "system", "subtype" => "init" }, result_event))

    task = run_judge

    expect(task).to be_completed
    expect(task.passes?).to be(true)
    expect(task.judgment_reasoning).to eq("It is in English.")
    completion = task.raif_model_completion
    expect(completion.prompt_tokens).to eq(1015)
    expect(completion.completion_tokens).to eq(40)
    expect(completion.total_cost).to eq(0)
    expect(completion.cache_read_input_tokens).to eq(5)
    expect(completion.cache_creation_input_tokens).to eq(1000)
    expect(completion.temperature).to be_nil
  end

  it "sends the prompt on stdin and turns off tools, settings, hooks, MCP servers and session persistence" do
    cli.respond(stdout: stream(result_event))

    run_judge

    expect(cli.stdin).to include("Hello there.")
    expect(cli.argv.join(" ")).not_to include("Hello there.")
    argv = cli.argv
    expect(argv.each_cons(2)).to include(["--model", "claude-sonnet-5-5"], ["--effort", "high"], ["--tools", ""], ["--setting-sources", ""])
    expect(argv).to include("--strict-mcp-config", "--no-session-persistence")
    expect(JSON.parse(argv[argv.index("--settings") + 1])).to eq("disableAllHooks" => true, "autoMemoryEnabled" => false)
    expect(JSON.parse(argv[argv.index("--json-schema") + 1])["required"]).to eq(["passes", "reasoning", "confidence"])
  end

  it "gives the CLI the judge's system prompt" do
    cli.respond(stdout: stream(result_event))

    run_judge

    expect(cli.system_prompt).to start_with("You are an expert evaluator")
  end

  it "keeps provider keys and the parent Claude Code session out of the CLI's environment" do
    cli.respond(stdout: stream(result_event))
    stub_const("ENV", ENV.to_h.merge(
      "ANTHROPIC_API_KEY" => "x", "OPENAI_API_KEY" => "x", "CLAUDECODE" => "1", "CLAUDE_CODE_ENTRYPOINT" => "cli",
      "GITHUB_TOKEN" => "x", "SOME_SERVICE_SECRET" => "x", "RAIF_KEEP_ME" => "1", "CLAUDE_CODE_OAUTH_TOKEN" => "x"
    ))

    run_judge

    expect(cli.env_names).not_to include("ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "GITHUB_TOKEN",
      "SOME_SERVICE_SECRET")
    expect(cli.env_names).to include("RAIF_KEEP_ME", "PATH", "CLAUDE_CODE_OAUTH_TOKEN")
  end

  it "refuses a call whose source is not an LLM judge, before starting the CLI" do
    llm = Raif.llm(:claude_cli_sonnet_5_5)

    expect do
      llm.chat(message: "Hello", response_format: :json, source: Raif::TestTask.new(creator: FB.create(:raif_test_user)))
    end.to raise_error(Raif::Errors::CliJudgeSourceError, /only serves Raif::Evals::LlmJudge/)
    expect(cli).not_to be_called
  end

  it "says how to sign in when the CLI is signed out" do
    cli.respond(stdout: stream(result_event("is_error" => true, "result" => "Not logged in · Please run /login", "structured_output" => nil)),
      exit_status: 1)

    expect_failure(Raif::Errors::CliJudgeNotSignedInError, /run `claude` and \/login/)
  end

  it "does not retry once the account's usage limit is reached" do
    limited = stream(
      { "type" => "rate_limit_event", "rate_limit_info" => { "status" => "rejected", "rateLimitType" => "five_hour" } },
      result_event("is_error" => true, "result" => "You've hit your limit", "structured_output" => nil)
    )
    cli.respond(stdout: limited, exit_status: 1)
    allow(Raif.config).to receive(:llm_request_max_retries).and_return(1)

    expect(expect_failure(Raif::Errors::CliJudgeUsageLimitError).retry_count).to eq(0)
  end

  it "retries a throttled call" do
    cli.respond(stdout: stream(result_event("is_error" => true, "result" => "API Error: 529 Overloaded", "structured_output" => nil)),
      exit_status: 1)
    allow(Raif.config).to receive(:llm_request_max_retries).and_return(1)

    expect(expect_failure(Raif::Errors::CliJudgeRateLimitError).retry_count).to eq(1)
  end

  it "kills a CLI that runs past the timeout" do
    cli.respond(stdout: stream(result_event), sleep_seconds: 30)
    allow(Raif.config).to receive_messages(evals_cli_judge_timeout: 1, llm_request_max_retries: 0)

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect_failure(Raif::Errors::CliJudgeTimeoutError, /timed out after 1s/)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
  end

  it "times out a CLI that hangs before reading a prompt larger than the pipe buffer" do
    cli.respond(stdout: stream(result_event), sleep_before_stdin: 30)
    allow(Raif.config).to receive_messages(evals_cli_judge_timeout: 1, llm_request_max_retries: 0)

    # Not through a judge run, which saves the prompt: MySQL's text columns hold less than this.
    judge = Raif::Evals::LlmJudges::Binary.create!(llm_model_key: :claude_cli_sonnet_5_5)

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { judge.llm.chat(message: "x" * 200_000, response_format: :json, source: judge) }
      .to raise_error(Raif::Errors::CliJudgeTimeoutError)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
  end

  it "times out a CLI that exits but leaves a child holding its output open" do
    cli.respond(stdout: stream(result_event), orphan_seconds: 30)
    allow(Raif.config).to receive_messages(evals_cli_judge_timeout: 1, llm_request_max_retries: 0)

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect_failure(Raif::Errors::CliJudgeTimeoutError)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
  end

  it "times out a version check that hangs" do
    cli.stall_version(30)
    allow(Raif.config).to receive_messages(evals_cli_judge_timeout: 1, llm_request_max_retries: 0)

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect_failure(Raif::Errors::CliJudgeTimeoutError)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
    expect(cli).not_to be_called
  end

  it "fails when the CLI finishes without structured output" do
    cli.respond(stdout: stream(result_event("structured_output" => nil)))

    expect_failure(Raif::Errors::CliJudgeFailedError, /no structured output/)
  end

  it "rejects structured output that breaks the schema's constraints" do
    cli.respond(stdout: stream(result_event("structured_output" => judgment.merge("confidence" => 7))))

    expect_failure(Raif::Errors::InvalidJsonResponseError)
  end

  it "refuses a CLI older than the version its flags were checked against" do
    File.write(File.join(cli.dir, "version"), "2.0.1 (Claude Code)")

    expect_failure(Raif::Errors::CliJudgeUnavailableError, /2.1.334 or later/)
    expect(cli).not_to be_called
  end
end
