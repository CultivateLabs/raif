# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

worktree_script = Module.new
load File.expand_path("../../bin/worktree", __dir__), worktree_script

RSpec.describe "bin/worktree" do
  subject(:worktree) do
    Class.new do
      include worktree_script
      public :db_prefix_for, :isolation_env, :render_envrc_local, :next_free_slot, :allocate, :prune_missing, :release,
        :cmd_teardown, :copy_local_files, :write_envrc
    end.new
  end

  describe "db_prefix_for" do
    it "keeps every derived database name inside Postgres's 63-byte identifier limit" do
      prefix = worktree.db_prefix_for("/Users/me/worktrees/feature-1234-#{"a" * 120}")

      expect("#{prefix}_development".bytesize).to be <= 63
      expect("#{prefix}_test99".bytesize).to be <= 63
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
      expect(content).to include("export RAIF_DB_PREFIX=raifwt_x_abc123", "export RAIF_WORKTREE=1", "unset DATABASE_URL")
    end

    it "replaces an earlier isolation block rather than stacking a second one" do
      once = worktree.render_envrc_local("export FOO=1\n", env)
      twice = worktree.render_envrc_local(once, env)

      expect(twice).to eq(once)
    end
  end

  describe "write_envrc" do
    it "copies the main checkout's .envrc, or writes one that loads .envrc.local" do
      main = Dir.mktmpdir
      with_main_envrc = Dir.mktmpdir
      without = Dir.mktmpdir
      worktree.define_singleton_method(:command?) { |_name| false }
      env = worktree.isolation_env(slot: 1, db_prefix: "raifwt_x_abc123")

      File.write(File.join(main, ".envrc"), "main envrc\n")
      worktree.write_envrc(with_main_envrc, main, env)
      File.delete(File.join(main, ".envrc"))
      worktree.write_envrc(without, main, env)

      expect(File.read(File.join(with_main_envrc, ".envrc"))).to eq("main envrc\n")
      expect(File.read(File.join(without, ".envrc"))).to include("source_env .envrc.local")
      expect(File.read(File.join(without, ".envrc.local"))).to include("export PORT=3301")
    ensure
      FileUtils.rm_rf([main, with_main_envrc, without].compact)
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
      worktree.define_singleton_method(:release) { |path, _entry| released << path }

      worktree.prune_missing

      expect(released).to eq(["/no/such/worktree"])
    end
  end

  describe "release" do
    it "drops every database the prefix owns, parallel test databases included" do
      queries = []
      commands = []
      worktree.define_singleton_method(:psql_value) do |sql|
        queries << sql
        "raifwt_x_abc123_development\nraifwt_x_abc123_test\nraifwt_x_abc123_test2\n"
      end
      worktree.define_singleton_method(:run!) { |*cmd, **| commands << cmd }
      worktree.define_singleton_method(:with_registry) { |&block| block.call({}) }

      expect { worktree.release("/wt/x", "slot" => 1, "db_prefix" => "raifwt_x_abc123") }.to output(/Released slot 1/).to_stdout

      expect(queries.first).to include("'^raifwt_x_abc123_(development|test[0-9]*)$'")
      expect(commands.select { |cmd| cmd.first == "dropdb" }.map(&:last))
        .to eq(%w[raifwt_x_abc123_development raifwt_x_abc123_test raifwt_x_abc123_test2])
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
