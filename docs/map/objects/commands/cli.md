---
type: object
cluster: commands
universe: live
status: verified
entity: lib/gitflash/cli.rb
verified_on: 2026-11-22
verified_at: 6fad98e plus shell completion (phase 5)
---

# CLI

Thor entry point. Code: `Cli`, plus `HookCli` for the `hook` subcommand. `Cli.start` overrides Thor's: a `Thor::Error` (bad option, unknown command) is an `invalid_usage` error with exit 2, printed by `UsageReport` (JSON envelope with `--json`). Before dispatch, `Cli.command_first` moves global options written before the command to the end of the line, before any `--` (`--dry-run checkout main` runs `checkout main --dry-run`); without it Thor read the option as the command and printed help with exit 0. At the end, a bare boolean switch has no word after it, so a branch named `false` or `t` is never read as its value. A boolean word right after a leading boolean switch (`--json false`) stays with it.

## Why this shape

Thin: declares flags and commands, delegates to [[command-runner]]. Heavy logic lives in command classes.

## Shape

- Global flags `--json`, `--yes` / `-y`, `--dry-run` (`lib/gitflash/cli.rb:16-21`).
- Commands via `run_command`: branches, checkout, delete, reset, undo, snapshots, snapshot, gc (`cli.rb:23-79`).
- `hook` subcommand = `HookCli`: `claude`, `install`, `status` (`cli.rb:81-82`; `lib/gitflash/hook_cli.rb`).
- `mark` command (see [[mark]]).
- `pick` command: class chosen by `Pick.command_for` (see [[pick]]).
- `clean` command (help text in `command_descriptions.yml`).
- `skill` subcommand = `SkillCli`: `show`, `install`, see [[skill]].
- `mcp` command: [[mcp]] server on stdio, no work tree check.
- `worktree` subcommand (alias `wt`) = `WorktreeCli`, see [[worktree-commands]].
- `schema`, `completion SHELL` and `version` print outside the envelope. `completion` builds the script from the Thor tree: see [[completion]]. An unknown shell is a `Thor::Error` raised by `Completion#script`, so `invalid_usage`, exit 2.
- `exit_on_failure?` true (`cli.rb:12`). Binary: `bin/gitflash`. Its `hook claude` fast path parses the hook JSON and exits 0 before loading gitflash only when `tool_input.command` has no `git` (any case) and no quotes, escapes, expansions or globs, which could spell git without the word (`bin/gitflash:9-18`); unreadable input takes the full path, so ask and deny modes still report it.

## Connected to

- **owns:** [[command-runner]], all command cards, [[hook-claude]], [[hook-install]]
- **joins:** [[command-descriptions]], [[json-schema]] (`SCHEMA_PATH`, `cli.rb:10`), [[completion]] (reads every command and option)

## If you change this

- **Hits:** every command's flags and exit path; the completion scripts ([[completion]], regenerated, nothing to edit); `spec/lib/gitflash/cli_spec.rb`, `cli_snapshots_spec.rb`.
- **Does not hit:** [[repo]] internals, [[snapshot-store]].
- **Outside-in:** `.claude/settings.local.json` (gitignored globally, this machine) runs `gitflash hook claude` as a PreToolUse hook. Renaming `hook claude` or its output protocol breaks every Claude Code Bash call here silently (the hook exits 0 on an error; the one exception is exit 2 in `ask` or `deny` mode when no decision can be written; `HookCli#claude` in `hook_cli.rb`, see [[hook-claude]]).

## Surfaces

| Surface | Role |
|---|---|
| shells, agents | invoke |
| Claude Code settings | invoke `hook claude` |

## See

- Source: `lib/gitflash/cli.rb`, `lib/gitflash/usage_report.rb`
