# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require_relative "../../lib/raif/evals_database"

worktree_script = Module.new
load File.expand_path("../../bin/worktree", __dir__), worktree_script

RSpec.describe "bin/worktree" do
  subject(:worktree) do
    Class.new do
      include worktree_script
      public :db_prefix_for, :isolation_env, :render_envrc_local, :next_free_slot, :allocate, :prune_missing, :release,
        :cmd_teardown, :copy_local_files, :write_envrc, :database_exists?, :rails_env, :link_node_modules, :cmd_env,
        :prepare_env, :worktree_databases, :cmd_add
    end.new
  end

  describe "db_prefix_for" do
    it "keeps every derived database name inside Postgres's 63-byte identifier limit" do
      prefix = worktree.db_prefix_for("/Users/me/worktrees/feature-1234-#{"a" * 120}")

      expect("#{prefix}_development".bytesize).to be <= 63
      expect("#{prefix}_raif_evals_999".bytesize).to be <= 63
    end

    # A longer evals name would be shortened by Raif::EvalsDatabase, and teardown would not match it.
    it "leaves the evals database name room for Raif's reserved worker suffix" do
      prefix = worktree.db_prefix_for("/Users/me/worktrees/feature-1234-#{"a" * 120}")

      expect("#{prefix}_raif_evals".bytesize + Raif::EvalsDatabase::WORKER_SUFFIX_RESERVED_BYTES).to be <= 63
    end

    it "gives two checkouts with the same directory name different databases" do
      expect(worktree.db_prefix_for("/a/feature-1")).not_to eq(worktree.db_prefix_for("/b/feature-1"))
    end
  end

  describe "render_envrc_local" do
    let(:env) { worktree.isolation_env(slot: 2, db_prefix: "raifwt_x_abc123") }

    it "puts the isolation block after the main checkout's settings so it wins" do
      content = worktree.render_envrc_local("export PORT=3000\n", env)

      expect(content.index("PORT=3000")).to be < content.index("PORT=3302")
      expect(content).to include("export RAIF_DB_PREFIX=raifwt_x_abc123", "export RAIF_WORKTREE=1", "unset DATABASE_URL PRIMARY_DATABASE_URL")
    end

    it "rebuilds the whole file from the main checkout's settings, and says so at the top" do
      worktree_file = worktree.render_envrc_local("export FOO=1\n", env).sub("export FOO=1", "export FOO=1\nexport MINE=1")

      rebuilt = worktree.render_envrc_local("export FOO=1\n", env)

      expect(rebuilt).not_to include("MINE")
      expect(rebuilt.lines.first).to start_with("# Rebuilt by `bin/worktree setup`")
      expect(worktree_file).to include("MINE")
    end

    it "replaces an earlier isolation block rather than stacking a second one" do
      once = worktree.render_envrc_local("export FOO=1\n", env)
      twice = worktree.render_envrc_local(once, env)

      expect(twice).to eq(once)
    end
  end

  describe "write_envrc" do
    let(:env) { worktree.isolation_env(slot: 1, db_prefix: "raifwt_x_abc123") }
    let(:allowed) { [] }
    let(:dirs) { Array.new(3) { Dir.mktmpdir } }
    let(:main) { dirs[0] }

    before do
      calls = allowed
      worktree.define_singleton_method(:command?) { |_name| true }
      worktree.define_singleton_method(:run!) { |*cmd, **| calls << cmd.last if cmd.first(2) == ["direnv", "allow"] }
    end

    after { FileUtils.rm_rf(dirs) }

    it "copies the main checkout's .envrc and makes it load .envrc.local last" do
      sourcing, plain = dirs[1], dirs[2]
      File.write(File.join(main, ".envrc"), "source_env .envrc.local\nexport PORT=3000\n")
      worktree.write_envrc(sourcing, main, env)
      File.write(File.join(main, ".envrc"), "export A=1\n")
      worktree.write_envrc(plain, main, env)

      expect(File.read(File.join(sourcing, ".envrc")))
        .to eq("source_env .envrc.local\nexport PORT=3000\n\n[[ -f .envrc.local ]] && source_env .envrc.local\n")
      expect(File.read(File.join(plain, ".envrc"))).to eq("export A=1\n\n[[ -f .envrc.local ]] && source_env .envrc.local\n")
      expect(File.read(File.join(plain, ".envrc.local"))).to include("export PORT=3301")
      expect(allowed).to eq([sourcing, plain])
    end

    it "writes an .envrc that loads .envrc.local when the main checkout has none" do
      worktree.write_envrc(dirs[1], main, env)

      expect(File.read(File.join(dirs[1], ".envrc"))).to eq("[[ -f .envrc.local ]] && source_env .envrc.local\n")
    end

    it "leaves an existing .envrc for the developer to approve" do
      File.write(File.join(dirs[1], ".envrc"), "mine\n")

      worktree.write_envrc(dirs[1], main, env)

      expect(File.read(File.join(dirs[1], ".envrc"))).to eq("mine\n")
      expect(allowed).to be_empty
    end

    it "replaces a symlinked .envrc.local instead of writing through it" do
      File.write(File.join(main, ".envrc.local"), "export MAIN=1\n")
      File.symlink(File.join(main, ".envrc.local"), File.join(dirs[1], ".envrc.local"))

      worktree.write_envrc(dirs[1], main, env)

      expect(File.symlink?(File.join(dirs[1], ".envrc.local"))).to be(false)
      expect(File.read(File.join(main, ".envrc.local"))).to eq("export MAIN=1\n")
    end
  end

  describe "database_exists?" do
    it "refuses output other than 1 or nothing, so stray psql output cannot look like a missing database" do
      worktree.define_singleton_method(:psql_value) { |_sql| "Timing is on.\n1" }

      expect { worktree.database_exists?("x") }.to raise_error(worktree_script::WorktreeError, /Unexpected psql output/)
    end
  end

  describe "rails_env" do
    it "clears inherited database URLs and pins the schema file" do
      renv = worktree.rails_env("/wt", { "RAIF_DB_PREFIX" => "p" }, "test")

      expect(renv).to include("DATABASE_URL" => nil, "PRIMARY_DATABASE_URL" => nil, "SCHEMA" => "/wt/spec/dummy/db/schema.rb",
        "SCHEMA_FORMAT" => "ruby", "RAILS_ENV" => "test", "RAIF_DB_PREFIX" => "p")
    end
  end

  describe "cmd_env" do
    it "warns on stderr when an inherited database URL would win over the prefix" do
      worktree.define_singleton_method(:linked_worktree!) { |path| path }
      worktree.define_singleton_method(:main_checkout) { |_path| "/main" }
      worktree.define_singleton_method(:with_setup_lock) { |_root, &block| block.call }
      worktree.define_singleton_method(:prepare_env) { |_root, _main| [{}, { "PORT" => "3301" }] }
      stub_const("ENV", ENV.to_h.merge("DATABASE_URL" => "postgres://shared"))

      expect { worktree.cmd_env(["/wt"]) }.to output("PORT=3301\n").to_stdout.and output(/DATABASE_URL is set/).to_stderr
    end
  end

  describe "link_node_modules" do
    it "replaces a link that points somewhere other than the main checkout's node_modules" do
      main = Dir.mktmpdir
      root = Dir.mktmpdir
      ["package.json", "yarn.lock"].each { |f| [main, root].each { |d| File.write(File.join(d, f), "same") } }
      FileUtils.mkdir_p(File.join(main, "node_modules"))
      File.symlink("/moved/node_modules", File.join(root, "node_modules"))

      expect { worktree.link_node_modules(root, main) }.to output(/linked/).to_stdout

      expect(File.readlink(File.join(root, "node_modules"))).to eq(File.join(main, "node_modules"))
    ensure
      FileUtils.rm_rf([main, root].compact)
    end

    it "installs when the main checkout has no node_modules" do
      main = Dir.mktmpdir
      root = Dir.mktmpdir
      ["package.json", "yarn.lock"].each { |f| [main, root].each { |d| File.write(File.join(d, f), "same") } }
      commands = []
      worktree.define_singleton_method(:run!) { |*cmd, **| commands << cmd }

      expect { worktree.link_node_modules(root, main) }.to output(/installing/).to_stdout

      expect(commands).to eq([["yarn", "install", "--frozen-lockfile"]])
    ensure
      FileUtils.rm_rf([main, root].compact)
    end
  end

  describe "prepare_env" do
    it "takes no slot for a checkout whose database.yml ignores RAIF_DB_PREFIX" do
      registry = {}
      worktree.define_singleton_method(:with_registry) { |&block| block.call(registry) }
      worktree.define_singleton_method(:verify_database_targets!) { |_root, _env| raise worktree_script::WorktreeError, "Refusing" }

      expect { worktree.prepare_env("/wt/old", "/main") }.to raise_error(worktree_script::WorktreeError, /Refusing/)
      expect(registry).to be_empty
    end
  end

  describe "allocate" do
    it "skips taken slots and busy ports" do
      worktree.define_singleton_method(:port_free?) { |port| port != 3302 }
      registry = { "/other" => { "slot" => 1 } }

      entry = worktree.allocate(registry, "/wt/feature-1")

      expect(entry).to include("slot" => 3, "db_prefix" => worktree.db_prefix_for("/wt/feature-1"))
      expect(registry["/wt/feature-1"]).to eq(entry)
    end

    it "returns the existing entry for a registered checkout" do
      registry = { "/wt/feature-1" => { "slot" => 4 } }

      expect(worktree.allocate(registry, "/wt/feature-1")).to eq("slot" => 4)
    end
  end

  describe "prune_missing" do
    it "releases only the environments whose checkout is gone" do
      registry = { Dir.pwd => { "slot" => 1 }, "/no/such/worktree" => { "slot" => 2 } }
      released = []
      worktree.define_singleton_method(:with_registry) { |&block| block.call(registry) }
      worktree.define_singleton_method(:with_setup_lock) { |_root, &block| block.call }
      worktree.define_singleton_method(:release) { |path, _entry| released << path }

      worktree.prune_missing

      expect(released).to eq(["/no/such/worktree"])
    end
  end

  describe "release" do
    it "drops every database the prefix starts, parallel test and evals databases included" do
      queries = []
      commands = []
      worktree.define_singleton_method(:psql_value) do |sql|
        queries << sql
        "raifwt_x_abc123_development\nraifwt_x_abc123_test\nraifwt_x_abc123_test2\nraifwt_x_abc123_raif_evals_2\n"
      end
      worktree.define_singleton_method(:run!) { |*cmd, **| commands << cmd }
      worktree.define_singleton_method(:with_registry) { |&block| block.call({}) }

      expect { worktree.release("/wt/x", "slot" => 1, "db_prefix" => "raifwt_x_abc123") }.to output(/Released slot 1/).to_stdout

      expect(queries.first).to include("'^raifwt_x_abc123_'")
      expect(commands.select { |cmd| cmd.first == "dropdb" }.map(&:last))
        .to eq(%w[raifwt_x_abc123_development raifwt_x_abc123_test raifwt_x_abc123_test2 raifwt_x_abc123_raif_evals_2])
    end
  end

  describe "worktree_databases" do
    it "leaves another worktree's databases whose prefix starts with this one" do
      own = %w[raifwt_foo_abc123_development raifwt_foo_abc123_test-2 raifwt_foo_abc123_test_1
        raifwt_foo_abc123_raif_evals raifwt_foo_abc123_scratch]
      names = own + %w[raifwt_foo_abc123_x_def456_development raifwt_foo_abc123_x_def456_test]
      registry = { "/wt/foo" => { "db_prefix" => "raifwt_foo_abc123" }, "/wt/x" => { "db_prefix" => "raifwt_foo_abc123_x_def456" } }
      worktree.define_singleton_method(:with_registry) { |&block| block.call(registry) }
      worktree.define_singleton_method(:psql_value) do |sql|
        pattern = Regexp.new(sql[/~ '(.*)'/, 1])
        names.grep(pattern).join("\n")
      end

      expect(worktree.worktree_databases("raifwt_foo_abc123")).to eq(own)
    end

    it "says so when it finds no databases to drop" do
      worktree.define_singleton_method(:psql_value) { |_sql| "" }
      worktree.define_singleton_method(:with_registry) { |&block| block.call({}) }

      expect { worktree.release("/wt/x", "slot" => 1, "db_prefix" => "raifwt_x_abc123") }
        .to output(/found no raifwt_x_abc123_\* databases/).to_stdout
    end
  end

  describe "cmd_add" do
    let(:commands) { [] }

    def stub_git(local:, remote:)
      calls = commands
      worktree.define_singleton_method(:main_checkout) { |_path| "/main" }
      worktree.define_singleton_method(:run!) { |*cmd, **| calls << cmd }
      worktree.define_singleton_method(:capture) do |*cmd, **|
        ref = cmd.last
        ["", ref.start_with?("refs/heads/") ? local : remote]
      end
    end

    it "uses a local branch without fetching from origin" do
      stub_git(local: true, remote: false)

      expect { worktree.cmd_add(["feature/x", "--path", "/wt/x", "--no-setup"]) }.to output.to_stdout

      expect(commands).to eq([["git", "worktree", "add", "/wt/x", "feature/x"]])
    end

    it "tracks origin by name for a branch that exists only on a remote" do
      stub_git(local: false, remote: true)

      expect { worktree.cmd_add(["feature/x", "--path", "/wt/x", "--no-setup"]) }.to output.to_stdout

      expect(commands).to eq([
        ["git", "fetch", "origin"],
        ["git", "worktree", "add", "--track", "-b", "feature/x", "/wt/x", "origin/feature/x"]
      ])
    end
  end

  describe "cmd_teardown" do
    it "releases the environment from the main checkout after --remove deletes the current directory" do
      original = Dir.pwd
      main = Dir.mktmpdir
      root = File.realpath(Dir.mktmpdir)
      released_from = nil
      worktree.define_singleton_method(:linked_worktree!) { |path| path }
      worktree.define_singleton_method(:main_checkout) { |_path| main }
      worktree.define_singleton_method(:run!) { |*cmd, **| FileUtils.rm_rf(cmd.last) if cmd.first(3) == ["git", "worktree", "remove"] }
      worktree.define_singleton_method(:with_registry) { |&block| block.call(root => { "slot" => 1 }) }
      worktree.define_singleton_method(:with_setup_lock) { |_root, &block| block.call }
      worktree.define_singleton_method(:release) { |_root, _entry| released_from = Dir.pwd }

      Dir.chdir(root)
      expect { worktree.cmd_teardown(["--remove"]) }.to output(/Removed worktree/).to_stdout

      expect(File.exist?(root)).to be(false)
      expect(released_from).to eq(File.realpath(main))
    ensure
      Dir.chdir(original)
      FileUtils.rm_rf(main) if main
    end
  end

  describe "copy_local_files" do
    it "copies the main checkout's Claude settings but keeps the worktree's own copy" do
      main = Dir.mktmpdir
      fresh = Dir.mktmpdir
      existing = Dir.mktmpdir
      FileUtils.mkdir_p(File.join(main, ".claude"))
      File.write(File.join(main, ".claude/settings.local.json"), "main settings")
      FileUtils.mkdir_p(File.join(existing, ".claude"))
      File.write(File.join(existing, ".claude/settings.local.json"), "worktree settings")

      worktree.copy_local_files(fresh, main)
      worktree.copy_local_files(existing, main)

      expect(File.read(File.join(fresh, ".claude/settings.local.json"))).to eq("main settings")
      expect(File.read(File.join(existing, ".claude/settings.local.json"))).to eq("worktree settings")
    ensure
      FileUtils.rm_rf([main, fresh, existing].compact)
    end
  end

  describe "next_free_slot" do
    it "reuses the lowest released slot" do
      expect(worktree.next_free_slot([1, 3])).to eq(2)
    end
  end
end
