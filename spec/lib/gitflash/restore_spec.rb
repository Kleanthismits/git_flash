# frozen_string_literal: true

RSpec.describe Gitflash::Restore, :git_repo do
  let(:snapshots) { Gitflash::Snapshots.new }

  before do
    commit_file('a', "1\n")
    commit_file('b', "2\n")
    git('branch', 'feature')
  end

  def restore(snapshot)
    described_class.new(snapshots.find(snapshot.id))
  end

  it 'restores files after reset --hard and clean -fd' do
    File.write('a', "edited\n")
    File.write('staged', "s\n")
    git('add', 'staged')
    File.write('untracked', "u\n")
    before = git('status', '--porcelain')
    snapshot = snapshots.create(reason: 'test')
    tip = head_sha
    git('reset', '-q', '--hard', 'HEAD~1')
    git('clean', '-qfd')

    result = restore(snapshot)
    expect(result.plan).to include(worktree: true, head: nil)
    expect(result.apply).to be_nil
    expect(head_sha).to eq(tip)
    expect(git('status', '--porcelain')).to eq(before)
    expect(File.read('a')).to eq("edited\n")
  end

  it 'recreates a deleted branch and moves a moved one back' do
    snapshot = snapshots.create(reason: 'test', scope: %w[branches])
    old = head_sha
    git('branch', '-D', 'feature')
    commit_file('c')

    result = restore(snapshot)
    expect(result.plan[:branches]).to contain_exactly(
      { branch: 'feature', from: nil, to: old }, { branch: 'main', from: head_sha, to: old }
    )
    result.apply
    expect(branch_names).to eq(%w[feature main])
    expect(git('rev-parse', 'feature').strip).to eq(old)
  end

  it 'does not overwrite a branch that was created after the restore was planned' do
    snapshot = snapshots.create(reason: 'test', scope: %w[branches])
    old = head_sha
    git('branch', '-D', 'feature')
    result = restore(snapshot)
    expect(result.plan[:branches]).to eq([{ branch: 'feature', from: nil, to: old }])

    commit_file('c')
    git('branch', 'feature') # another process creates it after planning
    expect(result.apply).not_to be_nil
    expect(git('rev-parse', 'feature').strip).to eq(head_sha)
  end

  it 'switches HEAD back with a checkout that keeps local changes' do
    snapshot = snapshots.create(reason: 'test', scope: %w[head])
    git('checkout', '-q', 'feature')
    File.write('local', "keep\n")

    result = restore(snapshot)
    expect(result.plan[:head]).to eq(from: 'feature', to: 'main')
    result.apply
    expect(git('branch', '--show-current')).to eq("main\n")
    expect(File.read('local')).to eq("keep\n")
  end

  it 'restores branches and HEAD by their real names when tags have the same names' do
    git('tag', 'main')
    git('tag', 'feature')
    snapshot = snapshots.create(reason: 'test', scope: %w[branches head])
    expect(snapshot).to have_attributes(head: include(branch: 'main'),
                                        branches: include('main', 'feature'))
    git('checkout', '-q', '-b', 'other')
    git('branch', '-q', '-D', 'feature')

    result = restore(snapshot)
    expect(result.plan[:head]).to eq(from: 'other', to: 'main')
    expect(result.plan[:branches].map { |change| change[:branch] }).to eq(%w[feature])
    expect(result.apply).to be_nil
    expect(git('branch', '--show-current')).to eq("main\n")
    refs = git('for-each-ref', '--format=%(refname)', 'refs/heads/').split
    expect(refs).to contain_exactly('refs/heads/feature', 'refs/heads/main', 'refs/heads/other')
  end

  it 'restores dropped stash entries' do
    File.write('a', "stashed\n")
    git('stash', '-q')
    stash = git('rev-parse', 'stash@{0}').strip
    snapshot = snapshots.create(reason: 'test', scope: %w[stashes])
    git('stash', 'drop', '-q')

    restore(snapshot).apply
    expect(git('rev-parse', 'stash@{0}').strip).to eq(stash)
  end

  it 'leaves files and branches created after the snapshot alone' do
    snapshot = snapshots.create(reason: 'test')
    git('branch', 'later')
    File.write('later.txt', "new\n")

    restore(snapshot).apply
    expect(branch_names).to include('later')
    expect(File.read('later.txt')).to eq("new\n")
  end

  it 'leaves a branch checked out in another worktree alone and lists it as skipped' do
    Dir.mktmpdir do |dir|
      wt = File.join(dir, 'wt')
      git('worktree', 'add', '-q', wt, 'feature')
      snapshot = snapshots.create(reason: 'test', scope: %w[branches])
      old = head_sha
      Dir.chdir(wt) { commit_file('in-wt') }
      feature_tip = git('rev-parse', 'feature').strip
      commit_file('c')

      result = restore(snapshot)
      expect(result.plan[:skipped])
        .to eq([{ branch: 'feature', to: old, worktree: File.realpath(wt) }])
      expect(result.plan[:branches].map { |change| change[:branch] }).to eq(%w[main])
      expect(result.apply).to be_nil
      expect(git('rev-parse', 'feature').strip).to eq(feature_tip)
      expect(head_sha).to eq(old)
    end
  end

  it 'detaches HEAD at the saved commit when another worktree has its branch checked out' do
    Dir.mktmpdir do |dir|
      snapshot = snapshots.create(reason: 'test')
      saved = head_sha
      git('switch', '-q', 'feature')
      wt = File.join(dir, 'wt')
      git('worktree', 'add', '-q', wt, 'main')
      Dir.chdir(wt) { commit_file('in-wt') }

      result = restore(snapshot)
      expect(result.plan[:skipped].map { |skip| skip[:branch] }).to eq(%w[main])
      expect(result.plan[:head]).to eq(from: 'feature', to: saved)
      expect(result.apply).to be_nil
      expect(git('rev-parse', '--abbrev-ref', 'HEAD')).to eq("HEAD\n") # detached
      expect([head_sha, git('status', '--porcelain')]).to eq([saved, ''])
    end
  end

  it 'lists skipped branches in the plan for bringing back a removed worktree' do
    Dir.mktmpdir do |dir|
      feat = File.join(dir, 'feat')
      third = File.join(dir, 'third')
      git('worktree', 'add', '-q', '-b', 'feat', feat)
      git('worktree', 'add', '-q', '--detach', third)
      snapshot = Dir.chdir(feat) { snapshots.create(reason: 'test') }
      commit_file('c')
      git('worktree', 'remove', feat)

      plan = Dir.chdir(third) do
        Gitflash::WorktreeRevival.new(snapshots.find(snapshot.id), repo: Gitflash::Repo.new).plan
      end
      expect(plan[:skipped].map { |skip| skip[:branch] }).to eq(%w[main])
      expect(plan[:branches].map { |change| change[:branch] }).not_to include('main')
    end
  end

  it 'plans no file restore when the snapshot has no tree to restore' do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        git('init', '-q', '-b', 'main')
        snapshot = snapshots.create(reason: 'test', scope: %w[worktree])
        File.write('new.txt', "n\n")

        result = restore(snapshot)
        expect(result.plan[:worktree]).to be(false)
        expect(result).to be_empty
      end
    end
  end

  it 'has an empty plan when nothing changed' do
    expect(restore(snapshots.create(reason: 'test'))).to be_empty
  end
end
