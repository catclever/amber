# frozen_string_literal: true

require "ostruct"

# MockDB simulates a database/ORM layer
class MockDB
  # Simulate a clean user table
  # User 101: VIP
  # User 102: Normal
  USERS = {
    101 => OpenStruct.new(id: 101, name: "Alice", is_vip: true),
    102 => OpenStruct.new(id: 102, name: "Bob", is_vip: false)
  }.freeze

  # Simulate an orders table
  ORDERS = {
    "ORD_A" => OpenStruct.new(id: "ORD_A", user_id: 101, amount: 200),
    "ORD_B" => OpenStruct.new(id: "ORD_B", user_id: 102, amount: 50),
    "ORD_C" => OpenStruct.new(id: "ORD_C", user_id: nil, amount: 10) # Orphan order
  }.freeze

  def self.find_user(id)
    # Simulate DB Latency
    sleep 0.2
    USERS[id]
  end

  def self.find_order(id)
    sleep 0.2
    ORDERS[id] # Returns nil if not found
  end
end
