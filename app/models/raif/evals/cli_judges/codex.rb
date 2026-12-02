# frozen_string_literal: true

module Raif
  module Evals
    module CliJudges
      class Codex < Base
        NOT_SIGNED_IN = /not logged in|codex login|401|unauthorized|authentication/i
        USAGE_LIMITED = /usage limit|quota|hit your limit/i
        RATE_LIMITED = /rate limit|429|too many requests/i
        # Features that give the model tools or add their instructions to the prompt.
        DISABLED_FEATURES = %w[apps plugins multi_agent shell_tool unified_exec image_generation browser_use computer_use hooks skill_search].freeze

        def self.models
          [
            { key: :codex_cli_gpt_6_2_sol, api_name: "gpt-6.2-sol", display_name: "GPT-6.2 Sol (codex CLI)", effort: "high" }
          ]
        end

        def self.executable = "codex"

        # The oldest version the flags in #argv were checked against.
        def self.minimum_version = "0.172.0"

      private

        def perform_cli_call(prompt:, system_prompt:, schema:, dir:)
          paths = { instructions: File.join(dir, "instructions.md"), schema: File.join(dir, "schema.json"), output: File.join(dir, "output.json") }
          File.write(paths[:instructions], system_prompt)
          File.write(paths[:schema], JSON.generate(schema))
          stdout, stderr, status = run_process(argv(paths), dir:, stdin: prompt)

          events = json_lines(stdout)
          ensure_instructions_applied!(events)
          completed = events.reverse.find { |event| event["type"] == "turn.completed" }

          # A top-level "error" event can be a reconnect that later succeeds, so it is only the
          # reason when the turn did not complete.
          if completed.nil? || !status.success? || !File.exist?(paths[:output])
            message = events.find { |event| event["type"] == "turn.failed" }&.dig("error", "message").presence ||
              events.reverse.find { |event| event["type"] == "error" }&.dig("message").presence || stderr
            raise Raif::Errors::CliJudgeUsageLimitError, "codex: #{excerpt(message)}" if message.to_s.match?(USAGE_LIMITED)
            raise Raif::Errors::CliJudgeRateLimitError, "codex: #{excerpt(message)}" if message.to_s.match?(RATE_LIMITED)
            raise Raif::Errors::CliJudgeNotSignedInError,
              "codex is not signed in: run `codex login` (#{excerpt(message)})" if message.to_s.match?(NOT_SIGNED_IN)

            raise Raif::Errors::CliJudgeFailedError, "codex exited #{status.exitstatus}: #{excerpt(message)}"
          end

          usage = completed["usage"] || {}
          data = begin
            JSON.parse(File.read(paths[:output]))
          rescue JSON::ParserError => e
            raise Raif::Errors::CliJudgeFailedError, "codex wrote output that is not JSON: #{e.message}"
          end
          Result.new(data:, prompt_tokens: usage["input_tokens"], completion_tokens: usage["output_tokens"],
            cache_read_input_tokens: usage["cached_input_tokens"])
        end

        # Codex reports a config key it does not recognise as an error item and carries on with its
        # built-in instructions, which would judge without the judge's system prompt.
        def ensure_instructions_applied!(events)
          ignored = events.any? do |event|
            event.dig("item", "type") == "error" && event.dig("item", "message").to_s.include?("`model_instructions_file` is ignored")
          end
          return unless ignored

          raise Raif::Errors::CliJudgeFailedError, "codex ignored model_instructions_file, so the judge's system prompt was not used"
        end

        # --ignore-user-config drops the operator's config.toml, MCP servers included. The prompt is
        # read from stdin ("-"), keeping eval content out of argv.
        def argv(paths)
          [
            self.class.executable, "exec",
            "--ignore-user-config", "--ephemeral", "--skip-git-repo-check",
            "-s", "read-only",
            *DISABLED_FEATURES.flat_map { |feature| ["--disable", feature] },
            "-c", 'web_search="disabled"',
            "-m", api_name,
            "-c", "model_reasoning_effort=#{JSON.generate(effort)}",
            "-c", "model_instructions_file=#{JSON.generate(paths[:instructions])}",
            "--output-schema", paths[:schema],
            "-o", paths[:output],
            "--json",
            "-"
          ]
        end
      end
    end
  end
end
