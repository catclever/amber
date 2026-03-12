require_relative "../lib/amber"

# 1. Register a clear cycle: A -> B -> A
Amber::Rules.register(:ping) do
  pong
end

Amber::Rules.register(:pong) do
  ping
end

puts "\n=== Testing Static Cycle Detection ==="
begin
  Amber::Rules.analyze_cycles!
  puts "❌ Tested Failed: Cycle NOT detected!"
  exit 1
rescue => e
  puts "✅ Test Passed: #{e.message}"
end
