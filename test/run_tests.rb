# frozen_string_literal: true

require_relative "test_helper"

Dir[File.join(__dir__, "*_test.rb")].sort.each do |file|
  require file
end

summary = AmberTest.run_all!
exit(summary[:failed].zero? ? 0 : 1)
