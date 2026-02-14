# frozen_string_literal: true

module HyperEngine
  # Encapsulates a rule calculation result with its dynamic priority.
  class Result
    attr_reader :value, :priority, :rule_name, :failure

    def initialize(value, priority: 1, rule_name: nil)
      @priority = priority
      @rule_name = rule_name
      
      # Auto-Detection Logic
      if contains_error?(value)
        @failure = Failure.new("Data contained error", value)
        @value = nil # Clear value if failed
      else
        @value = value
        @failure = nil
      end
    end

    def rejected?
      !@failure.nil?
    end

    # Explicit validation DSL (Optional override)
    def validate(msg, &block)
      return self if rejected?

      if block.call(@value)
        @failure = Failure.new(msg, @value)
        @value = nil
      end
      self
    end

    private

    def contains_error?(val)
      case val
      when HyperEngine::Failure
        true
      when Hash
        val.values.any? { |v| contains_error?(v) }
      when Array
        val.any? { |v| contains_error?(v) }
      else
        false
      end
    end
  end
end
