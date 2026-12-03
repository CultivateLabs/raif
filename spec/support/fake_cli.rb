# frozen_string_literal: true

require "fileutils"
require "tmpdir"

# A stand-in for a coding-agent CLI. It records its argv, environment and stdin, prints a canned
# stdout and exits with a canned status. `--version` prints the given version.
class FakeCli
  attr_reader :dir

  def initialize(version:)
    @dir = Dir.mktmpdir("raif-fake-cli")
    File.write(File.join(dir, "version"), version)
    respond(stdout: "")
    File.write(executable, <<~SH)
      #!/bin/sh
      DIR="#{dir}"
      if [ "$1" = "--version" ]; then
        if [ -f "$DIR/version_sleep" ]; then sleep "$(cat "$DIR/version_sleep")"; fi
        cat "$DIR/version"; exit 0
      fi
      : > "$DIR/argv"
      for arg in "$@"; do printf '%s\\0' "$arg" >> "$DIR/argv"; done
      env > "$DIR/env"
      if [ -f "$DIR/sleep_before_stdin" ]; then sleep "$(cat "$DIR/sleep_before_stdin")"; fi
      cat > "$DIR/stdin"
      prev=""
      for arg in "$@"; do
        if [ "$prev" = "-o" ] && [ -f "$DIR/output_file" ]; then cp "$DIR/output_file" "$arg"; fi
        if [ "$prev" = "--system-prompt-file" ]; then cp "$arg" "$DIR/system_prompt"; fi
        prev="$arg"
      done
      if [ -f "$DIR/sleep" ]; then sleep "$(cat "$DIR/sleep")"; fi
      cat "$DIR/stdout"
      cat "$DIR/stderr" >&2
      if [ -f "$DIR/orphan" ]; then sleep "$(cat "$DIR/orphan")" & fi
      exit "$(cat "$DIR/exit")"
    SH
    FileUtils.chmod("+x", executable)
  end

  def executable
    File.join(dir, "cli")
  end

  # output_file: what the CLI writes to the path after -o (codex), or nil for no file.
  # orphan_seconds: leave a child running that holds stdout and stderr open after the CLI exits.
  def respond(stdout:, stderr: "", exit_status: 0, output_file: nil, sleep_seconds: nil, sleep_before_stdin: nil, orphan_seconds: nil)
    File.write(File.join(dir, "stdout"), stdout)
    File.write(File.join(dir, "stderr"), stderr)
    File.write(File.join(dir, "exit"), exit_status.to_s)
    output_file.nil? ? FileUtils.rm_f(File.join(dir, "output_file")) : File.write(File.join(dir, "output_file"), output_file)
    sleep_seconds.nil? ? FileUtils.rm_f(File.join(dir, "sleep")) : File.write(File.join(dir, "sleep"), sleep_seconds.to_s)
    orphan_seconds.nil? ? FileUtils.rm_f(File.join(dir, "orphan")) : File.write(File.join(dir, "orphan"), orphan_seconds.to_s)
    if sleep_before_stdin.nil?
      FileUtils.rm_f(File.join(dir, "sleep_before_stdin"))
    else
      File.write(File.join(dir, "sleep_before_stdin"), sleep_before_stdin.to_s)
    end
  end

  def stall_version(seconds)
    File.write(File.join(dir, "version_sleep"), seconds.to_s)
  end

  def called?
    File.exist?(File.join(dir, "argv"))
  end

  def argv
    File.read(File.join(dir, "argv")).split("\0")
  end

  def stdin
    File.read(File.join(dir, "stdin"))
  end

  def system_prompt
    File.read(File.join(dir, "system_prompt"))
  end

  def env_names
    File.read(File.join(dir, "env")).lines.map { |line| line.split("=", 2).first }
  end

  def cleanup
    FileUtils.rm_rf(dir)
  end
end
