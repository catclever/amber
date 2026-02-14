# frozen_string_literal: true

require_relative "version"
require_relative "rules"
require_relative "engine"
require_relative "result"
require_relative "failure"
# require_relative "validator" # Optional

module HyperEngine
  class Error < StandardError; end
  
  # Convenience methods for Engine capabilities
  class << self
    # Validate cycle dependencies
    def check!
      Rules.analyze_cycles!
      puts "✅ No circular dependencies detected."
    end

    # Export dependency graph to DOT format
    def graph
      Rules.to_dot
    end
  end
end
