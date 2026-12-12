# Configuration

gitflash works without any settings. Two optional files change its defaults:

- `.gitflash.yml` in the repository
- `~/.config/gitflash.yml` for your own defaults

The repository file wins, except for `worktree_dir`, where your own file wins. A repository's `worktree_dir` must be a relative path that stays next to the repository.

```yaml
protected: ["release/*", "hotfix/{a,b}"]   # branch patterns clean and delete never touch; both files add up
stale_days: 30             # used by --stale without a number
worktree_dir: "../%<repo>s.worktrees/%<branch>s"   # only these two placeholders, up to 512 characters
snapshot_exclude: ["*.pem", ".env*", "secrets"]   # untracked files snapshots never copy (a directory covers all below it); both files add up
snapshot_limit: 100        # snapshots kept; the oldest past this are deleted after each new one (10 or more)
```

## Protected branches

`gitflash delete` and `gitflash clean` never touch these branches:

- the current branch and the default branch
- `main`, `master`, `develop`, `development`, `trunk` and `release/*`
- patterns listed under `protected`
- branches checked out in a worktree (`clean` only)

## Snapshots and secrets

> [!WARNING]
> Snapshots copy every untracked file that is not ignored (up to 50 MB) into git objects under `refs/gitflash/snapshots/`. A stray secret that is not in `.gitignore` is copied too, and a `git push --mirror` or a `refs/*` refspec would publish it.

Ignore such files, or list them in `snapshot_exclude`. Files left out this way cannot be restored by `gitflash undo`.

Snapshots older than 30 days are deleted by `gitflash gc` (`--older-than DAYS`, at least 1).

## Snapshot budget

The hook saves a snapshot before every destructive git command an agent runs, so snapshots pile up. After each new snapshot, gitflash keeps the newest `snapshot_limit` snapshots (default 100, at least 10) and deletes the older ones, counting every snapshot in the repository, across all its worktrees. The snapshot `undo` restores is never deleted by its own run. Deleted snapshots cannot be brought back; raise `snapshot_limit` to keep more. Git frees their objects at its next garbage collection.
