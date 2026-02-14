require_relative "../lib/hyper_engine"

# 1. Register a clear cycle: A -> B -> A
HyperEngine::Rules.register(:ping) do
  pong
end

HyperEngine::Rules.register(:pong) do
  ping
end

puts "\n=== Testing Static Cycle Detection ==="
begin
  HyperEngine::Rules.analyze_cycles!
  puts "❌ Tested Failed: Cycle NOT detected!"
  exit 1
rescue => e
  puts "✅ Test Passed: #{e.message}"
end
