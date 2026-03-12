# frozen_string_literal: true

require_relative "amber/version"
require_relative "amber/rules"
require_relative "amber/engine"
require_relative "amber/result"
require_relative "amber/failure"
# require_relative "amber/validator" # Optional

module Amber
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
