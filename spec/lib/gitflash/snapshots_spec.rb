# frozen_string_literal: true

RSpec.describe Gitflash::Snapshots, :git_repo do
  subject(:snapshots) { described_class.new }

  before do
    commit_file('a', "1\n")
    git('branch', 'feature')
  end

  def tree_files(commit)
    git('ls-tree', '-r', '--name-only', commit).split
  end

  describe '#create' do
    it 'saves branches, HEAD and a clean working tree without file commits' do
      snapshot = snapshots.create(reason: 'test')

      expect(snapshot).to have_attributes(
        reason: 'test', scope: %w[branches head worktree stashes], index: nil, worktree: nil,
        head: { branch: 'main', sha: head_sha },
        branches: { 'feature' => head_sha, 'main' => head_sha }
      )
      expect(snapshot.worktree_path).to eq(File.realpath(Dir.pwd))
      expect(git('for-each-ref', 'refs/gitflash/snapshots/')).to include(snapshot.id)
    end

    it 'saves untracked files named like pathspec magic or with spaces at either end' do
      names = [':(exclude)*', ':(top)x', ' lead', 'trail ', 'keep.txt']
      names.each { |name| File.write(name, name) }

      snapshot = snapshots.create(reason: 'odd names')
      saved = git('ls-tree', '-r', '--name-only', '-z', snapshot.worktree).split("\0")
      expect(saved).to include(*names)
    end

    it 'saves edited, staged and untracked files without changing them' do
      File.write('a', "edited\n")
      commit_file('b')
      File.write('staged', "s\n")
      git('add', 'staged')
      File.write('untracked', "u\n")
      status = git('status', '--porcelain')

      snapshot = snapshots.create(reason: 'test')

      expect(tree_files(snapshot.worktree)).to eq(%w[a b staged untracked])
      expect(tree_files(snapshot.index)).to eq(%w[a b staged])
      expect(git('show', "#{snapshot.worktree}:a")).to eq("edited\n")
      expect(git('status', '--porcelain')).to eq(status)
    end

    it 'skips ignored files and untracked files over the size limit' do
      stub_const('Gitflash::StateCapture::MAX_UNTRACKED_FILE_BYTES', 10)
      File.write('.gitignore', "ignored\n")
      File.write('ignored', "x\n")
      File.write('large', 'x' * 20)

      snapshot = snapshots.create(reason: 'test')

      expect(tree_files(snapshot.worktree)).to eq(%w[.gitignore a])
      expect(snapshot.skipped_files).to eq(%w[large])
    end

    it 'leaves out an untracked file that disappears while the snapshot is taken' do
      File.write('gone', "x\n")
      File.write('stays', "y\n")
      allow(File).to receive(:lstat).and_wrap_original do |original, path|
        raise Errno::ENOENT, path if path.end_with?('/gone')

        original.call(path)
      end

      snapshot = snapshots.create(reason: 'test', scope: %w[worktree])
      expect(tree_files(snapshot.worktree)).to eq(%w[a stays])
    end

    it 'leaves out untracked files that snapshot_exclude matches, by path or name' do
      File.write('.gitflash.yml', "snapshot_exclude: ['*.pem', 'secrets/*']\n")
      git('add', '.gitflash.yml')
      git('commit', '-q', '-m', 'settings')
      FileUtils.mkdir_p(%w[secrets keys])
      File.write('secrets/token', 'x')
      File.write('keys/id.pem', 'x')
      File.write('notes.txt', 'keep')

      snapshot = snapshots.create(reason: 'test')
      expect(snapshot.excluded_files).to contain_exactly('secrets/token', 'keys/id.pem')
      files = git('ls-tree', '-r', '--name-only', snapshot.worktree).split
      expect(files).to include('notes.txt')
      expect(files).not_to include('secrets/token', 'keys/id.pem')
    end

    it 'saves stash entries' do
      File.write('a', "stashed\n")
      git('stash', '-q')
      expect(snapshots.create(reason: 'test').stashes).to eq([git('rev-parse', 'stash@{0}').strip])
    end

    it 'records only the requested scope and branches' do
      File.write('a', "edited\n")
      snapshot = snapshots.create(reason: 'test', scope: %w[branches], branches: %w[feature])

      expect(snapshot).to have_attributes(scope: %w[branches], branches: { 'feature' => head_sha },
                                          worktree: nil, stashes: [])
    end

    it 'returns the latest snapshot, marked as reused, when nothing changed' do
      first = snapshots.create(reason: 'first')
      expect(first.reused?).to be(false)
      again = snapshots.create(reason: 'second')
      expect(again).to have_attributes(id: first.id, reused?: true)

      File.write('a', "edited\n")
      third = snapshots.create(reason: 'third')
      expect(third).to have_attributes(reused?: false)
      expect(third.id).not_to eq(first.id)
    end

    it 'works before the first commit' do
      git('checkout', '-q', '--orphan', 'empty')
      git('rm', '-q', '--cached', 'a')
      snapshot = snapshots.create(reason: 'test', scope: %w[head worktree])

      expect(snapshot.head).to eq(branch: 'empty', sha: nil)
      expect(tree_files(snapshot.worktree)).to eq(%w[a])
    end

    it 'keeps saved commits reachable after their branch is deleted' do
      git('checkout', '-q', 'feature')
      commit_file('only-on-feature')
      tip = head_sha
      git('checkout', '-q', 'main')
      snapshots.create(reason: 'test')
      git('branch', '-D', 'feature')

      git('reflog', 'expire', '--expire-unreachable=now', '--all')
      git('gc', '-q', '--prune=now')
      expect(git('cat-file', '-t', tip)).to eq("commit\n")
    end
  end

  describe 'ordering' do
    it 'lists snapshots taken within the same second in the order they were taken' do
      times = [0.001r, 0.002r, 0.003r].map { |second| Time.utc(2026, 9, 27, 8, 0, second) }
      store = described_class.new(clock: -> { times.shift })
      ids = %w[one two three].map do |content|
        File.write('a', "#{content}\n")
        store.create(reason: content).id
      end

      expect(store.list.map(&:id)).to eq(ids.reverse)
    end
  end

  describe 'snapshots that cannot be trusted' do
    let(:good) { snapshots.create(reason: 'real') }

    # Writes a ref whose message is the good snapshot changed by `change`
    def plant(name, **change)
      data = good.to_h.merge(change).transform_keys(&:to_s)
      commit = git('commit-tree', '-m', JSON.generate(data), git('write-tree').strip).strip
      git('update-ref', "refs/gitflash/snapshots/#{name}", commit)
    end

    it 'skips a forged commit id, branch name or worktree path, and a ref named unlike its id' do
      plant('a', id: 'a', branches: { 'main' => '--upload-pack=evil' })
      plant('b', id: 'b', branches: { '-evil' => good.branches['main'] })
      plant('c', id: 'c', worktree_path: 'relative/path')
      plant('d', id: 'not-d')
      warnings = [
        'snapshots/a, which is not a readable snapshot (a commit id is not a full hex SHA)',
        'snapshots/b, which is not a readable snapshot (a branch name is not valid)',
        'snapshots/c, which is not a readable snapshot (worktree_path is not an absolute path)',
        'snapshots/d, which is not a readable snapshot (its name does not match its id)'
      ]
      expect { expect(snapshots.list.map(&:id)).to eq([good.id]) }
        .to output(Regexp.new(warnings.map { |line| Regexp.escape(line) }.join('.*'), Regexp::MULTILINE))
        .to_stderr
    end

    it 'skips fields of the wrong type and branch names git refuses, without raising' do
      plant('e', id: 'e', branches: [])
      plant('f', id: 'f', stashes: 'x')
      %w[feature/.hidden a.lock/b @ a//b].each_with_index do |name, index|
        plant("g#{index}", id: "g#{index}", branches: { name => good.branches['main'] })
      end
      expect { expect(snapshots.list.map(&:id)).to eq([good.id]) }
        .to output(/branches is not an object.*stashes is not a list.*branch name is not valid/m)
        .to_stderr
    end

    it 'orders by the time inside the snapshot, not by the ref name' do
      plant('99999999T999999999999-zzzz', id: '99999999T999999999999-zzzz',
                                          created_at: '2000-01-01T00:00:00.000000Z')
      expect(snapshots.list.first.id).to eq(good.id)
    end
  end

  describe 'snapshot_limit' do
    # Each snapshot needs a new state, or create reuses the latest one
    def take(count)
      Array.new(count) do |i|
        git('branch', "budget-#{i}")
        snapshots.create(reason: "step #{i}").id
      end
    end

    it 'deletes the oldest snapshots past the limit and keeps the newest ones' do
      File.write('.gitflash.yml', "snapshot_limit: 10\n")
      ids = take(13)

      expect(snapshots.list.map(&:id)).to eq(ids.last(10).reverse)
      expect(git('for-each-ref', '--format=%(refname)', 'refs/gitflash/snapshots/').split.size)
        .to eq(10)
    end

    it 'keeps every snapshot while the count is within the limit' do
      ids = take(3)

      expect(described_class.new(limit: 10).prune).to eq([])
      expect(snapshots.list.map(&:id)).to eq(ids.reverse)
    end

    it 'never deletes a snapshot named in keep, such as the one undo restores' do
      oldest, *rest = take(10)
      git('branch', 'one-more')

      described_class.new(limit: 10).create(reason: 'before undo', keep: [oldest])

      expect(snapshots.list.map(&:id)).to include(oldest, *rest)
      expect(snapshots.list.size).to eq(11)
    end

    it 'warns and still returns the saved snapshot when pruning fails' do
      take(10)
      git('branch', 'one-more')
      store = described_class.new(limit: 10)
      allow(store).to receive(:delete).and_raise(Gitflash::Git::CommandError, 'git failed')

      snapshot = nil
      expect { snapshot = store.create(reason: 'before undo') }
        .to output(/could not delete old snapshots \(git failed\)/).to_stderr
      expect(snapshots.list.first.id).to eq(snapshot.id)
      expect(snapshots.list.size).to eq(11)
    end
  end

  describe '#list, #find and #delete' do
    it 'lists newest first, finds by id and deletes' do
      old = snapshots.create(reason: 'old')
      File.write('a', "edited\n")
      new = snapshots.create(reason: 'new')

      expect(snapshots.list.map(&:id)).to eq([new.id, old.id])
      expect(snapshots.find(old.id)).to eq(old)
      snapshots.delete(old.id)
      expect(snapshots.list.map(&:id)).to eq([new.id])
    end
  end
end
