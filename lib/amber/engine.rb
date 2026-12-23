# frozen_string_literal: true

require "concurrent"
require "set"

module Amber
  class Engine
    def initialize(input_context = {}, strict: nil, debug: nil, logger: nil, **extra_context)
      @context = extra_context.empty? ? input_context : input_context.merge(extra_context)
      @strict = strict.nil? ? Amber.config.strict : strict
      @debug = debug.nil? ? Amber.config.debug : debug
      @logger = logger.nil? ? Amber.config.logger : logger
      @memo = {} # Cache Promises: key => Concurrent::Promise
      @audit_log = [] # Track rejected/failed rules
      @memo_mutex = Mutex.new
      @audit_mutex = Mutex.new
      @logged_exceptions = Set.new
    end

    attr_reader :audit_log

    def resolvable?(key)
      @context.key?(key) || (Rules.definitions.key?(key) && !Rules.definitions[key].empty?)
    end

    def error_log
      @audit_mutex.synchronize { @audit_log.select { |entry| entry[:type] == :error } }
    end

    def rejection_log
      @audit_mutex.synchronize { @audit_log.select { |entry| entry[:type] == :rejection } }
    end

    # External Entry Point: What do I want?
    def resolve(target)
      fetch_promise(target).value! # Block and wait for final result
    end

    # Ad-hoc Calculation: Execute a block with automatic dependency resolution
    def calculate(&block)
      # 1. Spy on the block to find dependencies
      spy = Amber::DependencySpy.new
      begin
        if block.arity == 1
          spy.instance_eval(&block)
        else
          spy.instance_exec(&block)
        end
      rescue StandardError
        # Dry run errors ignored
      end

      # 2. Concurrently fetch only eager dependencies (lazy deps resolved on demand)
      eager = spy.eager_deps.to_a
      prefetched = if eager.empty?
                     {}
                   else
                     dep_promises = eager.map { |dep| fetch_promise(dep) }
                     dep_values = Concurrent::Promise.zip(*dep_promises).value!
                     eager.zip(dep_values).to_h
                   end

      # 3. Execute block with real data
      runtime_ctx = ExecutionContext.new(@context, prefetched, self)
      block.arity == 1 ? runtime_ctx.instance_eval(&block) : runtime_ctx.instance_exec(&block)
    end

    private

    # Single-flight memoization: fast path for input facts, mutex-protected @memo for rules
    def fetch_promise(key)
      return Concurrent::Promise.fulfill(@context[key]) if @context.key?(key)

      promise = nil
      @memo_mutex.synchronize do
        return @memo[key] if @memo.key?(key)

        promise = Concurrent::Promise.new { solve_node(key) }
        @memo[key] = promise
      end
      promise.execute
      promise
    end

    def solve_node(key)
      # A. If input data has it, return immediately (Fact)
      return @context[key] if @context.key?(key)

      # B. Find rules
      strategies = Rules.definitions.key?(key) ? Rules.definitions[key] : []
      raise Amber::MissingDataError, "MissingData: Cannot find value or rule for [#{key}]" if strategies.empty?

      # C. Partition into dynamic-priority strategies and descending static-priority tiers
      indexed_strategies = strategies.each_with_index.to_a
      dynamic_strategies, static_strategies = indexed_strategies.partition { |strategy, _idx| strategy[:priority].nil? }
      static_tiers = static_strategies.group_by { |strategy, _idx| strategy[:priority] }
                                      .sort_by { |tier_prio, _list| -tier_prio }

      valid_outcomes = []

      # 1. Execute dynamic-priority strategies first (their priority cannot be known statically)
      run_tier_batch(key, dynamic_strategies, valid_outcomes) if dynamic_strategies.any?

      # 2. Iterate static-priority tiers from highest to lowest, short-circuiting when beaten
      static_tiers.each do |tier_priority, tier_strategies|
        break if valid_outcomes.any? && valid_outcomes.map(&:priority).max > tier_priority

        run_tier_batch(key, tier_strategies, valid_outcomes)
      end

      if valid_outcomes.empty?
        raise Amber::MissingDataError, "MissingData: No effective strategy found for [#{key}]"
      end

      # 3. Pick highest priority group and check ambiguity
      grouped = valid_outcomes.group_by(&:priority)
      highest_priority = grouped.keys.max
      winners = grouped[highest_priority]

      if winners.size > 1
        raise Amber::AmbiguityError, "Ambiguous result for [#{key}] at priority #{highest_priority}. Matches: #{winners.size}"
      end

      winners.first.value
    end

    def run_tier_batch(key, batch, valid_outcomes)
      promises = batch.map do |strategy, idx|
        Concurrent::Promise.execute do
          [execute_strategy(key, strategy, idx), idx]
        end
      end

      outcomes_with_idx = Concurrent::Promise.zip(*promises).value!
      outcomes_with_idx.each do |r, idx|
        next if r.value.nil? && !r.rejected?

        if r.rejected?
          @audit_mutex.synchronize do
            @audit_log << {
              rule: key,
              type: :rejection,
              failure: r.failure,
              strategy_index: idx
            }
          end
        else
          valid_outcomes << r
        end
      end
    end

    def execute_strategy(key, strategy, idx)
      prefetched_map = {}

      # 1. Evaluate guard (if present) before fetching body eager_deps
      if strategy[:guard]
        guard_deps = Array(strategy[:guard_deps])
        if guard_deps.any?
          guard_promises = guard_deps.map { |dep| fetch_promise(dep) }
          guard_values = Concurrent::Promise.zip(*guard_promises).value!
          prefetched_map.merge!(guard_deps.zip(guard_values).to_h)
        end

        unless evaluate_guard(strategy[:guard], prefetched_map, strategy[:declared_priority] || 1)
          return ::Amber::Result.new(nil, priority: -1)
        end
      end

      # 2. Concurrently fetch remaining eager_deps (not already fetched by guard)
      eager_deps = strategy.key?(:eager_deps) ? Array(strategy[:eager_deps]) : Array(strategy[:deps])
      remaining_eager = eager_deps.reject { |dep| prefetched_map.key?(dep) }
      if remaining_eager.any?
        eager_promises = remaining_eager.map { |dep| fetch_promise(dep) }
        eager_values = Concurrent::Promise.zip(*eager_promises).value!
        prefetched_map.merge!(remaining_eager.zip(eager_values).to_h)
      end

      # 3. Execute strategy block
      default_prio = strategy[:declared_priority] || 1
      runtime_ctx = ExecutionContext.new(@context, prefetched_map, self, default_priority: default_prio)
      block = strategy[:block]
      raw_result = if block.arity == 1
                     runtime_ctx.instance_eval(&block)
                   else
                     runtime_ctx.instance_exec(&block)
                   end

      # 4. Normalize result to Amber::Result
      if raw_result.is_a?(::Amber::Result)
        raw_result
      else
        ::Amber::Result.new(raw_result, priority: default_prio)
      end
    rescue => e
      newly_logged = false
      @audit_mutex.synchronize do
        unless @logged_exceptions.include?(e.object_id)
          @logged_exceptions << e.object_id
          newly_logged = true
          @audit_log << {
            rule: key,
            type: :error,
            error_class: e.class.name,
            error_message: e.message,
            exception: e,
            backtrace: e.backtrace&.first(10),
            strategy_index: idx,
            failure: ::Amber::Failure.new("#{e.class}: #{e.message}", { error_class: e.class.name, error_message: e.message })
          }
        end
      end

      if @debug && newly_logged
        msg = "[Amber][Error] rule=#{key} strategy=#{idx} #{e.class}: #{e.message}"
        @logger ? @logger.warn(msg) : ::Kernel.warn(msg)
      end

      raise e if @strict

      ::Amber::Result.new(nil, priority: -1)
    end

    def evaluate_guard(guard, prefetched_map, default_prio)
      case guard
      when Symbol
        return prefetched_map[guard] if prefetched_map.key?(guard)
        return @context[guard] if @context.key?(guard)

        ExecutionContext.new(@context, prefetched_map, self, default_priority: default_prio).__send__(guard)
      when Proc
        guard_ctx = ExecutionContext.new(@context, prefetched_map, self, default_priority: default_prio)
        guard.arity == 1 ? guard_ctx.instance_eval(&guard) : guard_ctx.instance_exec(&guard)
      else
        if guard.respond_to?(:call)
          guard_ctx = ExecutionContext.new(@context, prefetched_map, self, default_priority: default_prio)
          guard_ctx.instance_exec(&guard.method(:call))
        else
          guard
        end
      end
    end
  end

  # Execution Context: Where code actually runs
  class ExecutionContext < BasicObject
    def initialize(global_input, computed_deps, engine, default_priority: 1)
      @global_input = global_input
      @computed_deps = computed_deps
      @engine = engine # Reference to engine for global resolution (Lazy Load)
      @default_priority = default_priority
    end

    # The Condition DSL: Runtime behavior
    # If check is truthy, yield block (or return true if no block given). Else return nil (skip).
    def condition(check)
      check ? (::Kernel.block_given? ? yield : true) : nil
    end

    # Helper to wrap result with priority
    def emit(value, priority: nil)
      ::Amber::Result.new(value, priority: priority.nil? ? @default_priority : priority)
    end

    def method_missing(name, *args)
      # 1. Check pre-fetched dependencies (Fast Path)
      return @computed_deps[name] if @computed_deps.key?(name)

      # 2. Check input context
      return @global_input[name] if @global_input.key?(name)

      # 3. Check Kernel methods (puts, sleep, etc.)
      return ::Kernel.public_send(name, *args) if ::Kernel.respond_to?(name, true)

      # 4. Lazy Resolution (Hot Path) - Directly resolve without masking RuntimeError
      return @engine.resolve(name) if @engine.resolvable?(name)

      ::Kernel.raise ::Amber::MissingDataError, "MissingData: Missing dependency #{name}"
    end

    def respond_to_missing?(*)
      true
    end
  end
end
