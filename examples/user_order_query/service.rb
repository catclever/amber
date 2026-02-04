# frozen_string_literal: true

require_relative "../../lib/hyper_engine"
require_relative "rules"

# Simulate a Generic Service Class
class OrderQueryService
  # Accepts context, an optional target (default nil), and an optional block.
  # If block is given, executes ad-hoc query.
  # If no block, resolves the specified target.
  def query(context, target = nil, &block)
    engine = HyperEngine::Engine.new(context)
    
    result = if block_given?
      engine.calculate(&block)
    elsif target
      engine.resolve(target)
    else
      raise ArgumentError, "Must provide a target or a block"
    end
    
    puts "✅ Success: #{result.inspect}"
    result
  rescue => e
    puts "❌ Error: #{e.class} - #{e.message}"
  end
end

service = OrderQueryService.new

puts "\n--- Scenario A: Full Context (User + Order) ---"
# Most robust. We know exactly who it is.
# We must now explicitly ask for :discount
service.query({ user_id: 101, order_id: "ORD_A" }, :discount)

puts "\n--- Scenario: Bill Generation (Structure Return) ---"
# Providing a block to define what we want
service.query({ user_id: 101, order_id: "ORD_A" }) do
  {
    customer: user.name,
    original_amount: order.amount,
    discount_rate: discount,
    final_amount: order.amount * discount,
    generated_at: Time.now.to_s
  }
end


puts "\n--- Scenario B: Inference (Order Only) ---"
# We only have Order ID. Explicitly ask for :discount
service.query({ order_id: "ORD_B" }, :discount) 
# Verify we can infer user object directly (Querying :user explicitly)
puts " > Verifying User Inference (Querying :user):"
service.query({ order_id: "ORD_B" }, :user)


puts "\n--- Scenario C: Partial Data (Orphan Order) ---"
# Order exists, but user_id is nil inside it.
service.query({ order_id: "ORD_C" }, :discount)

puts "\n--- Scenario D: Invalid ID (Ghost User) ---"
# user_id provided, but DB returns nil.
service.query({ user_id: 999 }, :discount)

puts "\n--- Scenario E: Missing Everything ---"
service.query({}, :discount)
