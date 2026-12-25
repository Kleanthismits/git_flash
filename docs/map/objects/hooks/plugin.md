---
type: object
cluster: hooks
universe: live
status: verified
entity: .claude-plugin/plugin.json
verified_on: 2026-12-19
verified_at: 11d6db8 plus the 1.0.0.beta1 changes (Codex hook)
---

# Claude Code plugin

The repository root is a Claude Code plugin and its own marketplace. Files: `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`. No Ruby code.

## Why this shape

One install gives a Claude Code user the [[hook-claude]] hook, the [[mcp]] server and the [[skill]]. Components are declared inline in `plugin.json` (`mcpServers`, `hooks`, `skills: ./skills/`), so the repository root has no `.mcp.json` or `hooks/` that Claude Code would also read as this project's own config.

## Shape

- `plugin.json`: `name` gitflash, `version` = `Gitflash::VERSION`, `skills` `./skills/` (the gem's `skills/gitflash/SKILL.md`), `mcpServers.gitflash` = `gitflash mcp`, `hooks` PreToolUse and PostToolUse with matcher `Bash`, command `gitflash hook claude`, timeout 30: the same entries [[hook-install]] writes in snapshot mode. Plus the `SessionStart` check below (`.claude-plugin/plugin.json:21-25`).
- `marketplace.json`: marketplace `gitflash`, one plugin, `source` `./`.
- Commands run by name from `PATH`: without the gem nothing is protected, and it needs a gem with `mcp` (0.8.0 or newer). A `SessionStart` hook (plain `sh`, since gitflash may be missing) warns the user (`systemMessage`) and Claude (`additionalContext`) when `gitflash --version` fails (`.claude-plugin/plugin.json:21-25`). It runs the command, because an rbenv shim exists even when the project's Ruby lacks the gem. Hooks look the command up each time, so they work once it is installed; the MCP server has to be reconnected with `/mcp`, and new `claude -p` runs skip it for 15 minutes after a failure (Claude Code's MCP docs). Claude Code puts the plugin's own `bin/` on the Bash tool's `PATH`, but not on the hooks' `PATH`, so `command -v gitflash` in the Bash tool proves nothing.
- `spec/plugin_spec.rb` checks the version, the hook entries against `Hook::Settings.new(nil).command`, the `SessionStart` check with `gitflash` missing, failing and working (`spec/plugin_spec.rb:38-76`), the MCP command and that the skill path is the gem's skill. `claude plugin validate .` passes with warnings (no icon, `CLAUDE.md` at the root is not plugin context).
- Not seen by `hook status` ([[hook-install]] reads settings files only). With `hook install` too, the hook runs twice.

## Connected to

- **joins:** [[hook-claude]], [[hook-install]] (same entries), [[mcp]], [[skill]], [[cli]] (`version`)
- **looks-like-but-is-not:** `.claude/settings*.json` written by [[hook-install]]. The plugin's hooks live in Claude Code's plugin store, not in a settings file.

## If you change this

- **Hits:** `Gitflash::VERSION` bumps (spec fails until `plugin.json` matches); renaming `hook claude`, `mcp` or the skill path; Claude Code's plugin manifest format.
- **Does not hit:** anything in `lib/` at runtime.
- **Outside-in:** users install from the GitHub default branch. A manifest on `main` that names a command the released gem lacks fails for them.

## Surfaces

| Surface | Role |
|---|---|
| Claude Code | reads the manifest, runs the hook and the server, loads the skill |
| users | `/plugin marketplace add`, `/plugin install` |

## See

- Source: `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `spec/plugin_spec.rb`
