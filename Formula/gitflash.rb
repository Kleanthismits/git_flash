# Homebrew formula: installs gitflash with Homebrew's Ruby and keeps its gems in its own
# directory, so one `gitflash` stays on PATH whatever Ruby a project's .ruby-version names.
#   brew tap kleanthismits/gitflash https://github.com/Kleanthismits/git_flash
#   brew install gitflash
# The tag must match Gitflash::VERSION (spec/formula_spec.rb checks it).
class Gitflash < Formula
  desc "Safety net and cleanup for git repositories AI coding agents work in"
  homepage "https://github.com/Kleanthismits/git_flash"
  url "https://github.com/Kleanthismits/git_flash.git", tag: "v1.0.0.beta1"
  version "1.0.0.beta1"
  license "MIT"
  head "https://github.com/Kleanthismits/git_flash.git", branch: "main"

  depends_on "ruby"

  def install
    # GEM_PATH too, so every dependency lands in libexec even when another copy is installed
    ENV["GEM_HOME"] = ENV["GEM_PATH"] = libexec.to_s
    system "gem", "build", "gitflash.gemspec"
    # Dependencies come from rubygems.org, as with `gem install gitflash`
    system "gem", "install", "--no-document", Dir["gitflash-*.gem"].first
    bin.install libexec/"bin/gitflash"
    bin.env_script_all_files(libexec/"bin", GEM_HOME: libexec, GEM_PATH: libexec)
  end

  test do
    # A HEAD build prints the checkout's version, not the HEAD label Homebrew gives it
    assert_match(head? ? /\A\d+\.\d+\.\d+/ : version.to_s, shell_output("#{bin}/gitflash version"))
    system "git", "init", "--quiet"
    assert_match '"schema":1', shell_output("#{bin}/gitflash branches --json")
  end
end
