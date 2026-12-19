# frozen_string_literal: true

require 'thor'

module Gitflash
  class Cli < Thor
    extend Configuration::Descriptions
    include CommandRunner

    SCHEMA_PATH = File.expand_path('../../schema/v1.json', __dir__)

    # Thor reports a bad option or argument as text with exit 1. It is a usage error, so it
    # exits with 2, and with --json it is printed in the JSON envelope like every other error.
    def self.start(given_args = ARGV, config = {})
      config[:shell] ||= Thor::Base.shell.new
      given_args = command_first(given_args)
      dispatch(nil, given_args.dup, nil, config)
    rescue Thor::Error => e
      UsageReport.new(given_args).print(e)
      exit(2)
    rescue Errno::EPIPE
      nil
    end

    # Thor reads the first word as the command, so `gitflash --dry-run checkout main` printed
    # the help for checkout and ran nothing. Global options given before the command move to
    # the end of the line (before `--`), where Thor reads them. At the end a bare boolean
    # switch has no word after it to take as its value, so `--dry-run delete false` cannot
    # read the branch `false` as `--dry-run false`. A line that starts with a mapped switch
    # (`--version`) or a help switch, or that names no command, is left as it is.
    def self.command_first(args)
      count = leading_options(args)
      return args if count.nil? || count.zero? || count >= args.size

      rest = args.drop(count)
      split = rest.index('--') || rest.size
      [*rest.first(split), *args.first(count), *rest.drop(split)]
    end

    # How many words at the start of args are global options and their values; nil when one
    # of them is a mapped or help switch, which Thor must read first
    def self.leading_options(args)
      index = 0
      while args[index]&.start_with?('-') && args[index] != '--'
        switch = args[index]
        return nil if map.key?(switch) || Thor::HELP_MAPPINGS.include?(switch)

        index += takes_next_word?(switch, args[index + 1]) ? 2 : 1
      end
      index
    end

    # Whether Thor reads the word after switch as its value: always for `--confirm TOKEN`,
    # and for a boolean switch only when the word spells a boolean (`--json false`)
    def self.takes_next_word?(switch, word)
      value_switches.include?(switch) ||
        (boolean_switches.include?(switch) && BOOLEAN_WORDS.include?(word))
    end

    BOOLEAN_WORDS = %w[true TRUE t T false FALSE f F].freeze

    # Global switches that take a value as the next word (`--confirm TOKEN`)
    def self.value_switches
      class_options.values.reject(&:boolean?)
                   .flat_map { |option| [option.switch_name, *option.aliases] }
    end

    # Global boolean switches, with the `--no-` and `--skip-` forms Thor accepts
    def self.boolean_switches
      class_options.values.select(&:boolean?).flat_map do |option|
        name = option.switch_name.delete_prefix('--')
        [option.switch_name, *option.aliases, "--no-#{name}", "--skip-#{name}"]
      end
    end

    def self.exit_on_failure?
      true
    end

    class_option :json, type: :boolean, default: false,
                        desc: 'Print JSON instead of text; never prompts'
    class_option :yes, type: :boolean, aliases: '-y', default: false,
                       desc: 'Skip confirmation prompts for changes gitflash undo can revert'
    class_option :confirm, type: :string, banner: 'TOKEN',
                           desc: 'Confirm a change gitflash undo cannot revert, with the token ' \
                                 'from its plan'
    class_option :dry_run, type: :boolean, default: false,
                           desc: 'Show what would happen without changing anything'

    desc 'branches', description(:branches).short
    long_desc description(:branches).long
    option :merged, type: :boolean, desc: 'Branches merged into the default branch'
    option :gone, type: :boolean, desc: 'Branches whose upstream branch was deleted'
    option :stale, type: :numeric, banner: 'DAYS', desc: 'Branches without commits for DAYS days'
    def branches
      run_command('branches', Commands::Branches)
    end

    desc 'checkout [BRANCH]', description(:checkout).short
    long_desc description(:checkout).long
    def checkout(branch = nil)
      run_command('checkout', Commands::Checkout, *[branch].compact)
    end

    desc 'delete [BRANCH...]', description(:delete).short
    long_desc description(:delete).long
    option :force, type: :boolean, default: false,
                   desc: 'Delete branches even if they have unmerged changes'
    def delete(*branches)
      run_command('delete', Commands::Delete, *branches)
    end

    desc 'mark [BRANCH...]', description(:mark).short
    long_desc description(:mark).long
    option :owner, type: :string, enum: Ownership::OWNERS,
                   desc: 'agent or human (default: human in a terminal, agent otherwise)'
    option :clear, type: :boolean, default: false, desc: 'Remove the mark'
    def mark(*branches)
      run_command('mark', Commands::Mark, *branches)
    end

    desc 'clean', description(:clean).short
    long_desc description(:clean).long
    option :merged, type: :boolean, desc: 'Branches merged into the default branch'
    option :gone, type: :boolean, desc: 'Branches whose upstream branch was deleted'
    option :stale, type: :string, banner: 'DAYS', lazy_default: '',
                   desc: 'Branches without commits for DAYS days (default: stale_days setting)'
    option :agent, type: :boolean, desc: 'Branches created by an agent'
    option :force, type: :boolean, default: false,
                   desc: 'Also delete selected branches that have unmerged changes'
    def clean
      run_command('clean', Commands::Clean)
    end

    desc 'reset [COMMIT]', description(:reset).short
    long_desc description(:reset).long
    option :hard, type: :boolean, default: false, desc: 'Discard all current changes'
    option :soft, type: :boolean, default: false, desc: 'Keep changes staged'
    def reset(commit = nil)
      run_command('reset', Commands::Reset, *[commit].compact)
    end

    desc 'undo [SNAPSHOT]', description(:undo).short
    long_desc description(:undo).long
    def undo(snapshot = nil)
      run_command('undo', Commands::Undo, *[snapshot].compact)
    end

    desc 'snapshots', 'List snapshots, newest first'
    def snapshots
      run_command('snapshots', Commands::SnapshotList)
    end

    desc 'snapshot', description(:snapshot).short
    long_desc description(:snapshot).long
    option :message, type: :string, desc: 'Why the snapshot was taken'
    option :scope, type: :array, banner: 'PARTS',
                   desc: 'Parts to save: branches head worktree stashes (default: all)'
    def snapshot
      run_command('snapshot', Commands::SnapshotCreate)
    end

    desc 'gc', 'Delete old snapshots'
    long_desc <<~TEXT
      Deletes snapshots older than --older-than DAYS (default 30). gitflash undo cannot bring a
      deleted snapshot back, so --yes is not enough: without a terminal gc stops and names a
      token (with --json also the plan and error.confirm_token); re-run with --confirm TOKEN to
      delete exactly those snapshots. In a terminal you type the token. Pass --dry-run to see the
      snapshots it would delete.
    TEXT
    option :older_than, type: :string, banner: 'DAYS',
                        desc: 'Delete snapshots older than DAYS days, at least 1 (default 30)'
    def gc
      run_command('gc', Commands::Gc)
    end

    desc 'hook SUBCOMMAND', 'Claude Code and Codex hooks: install them and check they are active'
    subcommand 'hook', HookCli

    desc 'skill SUBCOMMAND', 'The Agent Skill that teaches agents to use gitflash'
    subcommand 'skill', SkillCli

    desc 'pick [SOURCE] [SHA...]', description(:pick).short
    long_desc description(:pick).long
    option :list, type: :boolean, desc: 'List the commits of SOURCE that are not on this branch yet'
    option :commit, type: :boolean, default: true,
                    desc: 'Create a commit per pick; --no-commit only stages the changes'
    option :continue, type: :boolean, desc: 'Continue after resolving conflicts'
    option :skip, type: :boolean, desc: 'Skip the commit that conflicts'
    option :abort, type: :boolean, desc: 'Give up and return to the state before the pick'
    def pick(source = nil, *shas)
      run_command('pick', Commands::Pick.command_for(options), *[source, *shas].compact)
    end

    desc 'worktree SUBCOMMAND', 'Worktrees for parallel agent work (alias: wt)'
    subcommand 'worktree', WorktreeCli
    map 'wt' => :worktree

    desc 'mcp', 'Run an MCP server on stdio for the repository in the current directory'
    long_desc <<~TEXT
      Serves gitflash to MCP clients (Claude Code, Claude Desktop, other agents) over stdio,
      for the git repository in the current directory only. Tools answer with the JSON envelope
      of `gitflash schema`; outside a git repository they answer with not_a_repository.

      Read-only tools: list_branches, list_worktrees, list_pickable_commits, list_snapshots,
      plan_change (the plan and confirm_token of a destructive tool, changing nothing).
      Tools that lose nothing: add_worktree, cherry_pick_commits, cherry_pick_control,
      mark_branches, save_snapshot.
      Destructive tools: delete_branches, clean_branches, reset_branch, remove_worktrees,
      move_worktree, undo. Their first call returns the plan and error.confirm_token; a second
      call with confirm_token (valid 5 minutes, for that plan only) makes the change, after a
      snapshot.

      When the client supports elicitation, a destructive tool first asks you to approve its plan
      in the client, and runs at once when you do (on a 2026-07-28 connection the form is an
      input_required result). Without an answer within 2 minutes, or with
      --no-elicitation (for clients that never answer), it falls back to the token and writes
      the reason to stderr, which MCP clients keep in their logs.

      Register it in Claude Code with: claude mcp add gitflash -- gitflash mcp
    TEXT
    option :elicitation, type: :boolean, default: true,
                         desc: 'Ask the user through the client before destructive changes'
    def mcp
      Mcp::Server.new(elicitation: Mcp::Elicitation.new(enabled: options[:elicitation])).start
    end

    desc 'schema', 'Print the JSON Schema of the --json output'
    def schema
      puts File.read(SCHEMA_PATH)
    end

    desc 'completion SHELL', 'Print the shell completion script for bash, zsh or fish'
    long_desc <<~TEXT
      Prints a completion script for SHELL (bash, zsh or fish) on stdout. It completes commands,
      worktree, hook and skill subcommands, options and their values, local branch names for
      arguments that take a branch or worktree, and file names for paths. Completing runs git,
      never gitflash.

      bash:  add `eval "$(gitflash completion bash)"` to ~/.bashrc
      zsh:   add `source <(gitflash completion zsh)` to ~/.zshrc after compinit, or save the
             output as _gitflash in a directory of $fpath
      fish:  mkdir -p ~/.config/fish/completions
             gitflash completion fish > ~/.config/fish/completions/gitflash.fish

      Run it again after upgrading gitflash to complete new commands and options.
    TEXT
    def completion(shell)
      puts Completion.new.script(shell)
    end

    desc 'version', 'Print the gitflash version'
    map %w[--version -v] => :version

    def version
      puts VERSION
    end
  end
end
