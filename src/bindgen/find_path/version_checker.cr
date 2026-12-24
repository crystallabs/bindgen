require "./generic_version"

module Bindgen
  class FindPath
    # Checker for a `VersionCheck`.  This is a special checker.  It can't be
    # instantiated in the `PathConfig#checks` array, but only through
    # `PathConfig#version`.
    class VersionChecker < Checker
      alias Candidates = Array({String, String})

      LOWEST_POSSIBLE  = " "
      HIGHEST_POSSIBLE = "~"

      # Stores all candidates
      getter candidates = Candidates.new

      def initialize(@config : VersionCheck)
      end

      # Returns the list of sorted candidates, from the best candidate first
      # down to worse candidates.
      def sorted_candidates : Array({String, String})
        list = sort_candidates

        if @config.prefer.lowest?
          list
        else
          list.reverse
        end
      end

      # Returns the best checked candidate
      def best_candidate : String?
        sort_candidates

        tuple = if @config.prefer.lowest?
                  @candidates.first?
                else
                  @candidates.last?
                end

        tuple.last if tuple # Unpack the path if we found anything.
      end

      # Returns the version of *path*: the capture of the configured regex on
      # *path*, or on the output of the configured shell command with *path*
      # expanded into it.  `STDOUT` is hidden, but `STDERR` is shown.  Returns
      # `nil` if the command failed, or nothing matched.
      def version_of(path : String) : String?
        regex = Regex.new(@config.regex, FindPath::MULTILINE_OPTION)
        get_version_number(path, regex, @config.command)
      end

      # Checks *path* by its `#version_of`.  Only succeeds if a version was
      # found and is in the configured range, or if the fallback accepts it.
      def check(path : String) : Bool
        version_string = version_of(path)

        if version_string # Version string check
          return false unless check_version_string(version_string)
        else # No version string found, use fallback configuration
          version_string = fallback_version
          return false if version_string.nil?
        end

        # Accept!
        @candidates << {version_string, path}
        true
      end

      # Sorts the candidates by version, the lowest first: `9.0` before `10.0`.
      private def sort_candidates : Candidates
        @candidates.sort! { |a, b| compare_versions(a.first, b.first) }
      end

      private def compare_versions(a : String, b : String) : Int32
        return 0 if a == b
        return -1 if a == LOWEST_POSSIBLE || b == HIGHEST_POSSIBLE
        return 1 if a == HIGHEST_POSSIBLE || b == LOWEST_POSSIBLE

        GenericVersion.parse(a) <=> GenericVersion.parse(b)
      end

      private def fallback_version : String?
        case @config.fallback
        when .fail?
          nil # Bail
        when .accept?
          if @config.prefer.highest?
            LOWEST_POSSIBLE
          else
            HIGHEST_POSSIBLE
          end
        when .prefer?
          if @config.prefer.highest?
            HIGHEST_POSSIBLE
          else
            LOWEST_POSSIBLE
          end
        else
          raise "BUG: Unreachable!"
        end
      end

      # Does the version check
      private def check_version_string(version_string) : Bool
        version = GenericVersion.parse version_string

        @config.min.try do |v|
          return false if version < GenericVersion.parse v
        end

        @config.max.try do |v|
          return false if version > GenericVersion.parse v
        end

        true
      end

      # Matches *regex* on the *path* to figure out the version
      private def get_version_number(path, regex, command : Nil) : String?
        capture_match(regex, path)
      end

      # Calls *command* and applies *regex* on it to figure out the version.
      private def get_version_number(path, regex, command : String) : String?
        command = Util.template(command, replacement: path)
        output = `#{command}`

        return unless $?.success?
        capture_match(regex, output)
      end

      # Matches *regex* on *string*, and returns the first capture group if any.
      private def capture_match(regex, string)
        if match = regex.match(string)
          match[1]?
        end
      end
    end
  end
end
