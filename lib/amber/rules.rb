# frozen_string_literal: true

require "set"

module Amber
  class Rules
    # Storage structure: { key => [ { deps: [...], guard_deps: [...], eager_deps: [...], lazy_deps: [...], priority: ..., declared_priority: ..., guard: ..., block: Proc } ] }
    # Allows multiple computation strategies for a single Key (Strategy Pattern)
    @definitions = Hash.new { |h, k| h[k] = [] }

    BRANCHING_NODES = %i[IF UNLESS CASE CASE2 CASE3 IFOP].freeze

    class << self
      attr_reader :definitions

      def clear!
        @definitions.clear
      end

      def register(name, priority: nil, guard: nil, lazy_deps: [], &block)
        # --- A. Boot-time Dry Run (Guard + Body) ---
        guard_deps = spy_guard_deps(guard)

        spy = DependencySpy.new
        dry_run_failed = false
        if block
          begin
            if block.arity == 1
              spy.instance_eval(&block)
            else
              spy.instance_exec(&block)
            end
          rescue StandardError
            dry_run_failed = true
          end
        end

        explicit_lazy = Set.new(Array(lazy_deps).map(&:to_sym))
        body_eager = spy.eager_deps - explicit_lazy
        body_lazy = (spy.lazy_deps - body_eager) | explicit_lazy
        all_deps = (guard_deps | body_eager | body_lazy).to_a

        static_priority = if priority.is_a?(Numeric)
                            priority
                          elsif !dry_run_failed && !spy.dynamic_priority? && !block_has_branching_around_emit?(block)
                            spy.captured_priorities.empty? ? 1 : spy.captured_priorities.max
                          else
                            nil
                          end

        # --- B. Register Static Graph ---
        @definitions[name] << {
          deps: all_deps,
          guard_deps: guard_deps.to_a,
          eager_deps: body_eager.to_a,
          lazy_deps: body_lazy.to_a,
          priority: static_priority,
          declared_priority: priority,
          guard: guard,
          block: block
        }
      end

      def block_has_branching_around_emit?(block)
        return true unless block

        root = RubyVM::AbstractSyntaxTree.of(block)
        return true unless root

        ast_branching_around_emit?(root, inside_branch: false)
      rescue StandardError
        true
      end

      # Dump the dependency graph as JSON structure
      def to_graph_json
        DependencyAnalysis.to_graph_json(@definitions)
      end

      # Validates the dependency graph for cycles statically
      def analyze_cycles!
        DependencyAnalysis.check_cycles!(@definitions)
      end

      # Export the dependency graph to Graphviz DOT format
      def to_dot
        DependencyAnalysis.to_dot(@definitions)
      end

      # Define a rule that infers a value from another object method
      # e.g. infer :user_id, from: :order
      def infer(target_field, from:)
        register(target_field) do
          # We use __send__ because ExecutionContext is a BasicObject
          # This triggers method_missing which resolves 'from' (e.g. :order) as a dependency
          source_obj = __send__(from)
          
          # Then we call the target method on that object (e.g. order.user_id)
          # We use safe navigation (&.) in case source_obj is nil (from a skipped rule)
          source_obj&.public_send(target_field)
        end
      end

      # Batch inference
      # e.g. expose :order, as: [:user_id, :amount]
      def expose(source, as:)
        Array(as).each do |field|
          infer(field, from: source)
        end
      end

      private

      def spy_guard_deps(guard)
        case guard
        when Symbol
          Set[guard]
        when Proc
          guard_spy = DependencySpy.new
          begin
            if guard.arity == 1
              guard_spy.instance_eval(&guard)
            else
              guard_spy.instance_exec(&guard)
            end
          rescue StandardError
            # Ignore runtime errors during guard dry run
          end
          guard_spy.captured_deps
        else
          if guard.respond_to?(:call)
            guard_spy = DependencySpy.new
            begin
              guard_spy.instance_exec(&guard.method(:call))
            rescue StandardError
              # Ignore runtime errors during guard dry run
            end
            guard_spy.captured_deps
          else
            Set.new
          end
        end
      end

      def ast_branching_around_emit?(node, inside_branch:)
        return false unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)
        return true if inside_branch && emit_call_node?(node)

        now_inside = inside_branch || BRANCHING_NODES.include?(node.type)

        node.children.any? do |child|
          if child.is_a?(RubyVM::AbstractSyntaxTree::Node)
            ast_branching_around_emit?(child, inside_branch: now_inside)
          elsif child.is_a?(Array)
            child.any? do |c|
              c.is_a?(RubyVM::AbstractSyntaxTree::Node) && ast_branching_around_emit?(c, inside_branch: now_inside)
            end
          else
            false
          end
        end
      end

      def emit_call_node?(node)
        case node.type
        when :FCALL, :VCALL
          node.children[0] == :emit
        when :CALL, :QCALL
          node.children[1] == :emit
        else
          false
        end
      end
    end
  end

  # Analysis module for graph validation
  module DependencyAnalysis
    def self.to_graph_json(definitions)
      nodes = []
      edges = []

      definitions.each do |key, strategies|
        # Add Node
        nodes << { id: key, label: key.to_s, type: 'rule' }

        # A dep is lazy only if it is never eager or guard in any strategy of this key
        non_lazy_deps = strategies.flat_map { |s| Array(s[:eager_deps]) + Array(s[:guard_deps]) }.to_set
        all_deps = strategies.flat_map { |s| s[:deps] }.uniq

        # Add Edges (deduplicated by [from, to])
        all_deps.each do |dep|
          edges << {
            from: key,
            to: dep,
            type: 'depends_on',
            lazy: !non_lazy_deps.include?(dep)
          }
        end
      end

      # Unique nodes and edges
      { nodes: nodes.uniq, edges: edges.uniq { |e| [e[:from], e[:to]] } }
    end

    def self.check_cycles!(definitions)
      # Build adjacency list: key -> [set of dependencies]
      graph = {}
      definitions.each do |key, strategies|
        # Union of all dependencies from all strategies for this key
        graph[key] = strategies.flat_map { |s| s[:deps] }.uniq
      end

      graph.keys.each do |node|
        detect_cycle(node, graph, [], Set.new)
      end
    end

    def self.to_dot(definitions)
      dot = []
      dot << "digraph Dependencies {"
      dot << "  rankdir=LR;"
      dot << "  node [fontname=\"Helvetica\"];"
      dot << "  edge [fontname=\"Helvetica\", fontsize=10];"

      # 1. Defined Rules (Clusters)
      definitions.each do |key, strategies|
        # The Key itself is a "Result Node" (The goal)
        dot << "  \"#{key}\" [shape=box, style=filled, fillcolor=\"#e1f5fe\", color=\"#01579b\", label=\"#{key}\"];"

        strategies.each_with_index do |strategy, index|
          strategy_id = "#{key}_s#{index}"
          prio_label = strategy[:priority] ? " (p=#{strategy[:priority]})" : ""
          # Strategy Node (The process)
          dot << "  \"#{strategy_id}\" [shape=ellipse, style=filled, fillcolor=\"#fff9c4\", color=\"#fbc02d\", label=\"Strategy #{index + 1}#{prio_label}\", fontsize=10];"
          
          # Strategy produces Result
          dot << "  \"#{strategy_id}\" -> \"#{key}\" [style=dashed, arrowhead=onormal, color=\"#aaaaaa\"];"

          # Dependencies -> Strategy
          if strategy[:deps].empty?
            # No dependencies
          else
            guard_deps = Array(strategy[:guard_deps])
            lazy_deps = Array(strategy[:lazy_deps])
            has_guard = !strategy[:guard].nil?

            strategy[:deps].each do |dep|
              is_lazy_edge = !guard_deps.include?(dep) && (lazy_deps.include?(dep) || has_guard)
              if is_lazy_edge
                dot << "  \"#{dep}\" -> \"#{strategy_id}\" [style=dotted, label=\"lazy\"];"
              else
                dot << "  \"#{dep}\" -> \"#{strategy_id}\";"
              end
            end
          end
        end
      end

      # 2. Identify External Inputs (Nodes that are dependencies but not defined rules)
      defined_keys = definitions.keys.map(&:to_s).to_set
      all_deps = definitions.values.flatten.flat_map { |s| s[:deps] }.map(&:to_s).to_set
      inputs = all_deps - defined_keys

      inputs.each do |input|
        dot << "  \"#{input}\" [shape=note, style=filled, fillcolor=\"#f3e5f5\", color=\"#8e24aa\", label=\"Input: #{input}\"];"
      end

      dot << "}"
      dot.join("\n")
    end

    def self.detect_cycle(current, graph, path, visited)
      return if visited.include?(current)
      
      if path.include?(current)
        cycle = path[path.index(current)..-1] + [current]
        raise Amber::CycleError, "CycleError: Circular dependency detected: #{cycle.join(' -> ')}"
      end

      # If node is not in our graph (e.g. input only), no outgoing edges
      return unless graph.key?(current)

      graph[current].each do |neighbor|
        detect_cycle(neighbor, graph, path + [current], visited)
      end

      visited << current
    end
  end

  # Spy object: Used to capture dependencies
  # Now defined at module level so Engine can access it easily
  class DependencySpy < BasicObject
    attr_reader :captured_priorities

    def initialize
      @eager_deps = ::Set.new
      @lazy_deps = ::Set.new
      @condition_depth = 0
      @captured_priorities = []
      @dynamic_priority = false
    end

    def eager_deps
      @eager_deps.dup
    end

    def lazy_deps
      @lazy_deps - @eager_deps
    end

    def captured_deps
      @eager_deps | @lazy_deps
    end

    def dynamic_priority?
      @dynamic_priority
    end

    # The condition DSL for Spy
    # Dependencies in check are evaluated before entering condition (outer depth -> eager);
    # dependencies inside the block are evaluated at increased depth -> lazy.
    def condition(check)
      @condition_depth += 1
      yield if ::Kernel.block_given?
    ensure
      @condition_depth -= 1
    end

    # The emit method for Spy (captures static priorities or flags dynamic priority)
    def emit(value, priority: 1)
      if ::Numeric === priority
        @captured_priorities << priority
      else
        @dynamic_priority = true
      end
    end

    def method_missing(name, *args)
      # Ignore standard Kernel methods and DSL keywords to prevent them from being captured as dependencies
      return 0 if ::Kernel.respond_to?(name, true) || name == :skip_unless

      if @condition_depth == 0
        @eager_deps << name
      else
        @lazy_deps << name
      end
      # Return a DummyObject instead of 0. 
      # This ensures that chained calls (e.g. user.name, order.amount) don't crash the dry run
      # and prevent subsequent dependencies from being discovered.
      DummyObject.new
    end

    def respond_to_missing?(*)
      true
    end
  end

  # A dummy object that swallows all method calls and math operations silently
  class DummyObject < BasicObject
    def method_missing(name, *args)
      self # Return self to allow infinite chaining: user.address.city
    end

    def respond_to_missing?(*)
      true
    end

    include ::Enumerable

    def each
      # Yield a new dummy to simulate one iteration
      yield DummyObject.new 
      self
    end
    
    def map
      yield DummyObject.new
      DummyObject.new
    end

    # Handle common operators to prevent type errors (e.g. * for price calculation)
    def +(other); self; end
    def -(other); self; end
    def *(other); self; end
    def /(other); self; end
    def ==(other); false; end # Equality checks usually fail in dry run
    def >(other); false; end
    def <(other); false; end
    def >=(other); false; end
    def <=(other); false; end
    def to_s; ""; end
    def to_str; ""; end
  end
end
