# frozen_string_literal: true

require 'json'

module Gitflash
  module Hook
    # Where Claude Code reads the settings that can hold the gitflash hook, following its rules:
    #   local    .claude/settings.local.json at the repository root (the main checkout's root
    #            inside a linked worktree), for sessions started anywhere in the repository
    #   project  .claude/settings.json in the directory a session starts in; gitflash uses the
    #            repository's top level, so it applies to sessions started there
    #   user     ~/.claude/settings.json, for every session
    # Claude Code reloads these files in running sessions, so no restart is needed.
    #
    # For Codex CLI (agent `codex`) the files are hooks.json, in the same shape:
    #   project  .codex/hooks.json at the repository top level, loaded in a trusted project
    #   user     $CODEX_HOME/hooks.json (~/.codex/hooks.json)
    class Settings
      AGENTS = %w[claude codex].freeze
      SCOPES = %w[local project user].freeze
      CODEX_SCOPES = %w[project user].freeze

      attr_reader :agent

      # `repo` is nil outside a git repository; only the user scope applies there
      def initialize(repo, agent: 'claude')
        @repo = repo
        @agent = agent
      end

      def codex?
        @agent == 'codex'
      end

      # The command that runs the hook for this agent, as installed
      def command
        "gitflash hook #{@agent}"
      end

      def path(scope)
        return codex_path(scope) if codex?

        case scope
        when 'user' then File.join(Dir.home, '.claude', 'settings.json')
        when 'project' then File.join(@repo.toplevel, '.claude', 'settings.json')
        else File.join(@repo.main_root, '.claude', 'settings.local.json')
        end
      end

      def codex_path(scope)
        return File.join(@repo.toplevel, '.codex', 'hooks.json') if scope == 'project'

        home = ENV.fetch('CODEX_HOME', '')
        File.join(home.empty? ? File.join(Dir.home, '.codex') : home, 'hooks.json')
      end

      # Which Claude Code (or Codex) sessions read the file of a scope
      def applies_to(scope)
        return codex_applies_to(scope) if codex?

        case scope
        when 'user' then 'every Claude Code session'
        when 'project' then "Claude Code sessions started in #{@repo.toplevel}"
        else "Claude Code sessions in #{@repo.main_root} and its worktrees"
        end
      end

      def codex_applies_to(scope)
        trust = 'once the hook is trusted (/hooks in Codex)'
        return "every Codex session, #{trust}" if scope == 'user'

        "Codex sessions in #{@repo.toplevel} when the project is trusted, #{trust}"
      end

      # The scopes this agent has; `scopes` is the ones that apply here
      def agent_scopes
        codex? ? CODEX_SCOPES : SCOPES
      end

      def scopes
        @repo ? agent_scopes : %w[user]
      end

      def modes
        codex? ? Codex::MODES : Claude::MODES
      end

      def read(path)
        return {} unless File.exist?(path)

        check_shape!(path, JSON.parse(File.read(path)))
      rescue JSON::ParserError => e
        raise Error.new("#{path} is not valid JSON: #{e.message}", code: 'invalid_settings')
      rescue SystemCallError => e
        raise Error.new("#{path} cannot be read: #{e.message}", code: 'invalid_settings')
      end

      def check_shape!(path, data)
        # A missing `hooks` key is a file without hooks yet; a present one must be an object
        # whose events are lists of objects, as Claude Code reads them
        return data if data.is_a?(Hash) && (!data.key?('hooks') || hooks_shape?(data['hooks']))

        raise Error.new("#{path} does not hold a JSON object whose `hooks` maps each event to " \
                        'a list of objects', code: 'invalid_settings')
      end

      def hooks_shape?(hooks)
        hooks.is_a?(Hash) &&
          hooks.values.all? { |groups| groups.is_a?(Array) && groups.all?(Hash) }
      end

      # The gitflash hook entry for an event (PreToolUse by default) in parsed settings, or nil.
      # Only groups whose matcher covers the Bash tool count: a gitflash command under another
      # matcher (Edit, say) never runs for Bash commands.
      def entry(settings, event = 'PreToolUse')
        hooks = settings['hooks']
        groups = hooks.is_a?(Hash) ? Array(hooks[event]) : []
        bash = groups.select { |group| bash_matcher?(group['matcher']) }
        bash.flat_map { |group| Array(group['hooks']) }
            .find { |hook| hook['command'].to_s.match?(/\b#{command}\b/) }
      end

      # Claude Code and Codex match `matcher` against the tool name: empty or `*` is every tool,
      # anything else is a pattern such as `Bash` or `Bash|Edit`
      def bash_matcher?(matcher)
        return true if matcher.to_s.empty? || matcher == '*'

        'Bash'.match?(/\A(?:#{matcher})\z/)
      rescue RegexpError
        false
      end
    end
  end
end
