# frozen_string_literal: true

RSpec.describe 'Homebrew formula' do # rubocop:disable RSpec/DescribeClass
  let(:formula) { File.read(File.expand_path('../Formula/gitflash.rb', __dir__)) }

  it 'builds the tag of the current version' do
    expect(formula).to include(%(tag: "v#{Gitflash::VERSION}"), %(version "#{Gitflash::VERSION}"))
  end
end
