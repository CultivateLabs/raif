# frozen_string_literal: true

module Raif
  module Evals
    module CliJudges
      class Claude < Base
        NOT_SIGNED_IN = /not logged in|please run \/login|invalid api key|authentication|oauth/i
        USAGE_LIMITED = /usage limit|limit reached|hit your limit/i
        RATE_LIMITED = /rate limit|overloaded|429/i

        def self.models
          [
            { key: :claude_cli_opus_5_5, api_name: "claude-opus-5-5", display_name: "Claude 5.5 Opus (claude CLI)", effort: "high" },
            { key: :claude_cli_sonnet_5_5, api_name: "claude-sonnet-5-5", display_name: "Claude 5.5 Sonnet (claude CLI)", effort: "high" }
          ]
        end

        def self.executable = "claude"

        # The login a headless or container setup passes in the environment (`claude setup-token`).
        def self.kept_env = ["CLAUDE_CODE_OAUTH_TOKEN"]

        # The oldest version the flags in #argv were checked against.
        def self.minimum_version = "2.1.334"

      private

        def perform_cli_call(prompt:, system_prompt:, schema:, dir:)
          system_prompt_path = File.join(dir, "system_prompt.md")
          File.write(system_prompt_path, system_prompt)
          stdout, stderr, status = run_process(argv(system_prompt_path, schema), dir:, stdin: prompt)

          events = json_lines(stdout)
          result = events.reverse.find { |event| event["type"] == "result" }
          # A rejected rate_limit_event names the account's usage window (five_hour, seven_day, ...).
          rejected = events.any? { |event| event["type"] == "rate_limit_event" && event.dig("rate_limit_info", "status") == "rejected" }
          message = result&.dig("result").presence || stderr

          if result.nil? || result["is_error"] || !status.success?
            raise Raif::Errors::CliJudgeUsageLimitError, "claude: #{excerpt(message)}" if rejected || message.to_s.match?(USAGE_LIMITED)
            raise Raif::Errors::CliJudgeRateLimitError, "claude: #{excerpt(message)}" if message.to_s.match?(RATE_LIMITED)
            if message.to_s.match?(NOT_SIGNED_IN)
              raise Raif::Errors::CliJudgeNotSignedInError,
                "claude is not signed in: run `claude` and /login (#{excerpt(message)})"
            end

            raise Raif::Errors::CliJudgeFailedError, "claude exited #{status.exitstatus}: #{excerpt(message)}"
          end

          usage = result["usage"] || {}
          prompt_tokens = usage.values_at("input_tokens", "cache_creation_input_tokens",
            "cache_read_input_tokens").compact.sum if usage["input_tokens"]
          Result.new(data: result["structured_output"], prompt_tokens:, completion_tokens: usage["output_tokens"],
            cache_read_input_tokens: usage["cache_read_input_tokens"], cache_creation_input_tokens: usage["cache_creation_input_tokens"])
        end

        # No setting sources, hooks, memory or MCP servers: the operator's own settings would add
        # tools, permissions and context to every judge call.
        def argv(system_prompt_path, schema)
          [
            self.class.executable, "-p",
            "--model", api_name, "--effort", effort,
            "--system-prompt-file", system_prompt_path,
            "--json-schema", JSON.generate(schema),
            "--output-format", "stream-json", "--verbose",
            "--tools", "",
            "--setting-sources", "",
            "--settings", JSON.generate("disableAllHooks" => true, "autoMemoryEnabled" => false),
            "--strict-mcp-config", "--mcp-config", JSON.generate("mcpServers" => {}),
            "--no-session-persistence",
            "--permission-mode", "dontAsk"
          ]
        end
      end
    end
  end
end
