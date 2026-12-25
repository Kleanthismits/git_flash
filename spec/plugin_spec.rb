# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

# The Claude Code plugin (.claude-plugin/) runs gitflash commands by name, so it must keep
# matching what the gem ships
RSpec.describe 'Claude Code plugin' do # rubocop:disable RSpec/DescribeClass
  let(:root) { File.expand_path('..', __dir__) }
  let(:plugin) { JSON.parse(File.read(File.join(root, '.claude-plugin', 'plugin.json'))) }
  let(:marketplace) do
    JSON.parse(File.read(File.join(root, '.claude-plugin', 'marketplace.json')))
  end

  it 'has the gem version' do
    expect(plugin['version']).to eq(Gitflash::VERSION)
  end

  it 'is listed in the marketplace from the repository root' do
    expect(marketplace['plugins'])
      .to contain_exactly(include('name' => 'gitflash', 'source' => './'))
  end

  it 'starts the MCP server' do
    expect(plugin.dig('mcpServers', 'gitflash')).to eq('command' => 'gitflash', 'args' => ['mcp'])
  end

  it 'registers the hook as hook install does, before and after Bash commands' do
    %w[PreToolUse PostToolUse].each do |event|
      groups = plugin.dig('hooks', event)
      hook = { 'type' => 'command', 'command' => Gitflash::Hook::Settings.new(nil).command,
               'timeout' => 30 }
      expect(groups).to eq([{ 'matcher' => 'Bash', 'hooks' => [hook] }])
    end
  end

  describe 'the check at session start' do
    # What the hook prints when PATH holds only `dir`
    def session_start(dir)
      command = plugin.dig('hooks', 'SessionStart', 0, 'hooks', 0, 'command')
      stdout, _stderr, status = Open3.capture3({ 'PATH' => dir }, '/bin/sh', '-c', command)
      expect(status).to be_success
      stdout
    end

    def stub_gitflash(dir, script)
      File.write(File.join(dir, 'gitflash'), "#!/bin/sh\n#{script}\n")
      File.chmod(0o755, File.join(dir, 'gitflash'))
    end

    it 'warns the user and Claude when gitflash is not on PATH' do
      Dir.mktmpdir do |dir|
        output = JSON.parse(session_start(dir))
        expect(output['systemMessage']).to include('gem install gitflash')
        expect(output['hookSpecificOutput'])
          .to include('hookEventName' => 'SessionStart',
                      'additionalContext' => /no snapshot is saved.*gem install gitflash/)
      end
    end

    # An rbenv shim exists as soon as any Ruby has the gem, and exits 127 under the others
    it 'warns when gitflash is on PATH but does not run' do
      Dir.mktmpdir do |dir|
        stub_gitflash(dir, 'echo "rbenv: gitflash: command not found" >&2; exit 127')
        expect(JSON.parse(session_start(dir))['systemMessage']).to include('gem install gitflash')
      end
    end

    it 'prints nothing when gitflash runs' do
      Dir.mktmpdir do |dir|
        stub_gitflash(dir, 'echo 1.0.0')
        expect(session_start(dir)).to eq('')
      end
    end
  end

  it 'ships the skill the gem installs' do
    skill = File.join(root, plugin['skills'], 'gitflash', 'SKILL.md')
    expect(File.realpath(skill)).to eq(File.realpath(Gitflash::Commands::SkillInstall::SOURCE))
  end
end
