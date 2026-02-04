# frozen_string_literal: true

require "concurrent"

module HyperEngine
  class Engine
    def initialize(input_context = {})
      @context = input_context
      @memo = {} # Cache Promises: key => Concurrent::Promise
      @audit_log = [] # Track rejected/failed rules
    end

    attr_reader :audit_log

    # External Entry Point: What do I want?
    def resolve(target)
      fetch_promise(target).value! # Block and wait for final result
    end

    # Ad-hoc Calculation: Execute a block with automatic dependency resolution
    def calculate(&block)
      # 1. Spy on the block to find dependencies
      spy = HyperEngine::DependencySpy.new
      begin
        spy.instance_eval(&block)
      rescue StandardError
        # Dry run errors ignored
      end

      # 2. Concurrently fetch all discovered dependencies
      dep_promises = spy.captured_deps.map { |dep| fetch_promise(dep) }
      dep_values = Concurrent::Promise.zip(*dep_promises).value!

      # 3. Execute block with real data
      # Use ExecutionContext to provide access to dependencies
      # We pass 'self' (the engine) to allow Lazy Resolution of missing dependencies
      runtime_ctx = ExecutionContext.new(@context, spy.captured_deps.zip(dep_values).to_h, self)
      runtime_ctx.instance_eval(&block)
    end

    private

    def fetch_promise(key)
      # 1. Cache Hit: If this node is already computing (or done), return the same Promise
      return @memo[key] if @memo.key?(key)

      # 2. Create new task
      @memo[key] = Concurrent::Promise.execute do
        solve_node(key)
      end
    end

    def solve_node(key)
      # A. If input data has it, return immediately (Fact)
      return @context[key] if @context.key?(key)

      # B. Find rules
      strategies = Rules.definitions[key]
      raise "MissingData: Cannot find value or rule for [#{key}]" if strategies.empty?

      # C. Parallel Execution Strategy (Race All)
      # 1. Launch/Fetch all strategies concurrently
      strategy_promises = strategies.map do |strategy|
        Concurrent::Promise.execute do
          begin
            # C1. Recursively fetch dependencies concurrently
            dep_promises = strategy[:deps].map { |dep| fetch_promise(dep) }

            # C2. Wait for all dependencies
            dep_values = Concurrent::Promise.zip(*dep_promises).value!

            # C3. Construct context and execute
            # We pass 'self' (engine) for Lazy Resolution
            runtime_ctx = ExecutionContext.new(@context, strategy[:deps].zip(dep_values).to_h, self)
            raw_result = runtime_ctx.instance_eval(&strategy[:block])

            # Normalize result to Result object
            res_obj = if raw_result.is_a?(::HyperEngine::Result)
                        raw_result
                      else
                        # Default priority 1 if not specified
                        ::HyperEngine::Result.new(raw_result, priority: 1)
                      end
            
            res_obj
          rescue => e
            ::HyperEngine::Result.new(nil, priority: -1) # Nil value indicates skip/failure
          end
        end
      end

      # 2. Wait for ALL to complete
      outcomes = Concurrent::Promise.zip(*strategy_promises).value!

      # 3. Post-Process: Filter and Prioritize
      # Filter out nil values (Skips) AND Rejected values
      valid_outcomes = []
      outcomes.each do |r|
        next if r.value.nil? && !r.rejected? # Skip nils (unless they are explicitly rejected? No, nil is just skip)

        if r.rejected?
          @audit_log << { rule: key, failure: r.failure }
        else
          valid_outcomes << r
        end
      end

      if valid_outcomes.empty?
        raise "MissingData: No effective strategy found for [#{key}]" 
      end

      # Group by priority (dynamic)
      grouped = valid_outcomes.group_by { |r| r.priority }
      highest_priority = grouped.keys.max
      winners = grouped[highest_priority]

      # 4. Ambiguity Check
      if winners.size > 1
        # If multiple rules at the HIGHEST priority returned values
        vals = winners.map(&:value)
        # Optional: Allow if values are identical? For now strict.
        raise AmbiguityError, "Ambiguous result for [#{key}] at priority #{highest_priority}. Matches: #{winners.size}"
      end

      return winners.first.value
    end
  end

  # Execution Context: Where code actually runs
  class ExecutionContext < BasicObject
    def initialize(global_input, computed_deps, engine)
      @global_input = global_input
      @computed_deps = computed_deps
      @engine = engine # Reference to engine for global resolution (Lazy Load)
    end

      # The Condition DSL: Runtime behavior
      # If check is truthy, yield block. Else return nil (skip).
      def condition(check)
        if check
          yield
        else
          nil # Implicit Skip
        end
      end

      # Helper to wrap result with priority
      def emit(value, priority: 1)
        ::HyperEngine::Result.new(value, priority: priority)
      end

      def method_missing(name, *args)
      # 1. Check pre-fetched dependencies (Fast Path)
      return @computed_deps[name] if @computed_deps.key?(name)
      
      # 2. Check input context
      return @global_input[name] if @global_input.key?(name)
      
      # 3. Check Kernel methods (puts, sleep, etc.)
      return ::Kernel.public_send(name, *args) if ::Kernel.respond_to?(name, true)

      # 4. Lazy Resolution (Hot Path) - The Fix for Conditional Logic
      # If we didn't spy this dependency (e.g. it was in an 'else' block),
      # we ask the engine to resolve it NOW.
      begin
        return @engine.resolve(name)
      rescue ::RuntimeError
        # If engine can't resolve it either, we continue to error
      end

      ::Kernel.raise "RuntimeError: Missing dependency #{name}"
    end

    def respond_to_missing?(*)
      true
    end
  end
end
