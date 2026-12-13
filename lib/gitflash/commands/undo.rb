# frozen_string_literal: true

module Gitflash
  module Commands
    # Restores a snapshot (by default the latest one taken in this worktree). The current state
    # is saved first, so an undo can itself be undone.
    class Undo < Base
      def call(id = nil)
        snapshot = find(id)
        return no_snapshots unless snapshot

        restore = build_restore(snapshot)
        plan = restore.plan.merge(snapshot: snapshot.id, reason: snapshot.reason)
        return nothing_to_undo(plan) if restore.empty?

        restore!(snapshot, restore, plan)
      end

      private

      # Snapshots are shared by all worktrees of the repository, and another agent may have
      # taken the newest one elsewhere; without an ID only this worktree's count
      def find(id)
        return snapshots.list.find { |snapshot| own?(snapshot) } if id.nil?

        snapshots.find(id) || usage_error!('unknown_snapshot', "Unknown snapshot '#{id}'")
      end

      # Taken in this worktree; snapshots from before worktree_path was recorded count too
      def own?(snapshot) = snapshot.worktree_path.nil? || snapshot.worktree_path == repo.toplevel

      # A snapshot of a worktree that is gone is restored by adding the worktree again
      def build_restore(snapshot)
        return WorktreeRevival.new(snapshot, repo: repo) if removed_worktree?(snapshot)

        check_worktree!(snapshot)
        Restore.new(snapshot)
      end

      # The snapshot was taken in a worktree whose directory no longer exists
      def removed_worktree?(snapshot)
        !own?(snapshot) && (snapshot.scope?('head') || snapshot.scope?('worktree')) &&
          !File.exist?(snapshot.worktree_path)
      end

      # Branches are shared between worktrees; HEAD and files belong to one worktree
      def check_worktree!(snapshot)
        return unless snapshot.scope?('head') || snapshot.scope?('worktree')
        return if own?(snapshot)

        usage_error!('wrong_worktree', "Snapshot #{snapshot.id} was taken in " \
                                       "#{snapshot.worktree_path}; run gitflash undo there")
      end

      def restore!(snapshot, restore, plan)
        text = "snapshot #{snapshot.id}:\n#{describe(plan)}"
        return planned(plan, "Would restore #{text}") if ui.dry_run?
        return cancelled(plan) unless ui.confirm?(summary(snapshot, plan), plan: plan)

        apply(snapshot, restore, plan)
      end

      def apply(snapshot, restore, plan)
        before = snapshots.create(reason: "before undo #{snapshot.id}", scope: restore.scope,
                                  branches: snapshot.branches.keys, keep: [snapshot.id])
        failure = restore.apply
        raise_failure(failure, before, plan) if failure

        report_done(snapshot, plan, before)
      end

      def report_done(snapshot, plan, before)
        ui.report(status: 'done', plan: plan, result: { snapshot: snapshot.id }, undo: before,
                  text: "Restored snapshot #{snapshot.id}:\n#{describe(plan)}")
      end

      def raise_failure(failure, before, plan)
        message = "gitflash undo failed:\n#{failure.output}\n" \
                  "The state before this undo is saved as snapshot #{before.id}." \
                  "#{revival_hint(plan)}"
        raise Error.new(message, code: 'git_failed', plan: plan)
      end

      # That snapshot cannot take the added worktree away again
      def revival_hint(plan)
        return '' unless plan[:recreate_worktree]

        path = TerminalText.line(plan[:recreate_worktree])
        "\nThe worktree #{path} was added again and may be partly restored; " \
          "remove it with: gitflash wt remove #{path} --force"
      end

      def no_snapshots
        ui.report(status: 'noop', result: { snapshot: nil },
                  text: 'No snapshots of this worktree to undo. `gitflash snapshots` lists all: ' \
                        'run `gitflash undo ID` in the worktree a snapshot was taken in (an ' \
                        'ID from elsewhere works here only for a branches-only snapshot)')
      end

      def nothing_to_undo(plan)
        text = "Nothing to undo: the repository already matches snapshot #{plan[:snapshot]}"
        text = "#{text}, except:\n#{describe(plan)}" if plan[:skipped]&.any?
        ui.report(status: 'noop', plan: plan, result: { snapshot: plan[:snapshot] }, text: text)
      end

      def summary(snapshot, plan)
        "You are about to restore snapshot #{snapshot.id} " \
          "(#{snapshot.reason}, #{snapshot.created_at}):\n#{describe(plan)}"
      end

      def describe(plan)
        lines = branch_lines(plan)
        if plan[:recreate_worktree]
          lines << "* add worktree #{TerminalText.line(plan[:recreate_worktree])} again"
        end
        lines << head_line(plan[:head]) if plan[:head] && !plan[:recreate_worktree]
        (lines + file_lines(plan)).join("\n")
      end

      def file_lines(plan)
        lines = []
        lines << '* restore tracked, staged and untracked files' if plan[:worktree]
        lines << "* restore #{plan[:stashes].size} stash entries" if plan[:stashes].any?
        lines
      end

      def skipped_line(skip)
        "* leave #{skip[:branch]} alone: checked out in #{TerminalText.line(skip[:worktree])}; " \
          "to move it back, run there: git reset --keep #{skip[:to]}"
      end

      def branch_lines(plan) = [*plan[:branches], *plan[:skipped]].map { |c| branch_line(c) }

      def branch_line(change)
        return skipped_line(change) if change[:worktree]

        target = change[:to][0, 7]
        return "* recreate #{change[:branch]} at #{target}" unless change[:from]

        "* move #{change[:branch]} back to #{target}"
      end

      def head_line(head) = "* switch HEAD from #{short(head[:from])} to #{short(head[:to])}"

      def short(ref) = ref.to_s.match?(/\A\h{40}\z/) ? ref[0, 7] : ref.to_s
    end
  end
end
