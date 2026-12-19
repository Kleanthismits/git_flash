# gitflash map

Catalog of what gitflash is made of and what a change hits. Source stays truth; cards cite it.
Mapped on branch `release/1.0.0.beta1` (1.0.0.beta1). Cards state the commit they were verified at.

gitflash = Ruby CLI (Thor). Safety net and cleanup for git repos that AI agents work in. One JSON contract (`schema/v1.json`).

## Name collisions

| Product word | Code name |
|---|---|
| the contract | `schema/v1.json`, printed by `gitflash schema` |
| report / envelope | `Ui#report` builds it. `Result` is a git outcome, not the envelope. |
| confirmation | `ConfirmationRequired` (exit 2) + `Prompt` + `--yes` |
| undo point | `Snapshot`, stored as a commit under `refs/gitflash/snapshots/`. Not a git stash. |
| MCP / the server | `gitflash mcp` (`Gitflash::Mcp::Server`). `MCP` without the prefix is the `mcp` gem. |
| the hook | `gitflash hook claude` (`Hook::Claude`) and `gitflash hook codex` (`Hook::Codex`, same protocol). Output is the agent's hook protocol, not the envelope. |
| exit codes | 0 ok, 1 `Error`, 2 `UsageError` / `ConfirmationRequired`. `hook claude`: 0, also on an error; 2 only when `ask` or `deny` mode cannot write its decision. |

## Universes

- **live:** branches, checkout, delete, reset, undo, snapshot, snapshots, gc, hook claude and hook codex (PreToolUse and PostToolUse)/install/status (`--agent claude|codex`), clean, pick, mark, worktree list/add/remove/lock/unlock/move/prune/clean, skill show/install (`skills/gitflash/SKILL.md`), completion (bash, zsh, fish), mcp (`lib/gitflash/mcp/`), Claude Code plugin (`.claude-plugin/`), `.gitflash.yml`, ownership marks (set by `wt add` and `mark`); `Repo`, `Ui`, snapshot classes, `schema/v1.json`, release workflow (`.github/workflows/release.yml`), Homebrew formula (`Formula/gitflash.rb`)
- **ghost:** none. `docs/ROADMAP.md` Deferred items are not planned.
- **leftover:** none found

## Route

| If | Go to |
|---|---|
| need what noun X is | `objects/_index.md`, then one card |
| changing X, what else moves | `effects/CONTEXT.md` |
| adding a card | `_templates/object.md`, rules in `_meta/schema.md` |
| how to walk this map | `CONTEXT.md` |

Twins `AGENTS.md` and `routing.md` are copies of this file. Edit `CLAUDE.md` only, then run `docs/map/_meta/sync-twins.sh`.
