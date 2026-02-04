#!/usr/bin/env ruby
# frozen_string_literal: true
require "json"
require "readline"
require_relative "../../lib/hyper_engine"
require_relative "db"
require_relative "rules"

include ComplexExample

puts "=== HyperEngine Complex Example CLI ==="
puts "Commands:"
puts "  help          Show this help"
puts "  graph         Dump dependency graph JSON"
puts "  users         List demo users"
puts "  products      List demo products"
puts "  coupons       List demo coupons"
puts "  eval <json>   Evaluate rules with JSON input"
puts "  demo 1        Run Demo: Alice (Gold) buying Laptop (High Value)"
puts "  demo 2        Run Demo: Bob (High Risk) buying Laptop"
puts "  demo 3        Run Demo: Charlie (Diamond) Free Shipping"
puts "  demo 4        Run Demo: Invalid Product (Should Fail)"
puts "  exit          Quit"

def run_eval(input)
  puts "\n--> Input: #{input.to_json}"
  # Initialize Engine
  engine = HyperEngine::Engine.new(input)
  
  # Resolve :final_bill
  begin
    result = engine.resolve(:final_bill)
    puts "\n✅ Result:"
    puts JSON.pretty_generate(result)
  rescue => e
    puts "\n❌ Error: #{e.message}"
    puts e.backtrace.first if ENV['DEBUG']
    
    # Audit Log Display
    if engine.audit_log.any?
      puts "\n📋 Audit Log (Rejections):"
      engine.audit_log.each do |entry|
        puts "  - Rule [#{entry[:rule]}] Rejected: #{entry[:failure].error_msg}"
        puts "    Data: #{entry[:failure].data}"
      end
    end
  end
end

def run_demo(n)
  case n
  when 1
    run_eval({ 
      user_id_input: 1, 
      items: [{product_id: "p1", qty: 1}],
      coupon_code: "SAVE10" 
    })
  when 2
    run_eval({ 
      user_id_input: 2, 
      items: [{product_id: "p1", qty: 1}]
    })
  when 3
    run_eval({ 
      user_id_input: 3, 
      items: [{product_id: "p3", qty: 1}]
    })
  end
end

while buf = Readline.readline("> ", true)
  cmd, args = buf.split(" ", 2)
  
  case cmd
  when "graph"
    puts JSON.pretty_generate(HyperEngine::Rules.to_graph_json)
  when "users"
    puts JSON.pretty_generate(MockDB.load_data[:users])
  when "products"
    puts JSON.pretty_generate(MockDB.load_data[:products])
  when "coupons"
    puts JSON.pretty_generate(MockDB.load_data[:coupons])
  when "eval"
    begin
      json = JSON.parse(args, symbolize_names: true)
      run_eval(json)
    rescue JSON::ParserError
      puts "Invalid JSON"
    end
  when "demo"
    arg = args.strip
    if ["1","2","3"].include?(arg)
      run_demo(arg.to_i)
    elsif arg == "4"
      puts "\nRunning Demo: Invalid Product (Should Fail)"
      run_eval({
        user_id_input: 1,
        items: [{ product_id: "BAD_ID", qty: 1 }]
      })
    else
      puts "Unknown demo"
    end
  when "exit", "quit"
    break
  when "help"
    # instructions printed at top
  else
    puts "Unknown command"
  end
end
