# frozen_string_literal: true

module HyperEngine
  # Represents a computation failure or rejection.
  # When a Result wraps a Failure, it is considered "rejected" by the Engine.
  class Failure
    attr_reader :error_msg, :data

    def initialize(error_msg, data = nil)
      @error_msg = error_msg
      @data = data
    end

    def to_s
      "Failure: #{@error_msg} (Data: #{@data.inspect})"
    end
  end
end
