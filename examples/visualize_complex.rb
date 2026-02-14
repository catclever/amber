require_relative "../lib/hyper_engine"
require_relative "complex/rules"

puts "Generarting DOT file..."
dot_content = HyperEngine::Rules.to_dot

output_file = File.join(__dir__, "complex_rules.dot")
File.write(output_file, dot_content)

puts "✅ DOT file generated at: #{output_file}"
puts "If you have graphviz installed, you can render it with:"
puts "  dot -Tpng #{output_file} -o complex_rules.png"
