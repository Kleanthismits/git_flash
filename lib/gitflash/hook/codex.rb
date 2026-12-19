# frozen_string_literal: true

module Gitflash
  module Hook
    # Codex CLI hook for shell commands. Codex sends the same hook input as Claude Code
    # (PreToolUse and PostToolUse, tool_name `Bash`, tool_input.command, cwd, tool_use_id) and
    # reads the same output, so the rules and messages are Claude's. Codex has no `ask`
    # decision: it marks such a hook run as failed and runs the command, which would turn the
    # protection off, so only snapshot and deny exist here.
    class Codex < Claude
      MODES = %w[snapshot deny].freeze
    end
  end
end
