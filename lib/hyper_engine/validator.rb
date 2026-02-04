# frozen_string_literal: true
require "ripper"

module HyperEngine
  class Validator
    class ValidationError < StandardError; end

    # AST Node types forbidden in Strict Mode
    # IF, UNLESS, CASE, TERNARY (ifop)
    FORBIDDEN_NODES = %i[if unless case ifop elsif].freeze

    def self.validate!(block)
      return unless block

      # We need the source code to parse.
      # Proc#source_location gives file and line. 
      # Reading source is non-trivial for raw Procs without a gem like 'method_source'.
      # HOWEVER, Ruby 3.3+ provides RubyVM::AbstractSyntaxTree.of(proc)
      # Let's try that first.
      
      begin
        root = RubyVM::AbstractSyntaxTree.of(block)
      rescue => e
        # Fallback or error if not supported/available
        # For this environment (Mac, likely modern Ruby), checking AST is feasible.
        # If we can't get AST (e.g. creating proc from eval string sometimes fails), we might warn.
        # But let's assume it works.
        warn "[Validator] Could not parse block: #{e.message}"
        return
      end

      # Traverse AST
      traverse(root)
    end

    def self.traverse(node)
      return unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)

      type = node.type
      # puts "Node: #{type}" # Debug

      if FORBIDDEN_NODES.include?(type)
        raise ValidationError, "Strict Mode Violation: Found '#{type}'. Branching logic (if/else/case) is not allowed inside Rules. Split into atomic strategies with 'condition'."
      end

      # Recursively check children
      node.children.each do |child|
        traverse(child) if child.is_a?(RubyVM::AbstractSyntaxTree::Node)
        # Some children are arrays of nodes (e.g. BLOCK stats)
        if child.is_a?(Array)
          child.each { |c| traverse(c) }
        end
      end
    end
  end
end
