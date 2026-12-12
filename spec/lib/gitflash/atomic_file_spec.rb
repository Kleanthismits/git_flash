# frozen_string_literal: true

RSpec.describe Gitflash::AtomicFile do
  around { |example| Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } } }

  # Dotfile managers keep settings.json as a link into their repository: the link must survive
  it 'writes through a symbolic link, so the link stays and its target changes' do
    Dir.mkdir('dotfiles')
    File.write('dotfiles/settings.json', '{}')
    File.chmod(0o600, 'dotfiles/settings.json')
    File.symlink('dotfiles/settings.json', 'settings.json')

    described_class.write('settings.json', '{"hooks":{}}')

    expect(File.symlink?('settings.json')).to be(true)
    expect(File.read('dotfiles/settings.json')).to eq('{"hooks":{}}')
    expect(File.stat('dotfiles/settings.json').mode & 0o777).to eq(0o600)
    expect(Dir.children('dotfiles')).to eq(['settings.json']) # no temporary file left behind
  end

  it 'creates the target of a link that points to a file that does not exist yet' do
    Dir.mkdir('dotfiles')
    File.symlink('dotfiles/settings.json', 'settings.json')

    described_class.write('settings.json', '{}')

    expect(File.symlink?('settings.json')).to be(true)
    expect(File.read('dotfiles/settings.json')).to eq('{}')
  end
end
