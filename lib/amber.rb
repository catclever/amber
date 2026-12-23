# frozen_string_literal: true

require_relative "amber/version"
require_relative "amber/rules"
require_relative "amber/engine"
require_relative "amber/result"
require_relative "amber/failure"
# require_relative "amber/validator" # Optional

module Amber
  class Error < StandardError; end
  class MissingDataError < Error; end
  class AmbiguityError < Error; end
  class CycleError < Error; end

  class Configuration
    attr_accessor :strict, :debug, :logger

    def initialize
      @strict = false
      @debug = false
      @logger = nil
    end
  end

  # Convenience methods for Engine capabilities
  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield(config) if block_given?
      config
    end

    def reset_config!
      @config = Configuration.new
    end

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
