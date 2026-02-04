# frozen_string_literal: true

require_relative "lib/hyper_engine/version"

Gem::Specification.new do |spec|
  spec.name = "hyper_engine"
  spec.version = HyperEngine::VERSION
  spec.authors = ["Kael"]
  spec.email = ["kael@example.com"]

  spec.summary = "A concurrent backward-chaining engine based on static graph analysis."
  spec.description = "HyperEngine allows you to define business rules with implicit dependencies and resolves them concurrently using a backward-chaining strategy."
  spec.homepage = "http://example.com"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.0.0"

  spec.files = Dir.chdir(__dir__) do
    Dir["{lib}/**/*", "README.md", "LICENSE.txt"]
  end

  spec.add_dependency "concurrent-ruby", "~> 1.2"
end
