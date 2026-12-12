# frozen_string_literal: true

require 'json'
require 'securerandom'
require 'time'

module Gitflash
  # Creates, lists and deletes snapshots.
  #
  # Each snapshot is one commit under refs/gitflash/snapshots/<id>. Its message is the snapshot
  # metadata as JSON, its tree is empty, and its parents are every commit the snapshot refers
  # to, so git keeps them all as long as the ref exists. Nothing outside git's own object store
  # is written, and linked worktrees share the snapshots.
  class Snapshots
    REF_PREFIX = 'refs/gitflash/snapshots/'
    SCOPES = %w[branches head worktree stashes].freeze

    # `limit` overrides the `snapshot_limit` setting (see #prune)
    def initialize(bash: Git::BashCommand, clock: -> { Time.now }, limit: nil)
      @bash = bash
      @clock = clock
      @limit = limit
      @capture = StateCapture.new(bash: bash)
    end

    # Saves the current state. `branches` limits the recorded branches (nil records all).
    # Returns the latest snapshot instead, marked `reused?`, when nothing changed since it was
    # taken: its id is older than the change, but undo with it restores the state before it.
    # `keep` names snapshots the size budget must not delete, such as the one undo restores.
    def create(reason:, scope: SCOPES, branches: nil, keep: [])
      state = @capture.call(scope, branches)
      latest = list.first
      return ReusedSnapshot.new(latest) if latest&.state == state

      snapshot = store(Snapshot.new(**identity, reason: reason, **state))
      prune_after_store(keep + [snapshot.id])
      snapshot
    end

    # Applies the size budget: deletes every snapshot past the newest `snapshot_limit`, except
    # those in `keep`, the same way `gc` deletes them. Returns the deleted ids.
    def prune(keep: [])
      old = list.drop(limit).reject { |snapshot| keep.include?(snapshot.id) }
      old.each { |snapshot| delete(snapshot.id) }
      old.map(&:id)
    end

    # Snapshots, newest first. A ref whose message is not a snapshot is skipped with a warning,
    # so one damaged ref cannot stop every command that lists or takes snapshots.
    # Ordered by the time inside each snapshot, not by ref name, so a ref named to sort first
    # cannot become the default for `undo`.
    def list
      git('for-each-ref', '--format=%(refname)%00%(contents:subject)', REF_PREFIX)
        .each_line(chomp: true).reject(&:empty?)
        .filter_map { |line| parse(*line.split("\0", 2)) }
        .sort_by { |snapshot| [Time.iso8601(snapshot.created_at), snapshot.id] }.reverse
    end

    def parse(ref, message)
      data = JSON.parse(message.to_s)
      raise TypeError, 'not an object' unless data.is_a?(Hash)

      checked(ref, Snapshot.from_h(data))
    rescue JSON::ParserError, TypeError, ArgumentError => e
      warn "gitflash: skipping #{TerminalText.line(ref)}, which is not a readable snapshot " \
           "(#{e.message.lines.first&.strip})"
      nil
    end

    def checked(ref, snapshot)
      Time.iso8601(snapshot.created_at.to_s)
      problem = SnapshotCheck.problem(ref, snapshot)
      raise TypeError, problem if problem

      snapshot
    end

    def find(id)
      list.find { |snapshot| snapshot.id == id }
    end

    def delete(id)
      git('update-ref', '-d', "#{REF_PREFIX}#{id}")
    end

    private

    def git(*)
      @bash.exec('git', *)
    end

    # The snapshot is already saved, so a failed prune must not stop the change it protects
    # (undo restores right after its own snapshot); the next snapshot prunes again
    def prune_after_store(keep)
      prune(keep: keep)
    rescue Gitflash::Error => e
      warn "gitflash: could not delete old snapshots (#{e.message.lines.first&.strip})"
    end

    def limit
      @limit ||= Config.load(root: Repo.new(bash: @bash).main_root).snapshot_limit
    end

    # Ids sort by time down to the microsecond, so several snapshots within one second still
    # list in the order they were taken; the random suffix keeps them unique.
    def identity
      now = @clock.call.utc
      id = "#{now.strftime('%Y%m%dT%H%M%S%6N')}-#{SecureRandom.hex(2)}"
      { id: id, created_at: now.iso8601(6) }
    end

    def store(snapshot)
      meta = @capture.commit_tree(@capture.empty_tree, parents: snapshot.object_ids,
                                                       message: JSON.generate(snapshot.to_h))
      git('update-ref', "#{REF_PREFIX}#{snapshot.id}", meta)
      snapshot
    end
  end
end
