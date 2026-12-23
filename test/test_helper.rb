# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
require "amber"

module AmberTest
  class AssertionError < StandardError; end

  class TestCase
    def self.inherited(subclass)
      super
      AmberTest.register_suite(subclass)
    end

    def setup; end
    def teardown; end

    def assert(cond, msg = nil)
      raise AssertionError, (msg || "Expected #{cond.inspect} to be truthy") unless cond
    end

    def refute(cond, msg = nil)
      raise AssertionError, (msg || "Expected #{cond.inspect} to be falsy") if cond
    end

    def assert_equal(expected, actual, msg = nil)
      return if expected == actual

      raise AssertionError, (msg || "Expected #{expected.inspect}, got #{actual.inspect}")
    end

    def assert_nil(actual, msg = nil)
      return if actual.nil?

      raise AssertionError, (msg || "Expected nil, got #{actual.inspect}")
    end

    def assert_includes(collection, item, msg = nil)
      return if collection.include?(item)

      raise AssertionError, (msg || "Expected #{collection.inspect} to include #{item.inspect}")
    end

    def assert_match(pattern, str, msg = nil)
      return if pattern.match?(str.to_s)

      raise AssertionError, (msg || "Expected #{str.inspect} to match #{pattern.inspect}")
    end

    def assert_raises(*expected_classes)
      raised = nil
      begin
        yield
      rescue StandardError => e
        raised = e
      end

      raise AssertionError, "Expected #{expected_classes.join(' or ')} to be raised, but nothing was raised" if raised.nil?

      unless expected_classes.any? { |klass| raised.is_a?(klass) }
        raise AssertionError, "Expected #{expected_classes.join(' or ')}, got #{raised.class}: #{raised.message}"
      end

      raised
    end
  end

  @suites = []

  class << self
    attr_reader :suites

    def register_suite(klass)
      @suites << klass
    end

    def run_all!
      passed = 0
      failed = 0
      failures = []

      @suites.each do |suite_klass|
        methods = suite_klass.instance_methods(false).select { |m| m.to_s.start_with?("test_") }.sort
        methods.each do |method_name|
          instance = suite_klass.new
          begin
            instance.setup
            instance.public_send(method_name)
            passed += 1
            print "."
          rescue StandardError => e
            failed += 1
            print "F"
            failures << { suite: suite_klass.name, test: method_name, error: e }
          ensure
            begin
              instance.teardown
            rescue StandardError => teardown_err
              failed += 1
              failures << { suite: suite_klass.name, test: "#{method_name} (teardown)", error: teardown_err }
            end
          end
        end
      end

      puts "\n"
      failures.each_with_index do |f, i|
        puts "#{i + 1}) #{f[:suite]}##{f[:test]}:"
        puts "   #{f[:error].class}: #{f[:error].message}"
        (f[:error].backtrace || []).first(5).each { |line| puts "     #{line}" }
      end

      total = passed + failed
      puts "#{total} tests, #{passed} passed, #{failed} failed"
      { total: total, passed: passed, failed: failed }
    end
  end
end
