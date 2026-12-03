# frozen_string_literal: true

require "open3"
require "tmpdir"

module Raif
  module Evals
    module CliJudges
      # An LLM judge that runs through a coding-agent CLI the developer has signed in locally, rather
      # than a provider API key. Registered only when Raif.config.evals_cli_judges_enabled is set.
      #
      # Each call is one fresh, single-turn CLI process with no tools, run in an empty temporary
      # directory so no project instructions, settings or hooks are picked up.
      class Base < Raif::Llm
        include Raif::Concerns::Llms::NativeJsonResponseValidation

        Result = Struct.new(:data, :prompt_tokens, :completion_tokens, :cache_read_input_tokens, :cache_creation_input_tokens,
          keyword_init: true)

        # Provider keys would make a CLI bill an API account instead of using its own login, and the
        # variables of a Claude Code session that starts an eval run would make the child join it.
        STRIPPED_ENV = /
          \A(ANTHROPIC_|OPENAI_|XAI_|CODEX_API_KEY\z|GH_|GITHUB_|BUNDLE_|RUBYOPT\z|RUBYLIB\z|
          CLAUDECODE\z|CLAUDE_PID\z|CLAUDE_EFFORT\z|CLAUDE_CODE_)|
          (SECRET|TOKEN|PASSWORD|API_KEY|CREDENTIAL)
        /xi

        class << self
          def eval_judge_only?
            true
          end

          # Each entry is a model config for Raif.register_llm, plus the effort the CLI is run at.
          def models
            raise NotImplementedError, "#{name} must define .models"
          end

          def executable
            raise NotImplementedError, "#{name} must define .executable"
          end

          def minimum_version
            raise NotImplementedError, "#{name} must define .minimum_version"
          end

          # Variables STRIPPED_ENV would remove that this CLI needs, such as a login token.
          def kept_env
            []
          end

          attr_accessor :version_checked

          def llm_configs
            models.map do |model|
              {
                key: model.fetch(:key),
                api_name: model.fetch(:api_name),
                display_name: model.fetch(:display_name),
                input_token_cost: 0,
                output_token_cost: 0,
                supports_native_tool_use: false,
                model_provider_settings: { supports_temperature: false, effort: model.fetch(:effort) }
              }
            end
          end

          def reset_version_check!
            self.version_checked = false
          end
        end

        def perform_model_completion!(model_completion)
          unless model_completion.source.is_a?(Raif::Evals::LlmJudge)
            raise Raif::Errors::CliJudgeSourceError,
              "#{key} only serves Raif::Evals::LlmJudge tasks, not #{model_completion.source_type || "a call with no source"}"
          end

          schema = model_completion.json_response_schema
          unless model_completion.response_format_json? && schema.present?
            raise Raif::Errors::CliJudgeSourceError, "#{key} needs a JSON response format with a response schema"
          end

          result = Dir.mktmpdir("raif-cli-judge") do |dir|
            check_version!(dir)
            perform_cli_call(prompt: prompt_from(model_completion), system_prompt: model_completion.system_prompt.to_s, schema:, dir:)
          end

          unless result.data.is_a?(Hash)
            raise Raif::Errors::CliJudgeFailedError, "#{self.class.executable} returned no structured output"
          end

          model_completion.raw_response = JSON.generate(result.data)
          model_completion.response_finish_reason = "stop"
          model_completion.prompt_tokens = result.prompt_tokens
          model_completion.completion_tokens = result.completion_tokens
          model_completion.cache_read_input_tokens = result.cache_read_input_tokens
          model_completion.cache_creation_input_tokens = result.cache_creation_input_tokens
          # The CLIs take no temperature, so the judge's requested one was never sent.
          model_completion.temperature = nil
          if result.prompt_tokens || result.completion_tokens
            model_completion.total_tokens = result.prompt_tokens.to_i + result.completion_tokens.to_i
          end
          model_completion.save!
          validate_native_json_response!(model_completion)
          model_completion
        end

        # Plain strings only: a judge sends text, and image or file inputs have no CLI equivalent here.
        def format_messages(messages)
          messages.map do |message|
            content = message["content"] || message[:content]
            unless content.is_a?(String)
              raise Raif::Errors::UnsupportedFeatureError, "#{key} accepts text message content only"
            end

            { "role" => (message["role"] || message[:role]).to_s, "content" => content }
          end
        end

      private

        def perform_cli_call(prompt:, system_prompt:, schema:, dir:)
          raise NotImplementedError, "#{self.class.name} must implement #perform_cli_call"
        end

        def effort
          provider_settings.fetch(:effort)
        end

        # Checked once per process: a CLI too old for the flags the adapter passes fails every call
        # the same way, and the message should say why.
        def check_version!(dir)
          return if self.class.version_checked

          executable = self.class.executable
          output, error, status = run_process([executable, "--version"], dir:)
          found = "#{output}#{error}"[/\d+\.\d+\.\d+/]
          minimum = self.class.minimum_version
          unless status.success? && found && Gem::Version.new(found) >= Gem::Version.new(minimum)
            raise Raif::Errors::CliJudgeUnavailableError,
              "#{executable} #{minimum} or later is required for #{self.class.name} (found #{found || "none"})"
          end

          self.class.version_checked = true
        end

        def retriable_exceptions
          super + [Raif::Errors::CliJudgeRateLimitError, Raif::Errors::CliJudgeTimeoutError]
        end

        def use_native_structured_outputs?(_model_completion)
          true
        end

        def prompt_from(model_completion)
          messages = model_completion.messages
          unless messages.size == 1 && messages.first["role"] == "user"
            raise Raif::Errors::UnsupportedFeatureError, "#{key} takes a single user message"
          end

          messages.first["content"]
        end

        # Runs argv in its own process group, so a timeout or an interrupted eval worker kills the CLI
        # and anything it started. Returns [stdout, stderr, Process::Status].
        def run_process(argv, dir:, stdin: nil, env: {})
          timeout = Raif.config.evals_cli_judge_timeout
          child_env = child_env(env)
          Open3.popen3(child_env, *argv, chdir: dir, pgroup: true, unsetenv_others: true) do |input, output, error, wait|
            readers = [output, error].map do |io|
              Thread.new do
                io.read
              rescue IOError
                "" # closed when popen3 exits after a timeout
              end
            end
            # Written from a thread so the timeout covers it: a prompt larger than the pipe buffer
            # blocks the write until the CLI reads, and a CLI that hangs first never does.
            writer = Thread.new do
              input.write(stdin) if stdin
            rescue Errno::EPIPE, IOError
              nil # the CLI exited or was killed before reading its prompt; its output says why
            ensure
              input.close unless input.closed?
            end
            deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
            finished = false
            begin
              # The pipes close when every process holding them exits, which can be after the CLI
              # itself if it left a child running, so the reads are held to the same deadline.
              finished = wait.join(timeout) && readers.all? { |reader| reader.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) }
            ensure
              kill_group(wait) unless finished
              writer.join
            end
            raise Raif::Errors::CliJudgeTimeoutError, "#{argv.first} timed out after #{timeout}s" unless finished

            [readers[0].value, readers[1].value, wait.value]
          end
        rescue Errno::ENOENT
          raise Raif::Errors::CliJudgeUnavailableError, "#{argv.first} is not installed or not on PATH"
        end

        def child_env(extra)
          kept = self.class.kept_env
          ENV.to_h.reject { |name, _| !kept.include?(name) && name.match?(STRIPPED_ENV) }.merge(extra)
        end

        # Waits on the group, not the CLI: a child it left behind keeps the group (and the pipes) alive.
        def kill_group(wait)
          Process.kill("-TERM", wait.pid)
          20.times do
            Process.kill(0, -wait.pid)
            sleep 0.1
          end
          Process.kill("-KILL", wait.pid)
        rescue Errno::ESRCH, Errno::EPERM
          nil
        end

        def json_lines(text)
          text.each_line.filter_map do |line|
            JSON.parse(line)
          rescue JSON::ParserError
            nil
          end
        end

        def excerpt(text)
          text.to_s.strip.slice(0, 300)
        end
      end
    end
  end
end
