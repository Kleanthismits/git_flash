# frozen_string_literal: true

RSpec.describe Gitflash::Repo, :git_repo do
  subject(:repo) { described_class.new }

  before do
    commit_file('a')
    commit_file('b')
  end

  describe '#ensure_work_tree!' do
    it 'passes inside a work tree' do
      expect { repo.ensure_work_tree! }.not_to raise_error
    end

    it 'raises outside a git repository' do
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) do
          expect {
            described_class.new.ensure_work_tree!
          }.to raise_error(Gitflash::Error, 'Not a git repository')
        end
      end
    end
  end

  describe '#branches' do
    before do
      git('branch', 'merged-one')
      git('checkout', '-q', '-b', 'feature')
      commit_file('c', message: "Subject with\ttab and spaces")
      git('checkout', '-q', 'main')
    end

    it 'returns every local branch with its last commit' do
      feature = repo.branches.find { |branch| branch.name == 'feature' }

      expect(repo.branches.map(&:name)).to eq(%w[feature main merged-one])
      expect(feature).to have_attributes(
        current: false, default: false, upstream: nil, upstream_gone: false,
        ahead: 0, behind: 0, merged: nil, last_commit_author: 'Spec',
        last_commit_subject: "Subject with\ttab and spaces"
      )
      expect(feature.last_commit_at).to be_within(60).of(Time.now)
    end

    it 'marks the current and default branch' do
      main = repo.branches.find { |branch| branch.name == 'main' }
      expect(main).to have_attributes(current: true, default: true)
    end

    it 'reports merge status into the default branch on request' do
      merged = repo.branches(merged_status: true).to_h { |branch| [branch.name, branch.merged] }
      expect(merged).to eq('feature' => false, 'main' => true, 'merged-one' => true)
    end

    it 'reports upstream tracking' do
      git('branch', '--set-upstream-to=main', 'feature')
      feature = repo.branches.find { |branch| branch.name == 'feature' }

      expect(feature).to have_attributes(upstream: 'main', ahead: 1, behind: 0,
                                         upstream_gone: false)
    end

    it 'reports a deleted upstream as gone' do
      git('branch', 'temp')
      git('branch', '--set-upstream-to=temp', 'feature')
      git('branch', '-D', 'temp')
      feature = repo.branches.find { |branch| branch.name == 'feature' }

      expect(feature.upstream_gone).to be(true)
    end
  end

  describe '#toplevel' do
    it 'keeps whitespace at the end of the directory name' do
      Dir.mktmpdir('gitflash-repo') do |dir|
        spaced = File.join(File.realpath(dir), 'with space ')
        FileUtils.mkdir_p(spaced)
        Dir.chdir(spaced) do
          git('init', '-q')
          expect(described_class.new.toplevel).to eq(spaced)
        end
      end
    end
  end

  describe '#toplevel with a carriage return at the end of the path' do
    it 'removes only the newline git adds' do
      Dir.mktmpdir('gitflash-repo') do |dir|
        odd = File.join(File.realpath(dir), "cr\r")
        FileUtils.mkdir_p(odd)
        Dir.chdir(odd) do
          git('init', '-q')
          expect(described_class.new.toplevel).to eq(odd)
        end
      end
    end
  end

  describe '#default_branch' do
    it 'falls back to master when main does not exist' do
      git('branch', '-m', 'main', 'master')
      expect(repo.default_branch).to eq('master')
    end

    it 'is nil without main, master or origin/HEAD' do
      git('branch', '-m', 'main', 'trunk')
      expect(repo.default_branch).to be_nil
      expect(repo.branches(merged_status: true).map(&:merged)).to eq([nil])
    end

    it 'follows origin/HEAD' do
      git('branch', 'develop')
      git('update-ref', 'refs/remotes/origin/develop', 'develop')
      git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/develop')

      expect(repo.default_branch).to eq('develop')
    end

    it 'follows origin/HEAD even when a tag is named like the remote branch' do
      git('branch', 'develop')
      git('update-ref', 'refs/remotes/origin/develop', 'develop')
      git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/develop')
      git('tag', 'origin/develop')

      expect(repo.default_branch).to eq('develop')
      expect(repo.branches.find { |branch| branch.name == 'develop' }).to be_default
    end

    it 'keeps branch names when a tag has the same name' do
      git('branch', 'develop')
      git('tag', 'develop')

      expect(repo.branches.map(&:name)).to contain_exactly('main', 'develop')
    end

    it 'keeps the name of a default branch that itself starts with refs/heads/' do
      git('branch', 'refs/heads/develop')
      git('update-ref', 'refs/remotes/origin/refs/heads/develop', 'refs/heads/refs/heads/develop')
      git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/refs/heads/develop')

      expect(repo.default_branch).to eq('refs/heads/develop')
      expect(repo.branches.find(&:default?).name).to eq('refs/heads/develop')
    end

    it 'ignores an origin/HEAD that points outside refs/remotes/origin/' do
      git('update-ref', 'refs/remotes/elsewhere', 'HEAD')
      git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/elsewhere')

      expect(repo.default_branch).to eq('main')
    end
  end

  describe '#current_branch' do
    it 'returns the checked out branch' do
      expect(repo.current_branch).to eq('main')
    end

    it 'is nil on a detached HEAD' do
      git('checkout', '-q', '--detach')
      expect(repo.current_branch).to be_nil
    end
  end

  describe '#commits' do
    it 'returns commits newest first' do
      expect(repo.commits.map(&:subject)).to eq(['Add b', 'Add a'])
      expect(repo.commits.first.label).to eq("#{head_sha[0, 7]} - Add b")
    end

    it 'respects the limit' do
      expect(repo.commits(limit: 1).size).to eq(1)
    end

    it 'is empty on a branch without commits' do
      git('checkout', '-q', '--orphan', 'empty')
      expect(repo.commits).to eq([])
    end
  end

  describe '#resolve_commit' do
    it 'returns the full sha of a reference' do
      expect(repo.resolve_commit('HEAD')).to eq(head_sha)
    end

    it 'returns nil for an unknown reference' do
      expect(repo.resolve_commit('nope')).to be_nil
    end
  end

  describe '#short_sha' do
    it 'gives the full sha when git cannot shorten it' do
      sha = head_sha
      git('config', 'core.abbrev', 'bogus')
      expect(repo.short_sha(sha)).to eq(sha)
    end
  end

  describe 'changes' do
    it 'checks out a branch even when a file has the same name' do
      git('branch', 'a')
      expect(repo.checkout('a')).to be_success
      expect(repo.current_branch).to eq('a')
    end

    it 'never lets a branch named like an option become one' do
      git('update-ref', 'refs/heads/--force', 'HEAD~1')
      File.write('a', 'changed')

      expect { repo.checkout('--force') }
        .to raise_error(Gitflash::UsageError, /Invalid branch name/)
      expect(File.read('a')).to eq('changed')
    end

    it 'keeps uncommitted changes when switching' do
      git('branch', 'other')
      File.write('a', 'changed')

      expect(repo.checkout('other')).to be_success
      expect(File.read('a')).to eq('changed')
    end

    it 'deletes a branch named like an option only as a branch name' do
      git('update-ref', 'refs/heads/--force', 'HEAD')

      expect(repo.delete_branch('--force')).to be_success
      expect(branch_names).to eq(%w[main])
    end

    it 'does not resolve an option-like commit reference' do
      expect(repo.resolve_commit('--help')).to be_nil
    end

    it 'keeps an unmerged branch unless forced' do
      git('checkout', '-q', '-b', 'feature')
      commit_file('c')
      git('checkout', '-q', 'main')

      result = repo.delete_branch('feature')
      expect(result).not_to be_success
      expect(result.output).to include('not fully merged')
      expect(repo.delete_branch('feature', force: true)).to be_success
      expect(branch_names).to eq(%w[main])
    end

    it 'resets in the given mode' do
      first = git('rev-parse', 'HEAD~1').strip
      expect(repo.reset(first, mode: 'soft')).to be_success
      expect(head_sha).to eq(first)
      expect(git('diff', '--cached', '--name-only')).to eq("b\n")
    end
  end
end
