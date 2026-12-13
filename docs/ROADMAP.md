# gitflash roadmap (0.5 → 1.0)

This roadmap comes from a discovery done after the 0.4.0 release, revised after phase 1 was built. Each finding was measured on the code or checked against a source. Sources are listed at the end.

## Positioning

> **gitflash is a safety net and cleanup tool for git repositories that AI coding agents work in. It works on plain git, with no new tool or model to adopt, and speaks one JSON contract through the CLI, an Agent Skill, MCP and agent hooks.**

Every feature must pass this test: *does it make git safer or easier for agents in a way other tools do not?* Features that only polish the human terminal experience are low priority; lazygit and fzf already do that well.

### What already exists

| Tool | What it does | What it does not cover |
| --- | --- | --- |
| Official `mcp-server-git` | Generic git tools for agents | Guardrails, undo |
| `selfagency/git-mcp` | 80+ git actions over MCP, confirmations for destructive operations, worktrees, pull requests (TypeScript) | Undo; little adoption |
| jj (Jujutsu) | Operation log and `jj undo` | Requires adopting a new version control tool |
| GitButler | MCP server, Claude Code hooks, virtual branches | Requires the GitButler app and its branch model |
| agentjj | Git layer for agents with checkpoints and undo | Archived in February 2026 |
| `holasoymalva/claude-code-rewind` | Snapshots of Claude Code session file changes in its own store (SQLite and file copies), timeline, diff and rollback (Python, alpha) | Its README documents no snapshots before git commands run through the shell, no branches or stashes, no MCP server or JSON output; little adoption |
| Claude Code checkpoints | Undo for Claude's file edits | Changes made through shell commands and by most subagents |

Undo on its own is not unique. What no tool covers is **undo for plain git, with nothing new to adopt, for the operations agent harnesses do not track**: Claude Code's documentation states that changes made by shell commands (such as `git reset --hard` or `git branch -D`) cannot be undone with `/rewind`.

### The four standards

1. **One flow for every change.** Every command that changes the repository follows the same steps: plan, confirm, snapshot, execute, report. The report always has the same shape and says how to undo the change.
2. **Protection for commands agents run themselves.** A hook snapshots the repository before an agent runs a destructive git command, and can block it with a safer alternative. The agent keeps using plain git.
3. **Cleanup for parallel agent work.** gitflash knows which branches and worktrees agents created, reports which are merged, stale, dirty or orphaned, and removes them safely.
4. **One published contract.** A versioned JSON Schema and fixed exit codes, identical for the CLI, the Skill, MCP and hooks. The contract does not depend on Ruby.

### Risks

- **Ruby as the runtime.** Agent tools are mostly installed with `npx` or `uvx`, and many agent environments have no Ruby. gitflash stays on Ruby for now; keeping the contract language-neutral keeps a later port possible without breaking agents. The Homebrew formula planned for 1.0 fixes a different problem: a gem installed for one Ruby is not found in a project that uses another Ruby. It does not help agent sandboxes that have no Ruby and no Homebrew. That gap is accepted for 1.0.
- **The name.** "gitflash" is easy to confuse with "git-flow". Keep the name, but always pair it with a tagline that says what it does.

## Where gitflash stands

### Phase 1 — Non-interactive core (0.5.0, released)

- `Repo` service layer returning `Branch` and `Commit` records; the CLI and future integrations share it.
- `gitflash branches` reports last commit, ahead/behind, upstream gone and merge status against the default branch (`origin/HEAD`, else `main` or `master`). Filters: `--merged`, `--gone`, `--stale DAYS`.
- `checkout BRANCH`, `delete BRANCH...` and `reset COMMIT` run without menus. `--json`, `--yes` and `--dry-run` work on every command.
- Without a terminal, gitflash never waits for input: it exits with code 2 and explains what to pass, or returns the plan and asks for `--yes`.
- `delete` keeps unmerged branches unless `--force` is given and protects the default branch. `reset --soft` was added.

### The JSON contract, version 1 (0.5.0, released)

Every `--json` run prints one object in the same envelope, defined in [`schema/v1.json`](../schema/v1.json) and printed by `gitflash schema`:

```json
{
  "schema": 1,
  "command": "delete",
  "ok": false,
  "status": "confirmation_required",
  "dry_run": false,
  "plan": { "branches": ["old-feature"], "force": false },
  "error": { "code": "confirmation_required", "message": "...", "exit_code": 2 }
}
```

- `status` is one of `done`, `planned`, `noop`, `cancelled`, `failed`, `confirmation_required` or `error`. `ok` is true for the first four.
- `plan` describes the change; `result` describes what happened and what is needed to revert it (for example, each deleted branch with its last commit, and the previous HEAD after a reset).
- `error.code` is a stable identifier to branch on; `error.message` is for humans.
- Exit codes: `0` ok, `1` git failed, `2` invalid usage or confirmation required.
- Every JSON test output is validated against the schema, so the contract cannot drift silently.

### Measurements

Measured with Ruby 3.3.2 and the installed gem 0.4.0:

| Measurement | Time |
| --- | --- |
| `gitflash help` | ~0.35 s |
| `ruby -e 1` (Ruby startup alone) | ~0.29 s |
| `require 'tty-prompt'` | ~136 ms, only when a menu is shown |

Speed is not a problem worth solving further; a rewrite in another language is not justified by performance.

## Roadmap

### Phase 2 — Snapshots, undo and the agent hook (0.6.0) — released

This is the core of the positioning.

- **Snapshots.** Before every change gitflash makes, it saves a snapshot as one commit under `refs/gitflash/snapshots/<id>`. The commit message holds the metadata as JSON, and its parents keep every saved object alive:
  - branch tips and HEAD
  - staged state and the working tree including untracked files, built in a temporary index so the real index and files are never touched (`git stash create` was the first idea, but it skips untracked files)
  - stash entries
  - untracked files over 50 MB and ignored files are not saved
  - identical states are not saved twice
- **`undo`.** Every `done` result carries an `undo` snapshot id. `gitflash undo [ID]` restores only the parts in the snapshot's scope that differ, saves the current state first (so an undo can be undone), and refuses to restore files of another worktree.
- **`gitflash hook claude`**, a Claude Code `PreToolUse` hook for Bash commands:
  - recognises destructive git commands, following `cd` and `git -C`: `reset`, `checkout -- .`/`-f`, `restore`, `clean -f`, `switch --discard-changes`, `stash drop`/`clear`/`pop`, `branch -d/-D/-f/-m`, `update-ref -d`, `rebase`, `merge`/`cherry-pick`/`revert`/`am --abort`, `worktree remove --force`
  - saves one snapshot per directory before the command runs and tells the agent how to undo it
  - modes: `snapshot` (default), `ask`, `deny`; its own errors never block a command
  - cost per Bash call: about 0.1 s when the command does not mention git, 0.3 s for other git commands, 1.5–2 s when a snapshot is saved
- **`gitflash hook install`** registers the hook in `.claude/settings.local.json` (repository root, main checkout inside a worktree), `.claude/settings.json` or `~/.claude/settings.json`, and says which sessions it applies to. **`gitflash hook status`** shows whether sessions in the current directory are protected.
- **`gitflash snapshot`, `snapshots` and `gc --older-than DAYS`** save, list and delete snapshots.
- **Not covered yet:** `push --force` (the remote cannot be restored locally), hooks for agents other than Claude Code, and a size budget for all snapshots together (now `snapshot_limit`). These are now planned or open in [Next — toward 1.0](#next--toward-10).

### Phase 3 — Cleanup for parallel agent work (0.7.0) — released

- **Ownership.** Branches and worktrees created through gitflash, or by an agent session, are marked as agent-created (for example in git config), so cleanup can tell them apart from human work.
- **`gitflash clean`** selects merged, upstream-gone, stale and agent-created branches and removes them with snapshots.
- **Worktree management — `gitflash worktree` (alias `wt`)**, agent-first:
  - `wt list [--json]`: path, branch, HEAD, dirty state, ahead/behind, merged status, lock state, missing directory, owner.
  - `wt add [branch]`: from an existing, remote or new branch, at a configurable location (default `../<repo>.worktrees/<branch>`).
  - `wt remove` and `wt clean`: refuse dirty worktrees unless `--force`, snapshot first. `wt prune`, `wt lock`, `wt unlock`, `wt move`.
  - Agents use the absolute paths from `wt list`; no directory switching is needed.
- **Cherry-pick picker — `gitflash pick`**, useful for moving fixes between agent branches:
  1. Choose a source branch.
  2. gitflash lists the commits on it whose change is not on the current branch yet (`git log --cherry-mark --right-only HEAD...<source>`). Commits already applied are marked and not selected.
  3. Choose commits. Rows show SHA, subject, author, date and a diff summary.
  4. gitflash snapshots, then applies them oldest first (`-x` records the origin, `--no-commit` combines them).
  5. On a conflict it stops and lists the conflicted files; `pick --continue`, `--abort` and `--skip` wrap git's own commands, and `undo` returns to the starting point.
  - For agents: `gitflash pick <source> --list --json` and `gitflash pick <source> <sha>... --yes --json`.
- **Configuration.** `.gitflash.yml` in the repository and `~/.config/gitflash.yml` for protected branch patterns, the stale threshold and default flags.

### Phase 4 — Agent integrations (0.8.0) — released

All of them use the same JSON contract.

1. **Agent Skill** — implemented. `skills/gitflash/SKILL.md` ships in the gem and explains when to use gitflash, the envelope, the plan → `--yes` flow and `undo`. `gitflash skill install [--scope user|project | --path DIR]` copies it into an agent's skills directory (default `~/.claude/skills`); `gitflash skill show` prints it. Works in any agent that runs shell commands.
2. **MCP server — `gitflash mcp`** — implemented. Elicitation asks the user first when the client supports it (2 minute limit, `--no-elicitation` to turn it off); the token flow is the fallback. Tools as built: read-only `list_branches`, `list_worktrees`, `list_pickable_commits`, `list_snapshots`; additive `add_worktree`, `cherry_pick_commits`, `cherry_pick_control`, `mark_branches`, `save_snapshot`; destructive `delete_branches`, `clean_branches`, `reset_branch`, `remove_worktrees`, `move_worktree`, `undo`. `branch_report` is covered by `list_branches`; `list_commits` is not built (see the open decisions in [Next — toward 1.0](#next--toward-10)). Each tool runs the CLI with `--json` in a child process. The original plan:
   - Uses stdio and the official `mcp` Ruby gem, loaded only when `gitflash mcp` runs.
   - Works only on the repository in its working directory; tools take no `repo_path`.
   - Read-only tools (`read_only_hint: true`): `list_branches`, `branch_report`, `list_worktrees`, `list_commits`, `list_pickable_commits`, `list_snapshots`.
   - Additive tools (`destructive_hint: false`): `add_worktree`, `cherry_pick_commits`, `cherry_pick_control`.
   - Destructive tools (`destructive_hint: true`): `delete_branches`, `reset_branch`, `remove_worktrees`, `move_worktree`, `undo`.
   - Confirmation that works in every client: a first call returns the plan and a short-lived token, a second call with the token runs it. When the client supports elicitation, the user is also asked through `create_form_elicitation`; the token flow still works when elicitation fails (the Cowork desktop app currently hangs on it, anthropics/claude-code#94806).
   - Every destructive call snapshots first, so `undo` is always available. Sampling and roots are not used (deprecated in the 2026-07-28 specification).
3. **Claude Code plugin** — implemented. `.claude-plugin/plugin.json` declares the skill (`skills/`), the MCP server (`gitflash mcp`) and the hook from phase 2 (PreToolUse and PostToolUse, snapshot mode) inline, so the repository root needs no `.mcp.json` or `hooks/`; `.claude-plugin/marketplace.json` lists it. Installed with `/plugin marketplace add Kleanthismits/git_flash` and `/plugin install gitflash@gitflash`.

### Phase 5 — Distribution and codebase (0.9.0) — implemented, in beta

0.9.0.beta1, 0.9.0.beta2 and 0.9.0.beta3 are released. beta2 has no change to gitflash itself, only to dependencies and CI. beta3 adds fixes, the snapshot size budget and the shell completion fixes.

- **Trusted publishing** — implemented. `.github/workflows/release.yml` runs on a `v*` tag push: it checks the tag against `Gitflash::VERSION`, runs RSpec and publishes with `rubygems/release-gem` (`id-token: write`, `release` environment). rubygems.org must list the repository, `release.yml` and the `release` environment as a trusted publisher.
- **Dependabot** for Bundler and GitHub Actions — done before this phase (`.github/dependabot.yml`).
- **CI** — implemented. Ruby 4.0 (the release first planned as 3.5) runs as a normal job; check names stay `build (3.3)` and `build (3.4)`. Head is not run: Ruby's development build failed in Bundler setup, before any spec, so it showed a red check that said nothing about gitflash.
- **Code** — implemented. `Configuration::Descriptions` reads `command_descriptions.yml` into a frozen Hash of `Data` records (`description(:name)`). RBS signatures for `Repo`: considered, not done. The JSON contract specs and the specs against real repositories already catch a wrong return shape, nothing checks `Repo`'s callers without a type checker, and the signatures are one more file to update with every `Repo` change.
- **Shell completions** — implemented. `gitflash completion bash|zsh|fish`, generated from the Thor command tree; branch names come from `git for-each-ref`, so completing never starts Ruby.

### Next — toward 1.0

**What 1.0 means.** 1.0 is a promise to agents: the JSON contract does not change in a way that breaks them. Before 1.0:

- Release 0.9.0 final.
- Write the contract stability rule. Schema version 1 is frozen at 1.0: new commands, new optional fields, new `status` values and new `error.code` values are allowed; removing or renaming a field, changing a field's type, or changing an exit code requires `schema: 2`. Document the rule next to `schema/v1.json` and in the Skill.
- Ship the items below.

**Planned:**

- **Hooks for other agents** — not started. The hook from phase 2 works only for Claude Code (`gitflash hook claude`). Other agent CLIs, such as Codex CLI, Gemini CLI and Cursor, have their own pre-command hooks. Supporting them is standard 2 applied to the whole niche: "plain git, any agent". Each agent gets its own `gitflash hook <agent>` adapter that maps the agent's hook input and output to the existing rules; the rules and the snapshots stay shared. Start with the agent whose hook format is closest to Claude Code's, after checking each agent's current hook documentation.
- **Snapshot size budget** — released in 0.9.0.beta3. `snapshot_limit` in `.gitflash.yml` (default 100, at least 10) caps the number of snapshots across the repository; after each new snapshot gitflash deletes the oldest past the limit, never the new one or the one `undo` restores. A count, not age (`gc --older-than` covers age) or bytes (snapshots share objects, so a snapshot has no size of its own). Still open: `Snapshots#create` parses every snapshot to compare with the newest; the budget bounds that list, and a cheaper check is a separate change.
- **Homebrew formula** — not started. A gem is installed for one Ruby: in a repository whose `.ruby-version` names another Ruby, rbenv and similar managers find no `gitflash`. An agent runs gitflash in whatever repository it works in, and the Claude Code plugin starts `gitflash mcp` and the hook the same way, so a missing command makes them fail. A formula installs gitflash with Homebrew's own Ruby and its gems in one place, so one `gitflash` stays on `PATH` whatever Ruby a project uses. Install with `brew install` from a tap first (`Kleanthismits/homebrew-tap`); homebrew-core asks for a project with more users. The release workflow can update the formula's URL and sha256 on each `v*` tag. RubyGems stays the main channel and covers platforms Homebrew does not.

**Open decisions** (decide before 1.0, then move each to Planned, Deferred or Out of scope):

- **`push --force` in the hook.** A snapshot cannot restore a remote, so `snapshot` mode cannot protect it. The hook could still warn in `snapshot` mode and ask or block in `ask` and `deny` mode, and save the overwritten remote tip so it can be pushed back. Or `push --force` goes to Out of scope.
- **`list_commits` MCP tool.** Planned in phase 4, not built. Agents can run `git log` themselves, which suggests dropping it under "Generic git access" in Out of scope; keep it only if an agent flow needs commits in the JSON envelope (for example, choosing a target for `reset_branch`).

### Deferred

Human-only features that other tools already cover well:

- a stash picker
- a richer interactive checkout menu (recent-first sorting and remote branches are still useful in `branches --json`)
- a `wt switch` shell function

## Out of scope

- **Calling an LLM from inside gitflash** (for example, commit message generation): it needs API keys, duplicates what agents already do, and MCP sampling is deprecated.
- **Generic git access** (add, commit, diff, push): agents already have git itself and several MCP servers for it.
- **A rewrite in Go or Rust for speed:** measured overhead is under 150 ms.

## Sources

- [Official MCP Ruby SDK (GitHub)](https://github.com/modelcontextprotocol/ruby-sdk) and [documentation](https://ruby.sdk.modelcontextprotocol.io/)
- [MCP specification 2025-11-25: Tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)
- [Tool annotations as risk vocabulary (MCP blog)](https://blog.modelcontextprotocol.io/posts/2026-03-16-tool-annotations/)
- [The 2026-07-28 specification (MCP blog)](https://blog.modelcontextprotocol.io/posts/2026-07-28/)
- [SEP-2577: Deprecate roots, sampling and logging](https://modelcontextprotocol.io/seps/2577-deprecate-roots-sampling-and-logging)
- [Official Git MCP server](https://github.com/modelcontextprotocol/servers/tree/main/src/git)
- [selfagency/git-mcp](https://github.com/selfagency/git-mcp)
- [agentjj](https://github.com/2389-research/agentjj)
- [holasoymalva/claude-code-rewind](https://github.com/holasoymalva/claude-code-rewind)
- [GitButler AI integration](https://docs.gitbutler.com/features/ai-integration/ai-overview)
- [jj (Jujutsu)](https://github.com/jj-vcs/jj) and [jj for AI coding agents](https://www.panozzaj.com/blog/2025/11/22/avoid-losing-work-with-jujutsu-jj-for-ai-coding-agents/)
- [Claude Code checkpointing](https://code.claude.com/docs/en/checkpointing)
- [anthropics/claude-code#94806: Cowork elicitation hang](https://github.com/anthropics/claude-code/issues/94806)
- [Agent Skills overview (Claude docs)](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/overview)
- [Agent Skills open standard across agents](https://codex.danielvaughan.com/2026/05/05/agent-skills-open-standard-portable-skills-codex-cli-cross-agent/)
- [Claude Code plugins reference](https://code.claude.com/docs/en/plugins-reference)
- [Git worktrees for parallel AI coding agents](https://nimbalyst.com/blog/git-worktrees-for-ai-coding-agents-complete-guide/)
- [RubyGems trusted publishing](https://guides.rubygems.org/trusted-publishing/releasing-gems)
