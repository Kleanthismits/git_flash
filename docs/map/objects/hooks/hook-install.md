---
type: object
cluster: hooks
universe: live
status: verified
entity: lib/gitflash/hook/settings.rb
verified_on: 2026-12-19
verified_at: 11d6db8 plus the 1.0.0.beta1 changes (Codex hook)
---

# Hook install and status

Registers the hooks in Claude Code settings and reports whether they are active. Code: `Hook::Settings`, `Commands::HookInstall`, `Commands::HookStatus`.

## Why this shape

Follows Claude Code's own settings rules so a running session picks the hook up without restart. Install merges into the file and keeps everything else (`lib/gitflash/commands/hook_install.rb`).

## Shape

- Scopes `local` (`.claude/settings.local.json` at the main checkout root, default), `project` (`.claude/settings.json` at the repo top level), `user` (`~/.claude/settings.json`) (`lib/gitflash/hook/settings.rb`, `23-29`).
- Two entries with the same command: `PreToolUse` (snapshots; `--mode` applies) and `PostToolUse` (marks agent branches, see [[hook-marking]]), both matcher `Bash`, timeout 30. Install adds whichever is missing, so running it again upgrades an older install. `Settings#entry(settings, event)` finds one by event and only looks in groups whose `matcher` covers the Bash tool (`Bash`, `Bash|Edit`, empty or `*`); a gitflash command under another matcher counts as not installed.
- Local and project scope refuse a settings file or `.claude` directory that is a symbolic link (`invalid_settings`): the repository controls it, and writing through it could change the user's own settings. The user scope may be a link (dotfiles).
- Status adds `marking` (per file and overall); the headline says when marking is off. The overall `active` and `marking` are both false when `gitflash` is not on `PATH`, even if a file has the hooks (`lib/gitflash/commands/hook_status.rb:38-43`).
- Hook entry is found by regex `\bgitflash hook <agent>\b` built from `Settings#command` (`settings.rb`).
- `--agent codex` (`Settings::AGENTS`, `Settings.new(repo, agent:)`): scopes `project` (`.codex/hooks.json` at the repo top level, default; Codex loads it only in a trusted project) and `user` (`$CODEX_HOME/hooks.json`, else `~/.codex/hooks.json`) (`Settings::CODEX_SCOPES`, `codex_path`). Same file shape and entries, command `gitflash hook codex`, modes `Hook::Codex::MODES` (`ask` is `invalid_options`). `--scope` has no Thor default: `HookInstall#build_plan` takes the agent's first scope. Plan, result and status carry `agent`. Codex runs the hook only once the user trusts it with `/hooks`, which gitflash cannot see: `applies_to` says so, and `hook status --agent codex` says "installed for Codex; it protects sessions only once you trust it" instead of "active" (`active` in the JSON still means installed and on `PATH`).
- Install: idempotent (`hook_install.rb`), writes pretty JSON to a temporary file next to the settings and renames it into place (`write_atomically`, `Gitflash::AtomicFile` in `lib/gitflash/atomic_file.rb`): a crash never leaves half a file, which Claude Code would ignore together with the user's permission rules. The file keeps its mode; a linked user settings file is written where the link points, and the link stays. A write failure, or a `hooks` value whose events are not all lists of objects (`Settings#hooks_shape?`, checked when the file is read, also for `null`), is `invalid_settings` and leaves the file as it was. A linked user settings file whose target does not exist yet is created where the link points (`AtomicFile.link_target`). `Settings#entry` treats a `hooks` that is not an object as no entries.
- Install: idempotent (`hook_install.rb`), writes pretty JSON (atomically, above), timeout 30 (`hook_install.rb`, `60-66`), `--mode` sets the command (`hook_install.rb`). Without `--mode` the installed mode is kept (`HookInstall#add_mode`; `installed_mode` splits the installed command as a shell does, so `--mode  deny`, `--mode "ask"` and `--mode=deny` are read, and a mode it does not know is `invalid_settings` rather than snapshot), so running install again to add PostToolUse never turns `ask` or `deny` off. A mode weaker than the installed one (`STRENGTH`: snapshot < ask < deny) is `invalid_options` unless `--downgrade`. The plan and result carry `mode` and, when it changes, `previous_mode` ([[json-schema]] `hook_install`). Invalid JSON, a root that is not an object, a `hooks` value that is not an object, or a file that cannot be read raises `invalid_settings` (`Settings#read`, `check_shape!`).
- Status: lists files per scope, whether installed, and whether `gitflash` is on `PATH` (`lib/gitflash/commands/hook_status.rb`, `34-37`). Works outside a repo (user scope only).
- Uses `Repo#toplevel` and `Repo#main_root` (`lib/gitflash/repo.rb`).

## Connected to

- **owns:** [[hook-claude]] command string
- **joins:** [[repo]], [[command-runner]] (`repo_required:`), [[json-schema]] `hook_install`, `hook_status`
- **looks-like-but-is-not:** gitflash's own settings file `.gitflash.yml` ([[config]]). Install only reads and writes Claude Code settings; hook state is there and in `refs/gitflash/`.

## If you change this

- **Hits:** user files outside the repo (`~/.claude/settings.json`, `.claude/settings*.json`, `~/.codex/hooks.json`, `.codex/hooks.json`); [[json-schema]] hook defs (`agent`); `Settings#entry` must keep matching what install writes.
- **Does not hit:** [[snapshot-store]], [[hook-rules]].
- **Outside-in:** reads and writes Claude Code settings files and Codex hooks files. A change in either layout breaks install and status.

## Surfaces

| Surface | Role |
|---|---|
| humans, agents | run install/status |
| Claude Code | reads the written settings |

## See

- Source: `lib/gitflash/hook/settings.rb`, `lib/gitflash/commands/hook_install.rb`, `lib/gitflash/commands/hook_status.rb`
