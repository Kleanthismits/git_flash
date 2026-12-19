# frozen_string_literal: true

require 'json'
require 'thor'

module Gitflash
  # `gitflash hook ...`: integrations that let agents keep using plain git safely
  class HookCli < Thor
    include CommandRunner

    namespace 'hook'

    def self.exit_on_failure?
      true
    end

    # What a person who runs an agent hook in a terminal is told instead
    def self.terminal_note(agent, name)
      flag = agent == 'claude' ? '' : " --agent #{agent}"
      "gitflash hook #{agent} is run by #{name}, not by hand. Use `gitflash hook install#{flag}` " \
        "to set it up and `gitflash hook status#{flag}` to check it."
    end

    desc 'claude',
         'Run as a Claude Code hook (PreToolUse and PostToolUse; reads the input on stdin)',
         hide: true
    long_desc <<~TEXT
      Reads the Claude Code hook input on stdin. When the Bash command can discard work git
      cannot restore (for example reset --hard, clean -f, checkout -- ., branch -D, stash drop),
      it saves a snapshot first and tells Claude how to undo it.

      --mode snapshot  save a snapshot and let the command run (default)
      --mode ask       save a snapshot and ask the user to approve the command
      --mode deny      block the command and point to the gitflash equivalent

      As a PostToolUse hook it marks the branches the command created (git checkout -b, switch -c,
      branch NAME, worktree add) as agent work, so `gitflash clean --agent` can find them. A branch
      is only marked when it is new (its reflog says it was created a moment ago) and unmarked.

      Not meant to be run by hand: in a terminal it only prints a note. Errors are printed to
      stderr and the hook exits with 0. In snapshot mode the command then runs; in ask mode the
      user is asked and in deny mode the command is blocked, so an error never turns the
      protection off. If even that answer cannot be written, ask and deny mode exit with 2,
      which makes Claude Code block the command.
    TEXT
    option :mode, type: :string, default: 'snapshot', enum: Hook::Claude::MODES
    def claude
      run_hook(Hook::Claude, self.class.terminal_note('claude', 'Claude Code'))
    end

    desc 'codex',
         'Run as a Codex CLI hook (PreToolUse and PostToolUse; reads the input on stdin)',
         hide: true
    long_desc <<~TEXT
      The Codex CLI version of `gitflash hook claude`: Codex sends the same hook input and reads
      the same output, so it saves the same snapshots and marks the same branches.

      --mode snapshot  save a snapshot and let the command run (default)
      --mode deny      block the command and point to the gitflash equivalent

      Codex has no ask decision (it would run the command), so there is no ask mode. Codex runs a
      new or changed hook only after you trust it with /hooks. Not meant to be run by hand.
    TEXT
    option :mode, type: :string, default: 'snapshot', enum: Hook::Codex::MODES
    def codex
      run_hook(Hook::Codex, self.class.terminal_note('codex', 'Codex'))
    end

    no_commands do
      def run_hook(hook, note)
        return puts(note) if $stdin.tty?

        output = hook_output(hook, options[:mode], $stdin.read)
        puts JSON.generate(output) if output
      rescue StandardError => e
        warn "gitflash hook: #{e.message}"
        # No decision could be written: exit 2 makes the agent block the command in ask and
        # deny mode instead of running it unprotected
        exit 2 unless options[:mode] == 'snapshot'
      end

      # The hook's output; on an error, what Hook::Failure decides for the mode
      def hook_output(hook, mode, input)
        hook.new(mode: mode).call(input)
      rescue StandardError => e
        warn "gitflash hook: #{e.message}"
        Hook::Failure.output(mode, e, input)
      end
    end

    desc 'install', 'Register the gitflash hook in Claude Code or Codex settings'
    long_desc <<~TEXT
      Adds `gitflash hook claude` as a PreToolUse hook (snapshots before destructive commands) and
      as a PostToolUse hook (marks branches an agent creates) for Bash commands. Keeps the rest of
      the settings file unchanged and does nothing when both are already installed. Run it again
      to add the PostToolUse hook to an older install.

      --scope local    .claude/settings.local.json at the repository root (default, not
                       committed); applies to sessions anywhere in the repository and its worktrees
      --scope project  .claude/settings.json at the repository top level (shared with the team);
                       applies to sessions started there
      --scope user     ~/.claude/settings.json; applies to every session

      --mode snapshot|ask|deny sets what the hook does (see `gitflash hook help claude`). Without
      --mode an installed hook keeps its mode. A mode that protects less than the installed one
      (deny, then ask, then snapshot) is refused unless you pass --downgrade.

      Claude Code reloads settings files, so running sessions pick the hook up without a restart.
      Check the result with `gitflash hook status`.

      --agent codex installs `gitflash hook codex` for Codex CLI instead:
      --scope project  .codex/hooks.json at the repository top level (default; Codex loads it only
                       in a trusted project)
      --scope user     $CODEX_HOME/hooks.json (~/.codex/hooks.json)
      Its modes are snapshot and deny. Codex runs a new or changed hook only after you trust it
      with /hooks in Codex.

      Accepts the global --json and --dry-run options after the subcommand: gitflash hook install --json
    TEXT
    option :agent, type: :string, default: 'claude', enum: Hook::Settings::AGENTS
    option :scope, type: :string, enum: Commands::HookInstall::SCOPES,
                   desc: 'local, project or user (default: local, or project for Codex)'
    option :mode, type: :string, enum: Hook::Claude::MODES,
                  desc: 'snapshot, ask or deny (default: the installed mode, else snapshot)'
    option :downgrade, type: :boolean,
                       desc: 'Allow a --mode that protects less than the installed one'
    def install
      run_command('hook install', Commands::HookInstall, repo_required: options[:scope] != 'user')
    end

    desc 'status', 'Show whether the gitflash hook protects Claude Code or Codex sessions here'
    long_desc <<~TEXT
      Lists the Claude Code settings files that apply to the current directory, whether each
      holds the gitflash hooks (and whether branch marking is on) and which sessions it applies to,
      and whether the gitflash
      executable the hook runs is on PATH. Works outside a git repository (user scope only).
      --agent codex checks the Codex hooks files instead.
    TEXT
    option :agent, type: :string, default: 'claude', enum: Hook::Settings::AGENTS
    def status
      run_command('hook status', Commands::HookStatus, repo_required: false)
    end
  end
end
