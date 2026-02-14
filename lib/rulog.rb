# frozen_string_literal: true

require_relative "hyper_engine/version"
require_relative "hyper_engine/failure"
require_relative "hyper_engine/result"
require_relative "hyper_engine/validator"
require_relative "hyper_engine/rules"
require_relative "hyper_engine/engine"

module HyperEngine
  class Error < StandardError; end
  class AmbiguityError < Error; end
end
