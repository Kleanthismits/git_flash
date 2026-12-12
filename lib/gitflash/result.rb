# frozen_string_literal: true

module Gitflash
  # Outcome of a git command that changes the repository
  Result = Data.define(:success, :output) do
    alias_method :success?, :success

    # From a capture's [stdout, stderr, success]: both streams, stripped, empty ones left out
    def self.of(stdout, stderr, success)
      new(success: success, output: [stdout, stderr].map(&:strip).reject(&:empty?).join("\n"))
    end
  end
end
