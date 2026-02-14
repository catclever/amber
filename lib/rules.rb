# frozen_string_literal: true

require "set"

module HyperEngine
  class Rules
    # Storage structure: { key => [ { deps: [...], block: Proc } ] }
    # Allows multiple computation strategies for a single Key (Strategy Pattern)
    @definitions = Hash.new { |h, k| h[k] = [] }

    class << self
      attr_reader :definitions

      def register(name, &block)
        # --- A. Boot-time Dry Run ---
        spy = DependencySpy.new
        begin
          spy.instance_eval(&block)
        rescue StandardError
          # Ignore runtime errors during dry run, we only care about dependencies
        end

        # --- B. Register Static Graph ---
        @definitions[name] << {
          deps: spy.captured_deps.to_a,
          block: block
        }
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
        
        # Add Edges
        strategies.each do |strategy|
          strategy[:deps].each do |dep|
             edges << { from: key, to: dep, type: 'depends_on' }
          end
        end
      end

      # Unique nodes and edges
      { nodes: nodes.uniq, edges: edges.uniq }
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
          # Strategy Node (The process)
          dot << "  \"#{strategy_id}\" [shape=ellipse, style=filled, fillcolor=\"#fff9c4\", color=\"#fbc02d\", label=\"Strategy #{index + 1}\", fontsize=10];"
          
          # Strategy produces Result
          dot << "  \"#{strategy_id}\" -> \"#{key}\" [style=dashed, arrowhead=onormal, color=\"#aaaaaa\"];"

          # Dependencies -> Strategy
          if strategy[:deps].empty?
            # No dependencies
          else
            strategy[:deps].each do |dep|
               dot << "  \"#{dep}\" -> \"#{strategy_id}\";"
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
        raise "CycleError: Circular dependency detected: #{cycle.join(' -> ')}"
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
    attr_reader :captured_deps

    def initialize
      @captured_deps = ::Set.new
    end

    # The condition DSL for Spy
    # It forces execution of the block to ensure all hidden dependencies are captured.
    def condition(check)
      yield
    end

    # The emit method for Spy (noop, but prevents crashes)
    def emit(value, priority: 1)
      # Do nothing in dry run
    end

    def method_missing(name, *args)
      # Ignore standard Kernel methods and DSL keywords to prevent them from being captured as dependencies
      return 0 if ::Kernel.respond_to?(name, true) || name == :skip_unless

      @captured_deps << name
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
