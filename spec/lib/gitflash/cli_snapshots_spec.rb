# frozen_string_literal: true

RSpec.describe Gitflash::Cli, :git_repo do
  let(:tty) { false }

  before do
    allow($stdin).to receive(:tty?).and_return(tty)
    commit_file('a', "1\n")
    git('branch', 'feature')
  end

  def snapshot_ids
    Gitflash::Snapshots.new.list.map(&:id)
  end

  describe 'a change whose state was already saved' do
    it 'hands back the earlier snapshot and says so' do
      first = run_cli('delete', 'feature', '--yes', '--json').json['undo']
      expect(first).not_to have_key('reused')
      git('branch', 'feature')

      json = run_cli('delete', 'feature', '--yes', '--json').json
      expect(json['undo']).to include('snapshot' => first['snapshot'], 'reused' => true)
      git('branch', 'feature')
      expect(run_cli('delete', 'feature', '--yes').stdout)
        .to end_with("Undo with: gitflash undo #{first['snapshot']} (an earlier snapshot: " \
                     "nothing had changed since it was taken)\n")
    end
  end

  describe 'undo after a gitflash change' do
    it 'recreates a deleted branch from the undo in the result' do
      undo = run_cli('delete', 'feature', '--yes', '--json').json['undo']
      expect(branch_names).to eq(%w[main])

      json = run_cli('undo', undo['snapshot'], '--yes', '--json').json
      expect(json).to include('status' => 'done', 'result' => { 'snapshot' => undo['snapshot'] })
      expect(json.dig('plan', 'branches'))
        .to eq([{ 'branch' => 'feature', 'from' => nil, 'to' => head_sha }])
      expect(branch_names).to eq(%w[feature main])
    end

    it 'restores the latest snapshot by default and can undo the undo' do
      File.write('a', "edited\n")
      run_cli('reset', 'HEAD', '--hard', '--yes')
      expect(File.read('a')).to eq("1\n")

      first = run_cli('undo', '--yes', '--json').json
      expect(File.read('a')).to eq("edited\n")

      run_cli('undo', first.dig('undo', 'snapshot'), '--yes')
      expect(File.read('a')).to eq("1\n")
    end

    it 'requires --yes without a terminal and shows the plan with --dry-run' do
      run_cli('delete', 'feature', '--yes')

      expect(run_cli('undo', '--json').json).to include('status' => 'confirmation_required')
      expect(run_cli('undo', '--dry-run').stdout).to include('recreate feature')
      expect(branch_names).to eq(%w[main])
    end
  end

  describe 'undo errors' do
    it 'is a noop without snapshots' do
      expect(run_cli('undo', '--json').json).to include('status' => 'noop')
    end

    it 'is a noop when the repository already matches' do
      run_cli('snapshot')
      expect(run_cli('undo', '--yes').stdout).to start_with('Nothing to undo')
    end

    it 'rejects an unknown snapshot' do
      error = run_cli('undo', 'nope', '--json').json['error']
      expect(error).to include('code' => 'unknown_snapshot')
    end

    it 'refuses to restore files of another worktree' do
      id = run_cli('snapshot', '--json').json.dig('undo', 'snapshot')
      Dir.mktmpdir do |dir|
        git('worktree', 'add', '-q', "#{dir}/wt", 'feature')
        Dir.chdir("#{dir}/wt") do
          error = run_cli('undo', id, '--yes', '--json').json['error']
          expect(error).to include('code' => 'wrong_worktree')
        end
      end
    end
  end

  describe 'snapshot and snapshots' do
    it 'saves on request and lists newest first' do
      first = run_cli('snapshot', '--message', 'before refactor', '--json').json
      expect(first.dig('result', 'snapshot')).to include('reason' => 'before refactor')

      File.write('a', "edited\n")
      second = run_cli('snapshot', '--scope', 'worktree', '--json').json
      expect(second.dig('result', 'snapshot', 'scope')).to eq(%w[worktree])

      ids = run_cli('snapshots', '--json').json.dig('result', 'snapshots').map { |s| s['id'] }
      expect(ids).to eq([second.dig('undo', 'snapshot'), first.dig('undo', 'snapshot')])
      expect(run_cli('snapshots').stdout).to include('before refactor')
    end

    it 'rejects an unknown scope' do
      error = run_cli('snapshot', '--scope', 'nope', '--json').json['error']
      expect(error).to include('code' => 'invalid_options')
    end
  end

  describe 'gc' do
    it 'deletes snapshots older than the given days' do
      run_cli('snapshot')
      expect(run_cli('gc', '--older-than', '1', '--json').json).to include('status' => 'noop')

      travel = Time.now + (3 * 86_400)
      allow(Time).to receive(:now).and_return(travel)
      required = run_cli('gc', '--older-than', '1', '--json').json
      expect(required).to include('status' => 'confirmation_required')
      token = required.dig('error', 'confirm_token')
      expect(required.dig('error', 'message')).to include("--confirm #{token}", 'cannot revert')

      expect(run_cli('gc', '--older-than', '1', '--yes', '--json').json['status'])
        .to eq('confirmation_required')
      expect(run_cli('gc', '--older-than', '1', '--confirm', 'nottoken', '--json').json['status'])
        .to eq('confirmation_required')
      done = run_cli('gc', '--older-than', '1', '--confirm', token, '--json').json
      expect(done.dig('result', 'deleted').size).to eq(1)
      expect(snapshot_ids).to eq([])
    end

    it 'refuses a number of days that would select every snapshot' do
      run_cli('snapshot')
      %w[0 -1 0.5 1e3 abc].each do |days|
        run = run_cli('gc', '--older-than', days, '--yes', '--json')
        expect(run.status).to eq(2)
        expect(run.json['error']).to include('code' => 'invalid_options')
      end
      expect(snapshot_ids.size).to eq(1)
    end
  end

  describe 'hook claude' do
    before { allow($stdin).to receive(:tty?).and_return(false) }

    it 'prints a note instead of waiting when a person runs it in a terminal' do
      allow($stdin).to receive(:tty?).and_return(true)
      allow($stdin).to receive(:read).and_raise('must not read the terminal')

      run = run_cli('hook', 'claude')
      expect(run).to have_attributes(status: 0, stderr: '')
      expect(run.stdout).to include('run by Claude Code, not by hand', 'gitflash hook install',
                                    'gitflash hook status')
    end

    it 'is left out of the hook command list but still has help' do
      listing = run_cli('hook', 'help').stdout
      expect(listing).to include('hook install', 'hook status')
      expect(listing).not_to include('hook claude')
      expect(run_cli('hook', 'help',
                     'claude').stdout).to include('PostToolUse', 'Not meant to be run by hand')
      expect(run_cli('help').stdout).to include('Claude Code and Codex hooks: install them')
    end

    it 'prints the Claude hook output for a destructive command' do
      input = JSON.generate(tool_name: 'Bash', cwd: Dir.pwd,
                            tool_input: { command: 'git branch -D feature' })
      allow($stdin).to receive(:read).and_return(input)

      output = JSON.parse(run_cli('hook', 'claude').stdout)
      expect(output.dig('hookSpecificOutput', 'additionalContext')).to include('gitflash undo')
    end

    it 'exits early for commands that do not mention git' do
      bin = File.expand_path('../../../bin/gitflash', __dir__)
      lib = File.expand_path('../../../lib', __dir__)
      input = JSON.generate(tool_name: 'Bash', tool_input: { command: 'ls -la' })
      stdout, _stderr, status = Open3.capture3(RbConfig.ruby, '-I', lib, bin, 'hook', 'claude',
                                               stdin_data: input)
      expect([stdout, status.exitstatus]).to eq(['', 0])
    end

    # Runs bin/gitflash hook claude; returns whether the rest of gitflash was loaded
    def hook_path(command)
      bin = File.expand_path('../../../bin/gitflash', __dir__)
      lib = File.expand_path('../../../lib', __dir__)
      input = JSON.generate(tool_name: 'Bash', cwd: '/code/git_repo', transcript_path: '/git.jsonl',
                            tool_input: { command: command })
      Dir.mktmpdir do |dir|
        probe = File.join(dir, 'probe.rb')
        File.write(probe, 'at_exit { $stderr.print(defined?(Gitflash::Cli) ? "loaded" : "fast") }')
        _stdout, stderr, _status = Open3.capture3(RbConfig.ruby, '-I', lib, '-r', probe, bin,
                                                  'hook', 'claude', stdin_data: input)
        stderr[/(loaded|fast)\z/]
      end
    end

    it 'exits early when only the paths in the input mention git' do
      expect(hook_path('ls -la | wc -l')).to eq('fast')
    end

    it 'takes the full path for commands that can spell git without the word' do
      ["g''it reset --hard", 'g\\it reset --hard', '$G reset --hard', '/usr/bin/g?t reset',
       'GIT reset --hard'].each { |command| expect(hook_path(command)).to eq('loaded') }
    end

    it 'never fails the agent on bad input' do
      allow($stdin).to receive(:read).and_return('not json')
      expect(run_cli('hook', 'claude'))
        .to have_attributes(status: 0, stdout: '', stderr: /gitflash hook/)
    end

    it 'asks or blocks on an error in ask and deny mode, so the protection stays on' do
      allow($stdin).to receive(:read).and_return('not json')
      %w[ask deny].each do |mode|
        run = run_cli('hook', 'claude', '--mode', mode)
        expect(run.status).to eq(0)
        output = JSON.parse(run.stdout)['hookSpecificOutput']
        expect(output).to include('permissionDecision' => mode)
        expect(output['permissionDecisionReason']).to include('could not check this command')
      end
    end

    it 'exits 2 in ask and deny mode when no answer can be written, and 0 in snapshot mode' do
      allow($stdin).to receive(:read).and_raise(IOError, 'closed stream')
      expect(run_cli('hook', 'claude', '--mode', 'deny'))
        .to have_attributes(status: 2, stdout: '', stderr: /closed stream/)
      expect(run_cli('hook', 'claude', '--mode', 'ask')).to have_attributes(status: 2)
      expect(run_cli('hook', 'claude')).to have_attributes(status: 0)
    end

    it 'never decides about a PostToolUse input that fails' do
      input = JSON.generate(hook_event_name: 'PostToolUse', tool_name: 'Bash', cwd: Dir.pwd,
                            tool_input: { command: 'git checkout -b x' })
      allow($stdin).to receive(:read).and_return(input)
      allow(Gitflash::Hook::BranchMarker).to receive(:new).and_return(double(call: nil))
      allow_any_instance_of(Gitflash::Hook::Claude).to receive(:after_command).and_raise('boom')
      expect(run_cli('hook', 'claude', '--mode', 'deny'))
        .to have_attributes(status: 0, stdout: '', stderr: /boom/)
    end
  end

  # A settings group running the gitflash hook under the given tool matcher
  def hook_group(matcher)
    { 'matcher' => matcher,
      'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook claude' }] }
  end

  describe 'hook install' do
    let(:root) { File.realpath(Dir.pwd) }
    let(:settings) { File.join(root, '.claude', 'settings.local.json') }

    it 'adds the hook to the local settings and keeps other settings' do
      FileUtils.mkdir_p('.claude')
      File.write(settings, JSON.generate('permissions' => { 'allow' => ['Bash(ls)'] }))

      json = run_cli('hook', 'install', '--json').json
      expect(json).to include('command' => 'hook install', 'status' => 'done')
      expect(json['result']).to include('scope' => 'local', 'file' => settings)
      written = JSON.parse(File.read(settings))
      expect(written['permissions']).to eq('allow' => ['Bash(ls)'])
      expect(written.dig('hooks', 'PreToolUse', 0)).to eq(
        'matcher' => 'Bash',
        'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook claude', 'timeout' => 30 }]
      )
      expect(run_cli('hook', 'install', '--json').json).to include('status' => 'noop')
    end

    it 'also adds the PostToolUse hook that marks agent branches, once' do
      run_cli('hook', 'install')
      run_cli('hook', 'install', '--mode', 'ask')
      written = JSON.parse(File.read(settings))
      expect(written.dig('hooks', 'PostToolUse', 0)).to eq(
        'matcher' => 'Bash',
        'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook claude', 'timeout' => 30 }]
      )
      expect(written.dig('hooks', 'PostToolUse').size).to eq(1)
      expect(run_cli('hook', 'install', '--mode', 'ask', '--json').json['status']).to eq('noop')
    end

    it 'keeps the installed mode when run again without --mode' do
      run_cli('hook', 'install', '--mode', 'deny')
      json = run_cli('hook', 'install', '--json').json
      expect(json['status']).to eq('noop')
      expect(json['result'])
        .to include('mode' => 'deny', 'command' => 'gitflash hook claude --mode deny')
    end

    it 'reads the installed mode as a shell does, and refuses one it cannot read' do
      FileUtils.mkdir_p('.claude')
      {
        'gitflash hook claude --mode  deny' => 'deny', 'gitflash hook claude --mode "ask"' => 'ask',
        'gitflash hook claude --mode=deny' => 'deny'
      }.each do |command, mode|
        group = { 'matcher' => 'Bash', 'hooks' => [{ 'type' => 'command', 'command' => command }] }
        File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [group] }))
        expect(run_cli('hook', 'install', '--json').json.dig('result', 'mode')).to eq(mode)
      end

      group = { 'matcher' => 'Bash',
                'hooks' => [{ 'type' => 'command',
                              'command' => 'gitflash hook claude --mode bogus' }] }
      File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [group] }))
      run = run_cli('hook', 'install', '--json')
      expect(run.json['error']).to include('code' => 'invalid_settings')
    end

    it 'adds PostToolUse to an older deny install without turning deny off' do
      FileUtils.mkdir_p('.claude')
      command = { 'type' => 'command', 'command' => 'gitflash hook claude --mode deny' }
      pre = { 'matcher' => 'Bash', 'hooks' => [command] }
      File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [pre] }))

      expect(run_cli('hook', 'install', '--json').json['status']).to eq('done')
      written = JSON.parse(File.read(settings))
      expect(written.dig('hooks', 'PreToolUse', 0, 'hooks', 0, 'command'))
        .to eq('gitflash hook claude --mode deny')
    end

    it 'refuses a weaker mode unless --downgrade is given, and reports the change' do
      run_cli('hook', 'install', '--mode', 'deny')
      refused = run_cli('hook', 'install', '--mode', 'snapshot', '--json')
      expect(refused.status).to eq(2)
      expect(refused.json.dig('error', 'message')).to include('deny mode', '--downgrade')

      done = run_cli('hook', 'install', '--mode', 'ask', '--downgrade', '--json').json
      expect(done['result']).to include('mode' => 'ask', 'previous_mode' => 'deny')
      expect(run_cli('hook', 'install', '--mode', 'deny', '--json').json['result'])
        .to include('mode' => 'deny', 'previous_mode' => 'ask')
    end

    it 'writes the file in one step and keeps its permissions' do
      FileUtils.mkdir_p('.claude')
      File.write(settings, '{}')
      File.chmod(0o600, settings)
      run_cli('hook', 'install')
      expect(File.stat(settings).mode & 0o777).to eq(0o600)
      expect(Dir.children('.claude')).to eq(['settings.local.json'])
    end

    it 'leaves the settings as they were when writing fails' do
      FileUtils.mkdir_p('.claude')
      File.write(settings, '{"keep": true}')
      allow(File).to receive(:rename).and_raise(Errno::ENOSPC)
      run = run_cli('hook', 'install', '--json')
      expect(run.json['error']).to include('code' => 'invalid_settings')
      expect(File.read(settings)).to eq('{"keep": true}')
      expect(Dir.children('.claude')).to eq(['settings.local.json'])
    end

    it 'refuses hooks it cannot add to, without writing' do
      FileUtils.mkdir_p('.claude')
      ['{"hooks": {"PreToolUse": {}}}', '{"hooks": {"PreToolUse": {"matcher": "Bash"}}}',
       '{"hooks": {"PreToolUse": null}}', '{"hooks": {"PreToolUse": ["x"]}}'].each do |content|
        File.write(settings, content)
        run = run_cli('hook', 'install', '--json')
        expect(run.json['error']).to include('code' => 'invalid_settings')
        expect(File.read(settings)).to eq(content)
      end
    end

    it 'adds the PostToolUse hook to an install that only has PreToolUse' do
      FileUtils.mkdir_p('.claude')
      pre = { 'matcher' => 'Bash',
              'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook claude' }] }
      File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [pre] }))

      json = run_cli('hook', 'install', '--json').json
      expect(json['status']).to eq('done')
      written = JSON.parse(File.read(settings))
      expect(written.dig('hooks', 'PreToolUse')).to eq([pre])
      expect(written.dig('hooks', 'PostToolUse', 0, 'hooks', 0,
                         'command')).to eq('gitflash hook claude')
    end

    it 'does not count a gitflash hook under another tool matcher as installed' do
      FileUtils.mkdir_p('.claude')
      other = hook_group('Edit')
      File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [other],
                                                      'PostToolUse' => [other] }))

      expect(run_cli('hook', 'install', '--json').json['status']).to eq('done')
      hooks = JSON.parse(File.read(settings))['hooks']
      matchers = hooks.values_at('PreToolUse', 'PostToolUse').map do |groups|
        groups.map { |group| group['matcher'] }
      end
      expect(matchers).to eq([%w[Edit Bash], %w[Edit Bash]])
    end

    it 'accepts a matcher that covers Bash, such as an alternation or an empty one' do
      FileUtils.mkdir_p('.claude')
      File.write(settings, JSON.generate('hooks' => { 'PreToolUse' => [hook_group('Bash|Edit')],
                                                      'PostToolUse' => [hook_group('')] }))

      expect(run_cli('hook', 'install', '--json').json['status']).to eq('noop')
    end

    it 'says which sessions it applies to' do
      stdout = run_cli('hook', 'install').stdout
      expect(stdout).to include("Installed the gitflash hook in #{settings}")
      expect(stdout).to include("applies to Claude Code sessions in #{root}")
    end

    it 'writes the local settings at the main checkout from a linked worktree' do
      Dir.mktmpdir do |dir|
        git('worktree', 'add', '-q', "#{dir}/wt", 'feature')
        Dir.chdir("#{dir}/wt") { run_cli('hook', 'install') }
      end
      expect(File).to exist(settings)
    end

    it 'updates the mode of an installed hook' do
      run_cli('hook', 'install')
      run_cli('hook', 'install', '--mode', 'ask')
      hooks = JSON.parse(File.read(settings)).dig('hooks', 'PreToolUse')
      expect(hooks.size).to eq(1)
      expect(hooks.dig(0, 'hooks', 0, 'command')).to eq('gitflash hook claude --mode ask')
    end

    it 'writes the user settings from any directory' do
      Dir.mktmpdir do |home|
        allow(Dir).to receive(:home).and_return(home)
        Dir.chdir(home) { run_cli('hook', 'install', '--scope', 'user') }
        expect(File).to exist(File.join(home, '.claude', 'settings.json'))
      end
    end

    it 'refuses to write through a symbolic link in the repository' do
      FileUtils.mkdir_p('.claude')
      target = File.join(Dir.mktmpdir, 'global-settings.json')
      File.write(target, JSON.generate('hooks' => {}))
      File.symlink(target, settings)

      error = run_cli('hook', 'install', '--json').json['error']
      expect(error).to include('code' => 'invalid_settings')
      expect(error['message']).to include('symbolic link')
      expect(File.read(target)).to eq(JSON.generate('hooks' => {}))
    end

    it 'refuses a .claude directory that is a symbolic link' do
      real = Dir.mktmpdir
      File.symlink(real, '.claude')

      error = run_cli('hook', 'install', '--scope', 'project', '--json').json['error']
      expect(error).to include('code' => 'invalid_settings')
      expect(Dir.children(real)).to be_empty
    end

    it 'writes the user settings through a link whose target does not exist yet' do
      Dir.mktmpdir do |home|
        real = File.join(home, 'dotfiles', 'settings.json')
        FileUtils.mkdir_p([File.dirname(real), File.join(home, '.claude')])
        File.symlink(real, File.join(home, '.claude', 'settings.json'))
        allow(Dir).to receive(:home).and_return(home)

        expect(run_cli('hook', 'install', '--scope', 'user', '--json').json['status']).to eq('done')
        expect(JSON.parse(File.read(real)).dig('hooks', 'PreToolUse')).not_to be_nil
        expect(File.symlink?(File.join(home, '.claude', 'settings.json'))).to be(true)
      end
    end

    it 'still writes the user settings when that file is a link (dotfiles)' do
      Dir.mktmpdir do |home|
        real = File.join(home, 'dotfiles-settings.json')
        File.write(real, '{}')
        FileUtils.mkdir_p(File.join(home, '.claude'))
        File.symlink(real, File.join(home, '.claude', 'settings.json'))
        allow(Dir).to receive(:home).and_return(home)

        expect(run_cli('hook', 'install', '--scope', 'user', '--json').json['status']).to eq('done')
        expect(JSON.parse(File.read(real)).dig('hooks', 'PreToolUse')).not_to be_nil
        expect(File.symlink?(File.join(home, '.claude', 'settings.json'))).to be(true)
      end
    end

    it 'refuses invalid settings files' do
      FileUtils.mkdir_p('.claude')
      File.write(settings, '{ nope')
      error = run_cli('hook', 'install', '--json').json['error']
      expect(error).to include('code' => 'invalid_settings')
    end
  end

  describe 'hook status' do
    let(:home) { Dir.mktmpdir }
    let(:bin) { Dir.mktmpdir }

    before do
      allow(Dir).to receive(:home).and_return(home)
      File.write(File.join(bin, 'gitflash'), '')
      File.chmod(0o755, File.join(bin, 'gitflash'))
      stub_const('ENV', ENV.to_h.merge('PATH' => "#{bin}:#{ENV.fetch('PATH')}"))
    end

    after { FileUtils.rm_rf([home, bin]) }

    def status_files(json)
      json.dig('result', 'files').to_h { |file| [file['scope'], file['installed']] }
    end

    it 'is not active before installing' do
      json = run_cli('hook', 'status', '--json').json
      expect(json).to include('command' => 'hook status', 'status' => 'done')
      expect(json.dig('result', 'active')).to be(false)
      expect(status_files(json)).to eq('local' => false, 'project' => false, 'user' => false)
      expect(run_cli('hook', 'status').stdout)
        .to start_with('gitflash hook: not active (run `gitflash hook install`)')
    end

    it 'reports false, not null, when gitflash is not on PATH' do
      run_cli('hook', 'install')
      stub_const('ENV', ENV.to_h.merge('PATH' => ''))
      expect(run_cli('hook', 'status', '--json').json['result'])
        .to include('active' => false, 'marking' => false, 'executable' => nil)
    end

    it 'says when branch marking is off in an older install' do
      FileUtils.mkdir_p('.claude')
      pre = { 'matcher' => 'Bash',
              'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook claude' }] }
      File.write('.claude/settings.local.json', JSON.generate('hooks' => { 'PreToolUse' => [pre] }))

      json = run_cli('hook', 'status', '--json').json
      expect(json['result']).to include('active' => true, 'marking' => false)
      expect(json.dig('result', 'files').first).to include('installed' => true, 'marking' => false)
      expect(run_cli('hook', 'status').stdout).to start_with(
        'gitflash hook: active (branch marking off: run `gitflash hook install` again)'
      )
    end

    it 'is not active when the hooks only match another tool' do
      FileUtils.mkdir_p('.claude')
      File.write('.claude/settings.local.json',
                 JSON.generate('hooks' => { 'PreToolUse' => [hook_group('Edit')] }))
      expect(run_cli('hook', 'status', '--json').json['result']).to include('active' => false)
    end

    it 'reports branch marking after a full install' do
      run_cli('hook', 'install')
      expect(run_cli('hook', 'status', '--json').json['result']).to include('marking' => true)
      expect(run_cli('hook',
                     'status').stdout).to start_with('gitflash hook: active, marks agent branches')
    end

    it 'is active after installing and names the executable' do
      run_cli('hook', 'install')
      json = run_cli('hook', 'status', '--json').json
      expect(json['result'])
        .to include('active' => true, 'executable' => File.join(bin, 'gitflash'))
      expect(status_files(json)).to include('local' => true)
    end

    it 'is not active when the gitflash executable is missing' do
      run_cli('hook', 'install')
      stub_const('ENV', ENV.to_h.merge('PATH' => '/nonexistent'))
      expect(run_cli('hook', 'status').stdout).to include('the gitflash executable is not on PATH')
      expect(run_cli('hook', 'status', '--json').json['result'])
        .to include('active' => false, 'marking' => false, 'executable' => nil)
    end

    it 'checks only the user settings outside a repository' do
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) do
          expect(status_files(run_cli('hook', 'status', '--json').json)).to eq('user' => false)
        end
      end
    end
  end

  describe 'Codex hook' do
    let(:root) { File.realpath(Dir.pwd) }
    let(:hooks_file) { File.join(root, '.codex', 'hooks.json') }
    let(:codex_home) { Dir.mktmpdir }

    before { stub_const('ENV', ENV.to_h.merge('CODEX_HOME' => codex_home)) }
    after { FileUtils.rm_rf(codex_home) }

    it 'runs the same rules as the Claude hook, in snapshot and deny mode only' do
      input = JSON.generate(hook_event_name: 'PreToolUse', tool_name: 'Bash', cwd: Dir.pwd,
                            tool_input: { command: 'git branch -D feature' })
      allow($stdin).to receive(:read).and_return(input)

      output = JSON.parse(run_cli('hook', 'codex').stdout)['hookSpecificOutput']
      expect(output['additionalContext']).to include('gitflash undo')
      denied = JSON.parse(run_cli('hook', 'codex', '--mode', 'deny').stdout)['hookSpecificOutput']
      expect(denied).to include('permissionDecision' => 'deny')
      expect(run_cli('hook', 'codex', '--mode', 'ask').status).not_to eq(0)
    end

    it 'prints a note naming the Codex install command in a terminal' do
      allow($stdin).to receive(:tty?).and_return(true)
      expect(run_cli('hook', 'codex').stdout)
        .to include('run by Codex', 'gitflash hook install --agent codex')
    end

    it 'installs into the project hooks.json by default, before and after Bash commands' do
      json = run_cli('hook', 'install', '--agent', 'codex', '--json').json
      expect(json['result']).to include('agent' => 'codex', 'scope' => 'project',
                                        'file' => hooks_file, 'command' => 'gitflash hook codex')
      written = JSON.parse(File.read(hooks_file))
      %w[PreToolUse PostToolUse].each do |event|
        expect(written.dig('hooks', event)).to eq(
          [{ 'matcher' => 'Bash',
             'hooks' => [{ 'type' => 'command', 'command' => 'gitflash hook codex',
                           'timeout' => 30 }] }]
        )
      end
      expect(run_cli('hook', 'install', '--agent', 'codex', '--json').json['status']).to eq('noop')
      expect(File).not_to exist(File.join(root, '.claude', 'settings.local.json'))
    end

    it 'installs deny mode into $CODEX_HOME for the user scope' do
      run_cli('hook', 'install', '--agent', 'codex', '--scope', 'user', '--mode', 'deny')
      written = JSON.parse(File.read(File.join(codex_home, 'hooks.json')))
      expect(written.dig('hooks', 'PreToolUse', 0, 'hooks', 0, 'command'))
        .to eq('gitflash hook codex --mode deny')
    end

    it 'refuses the ask mode and the local scope, which Codex does not have' do
      ask = run_cli('hook', 'install', '--agent', 'codex', '--mode', 'ask', '--json')
      expect(ask.status).to eq(2)
      expect(ask.json.dig('error', 'message')).to include("Unknown mode 'ask'")
      local = run_cli('hook', 'install', '--agent', 'codex', '--scope', 'local', '--json')
      expect(local.json.dig('error', 'message')).to include("Unknown scope 'local'")
      expect(File).not_to exist(hooks_file)
    end

    it 'reports the Codex files in hook status' do
      json = run_cli('hook', 'status', '--agent', 'codex', '--json').json
      expect(json['result']).to include('agent' => 'codex', 'active' => false)
      expect(json.dig('result', 'files').map { |file| file['scope'] }).to eq(%w[project user])
      run_cli('hook', 'install', '--agent', 'codex')
      files = run_cli('hook', 'status', '--agent', 'codex', '--json').json.dig('result', 'files')
      expect(files.first).to include('installed' => true, 'marking' => true)
    end

    it 'says a Codex install protects sessions only once trusted' do
      run_cli('hook', 'install', '--agent', 'codex')
      expect(run_cli('hook', 'status', '--agent', 'codex').stdout)
        .to start_with('gitflash hook: installed for Codex; it protects sessions only once')
    end

    it 'refuses unknown modes even for a command the fast path would skip' do
      bin = File.expand_path('../../../bin/gitflash', __dir__)
      lib = File.expand_path('../../../lib', __dir__)
      input = JSON.generate(tool_name: 'Bash', tool_input: { command: 'echo ok' })
      [%w[codex --mode ask], %w[codex --mode=ask], %w[codex --mode bogus],
       %w[claude --mode bogus]].each do |args|
        _stdout, _stderr, status = Open3.capture3(RbConfig.ruby, '-I', lib, bin, 'hook', *args,
                                                  stdin_data: input)
        expect(status.exitstatus).not_to eq(0), args.join(' ')
      end
    end
  end
end
