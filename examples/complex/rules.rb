# frozen_string_literal: true
require_relative "db"

module ComplexExample
  # Load dependencies but don't re-register if already loaded by another file
end

# 1. Basic Inferences
# -----------------
HyperEngine::Rules.register(:user) do
  condition(user_id_input) do
    # Functional approach for lookup
    u = MockDB.find_user(user_id_input)
    emit(u, priority: 1)
  end
end

HyperEngine::Rules.register(:coupon) do
  condition(coupon_code) do
    c = MockDB.find_coupon(coupon_code)
    emit(c, priority: 1)
  end
end

# 2. Inventory Check (Atomic)
# ---------------------------
HyperEngine::Rules.register(:inventory_status) do
  # Map is allowed as long as block is linear
  condition(items) do
    results = items.map do |item|
      # Atomic helper handles logic, keeps rule linear
      MockDB.check_availability(item)
    end
    emit(results, priority: 1)
  end
end


# 3. Subtotal
# -----------
HyperEngine::Rules.register(:subtotal) do
  condition(items) do
    # Functional sum is fine
    total = items.sum do |item|
      product = MockDB.find_product(item[:product_id])
      (product || {price: 0})[:price] * item[:qty]
    end
    emit(total)
  end
end

# 4. Shipping Cost (Decomposed)
# -----------------------------

# Strategy A: Diamond (Free)
HyperEngine::Rules.register(:shipping_cost) do
  # Explicit Condition
  condition(user[:vip_level] == "Diamond") do
    emit(0.0, priority: 100)
  end
end

# Strategy B: Standard Base + Heavy
HyperEngine::Rules.register(:shipping_cost) do
  # Implicit else? No, just another strategy.
  # If Diamond, Strategy A (100) wins. 
  # If not Diamond, Strategy A returns nil (skip). Strategy B (1) runs.
  
    condition(items && user) do
    # Calc Weight
    shipping_surcharges = items.sum do |item|
      p = MockDB.find_product(item[:product_id])
      (p || {weight: 0})[:weight] * item[:qty]
    end

    # Graph-based Surcharges: 
    # instead of if/else logic here, we sum up independent surcharge rules.
    emit(10.0 + shipping_surcharges, priority: 1)
  end
end

# 4.1 Shipping Surcharges (Aggregation Pattern)
# We need a rule that sums up other rules? 
# Engine selects ONE result.
# We can't easily "sum all :shipping_surcharge rules".
# But we can infer :heavy_surcharge and :region_surcharge independently.

HyperEngine::Rules.register(:shipping_surcharges) do
  condition(heavy_surcharge && region_surcharge) do
    # Just sum them
    emit(heavy_surcharge + region_surcharge)
  end
end

# Heavy Surcharge: Active
HyperEngine::Rules.register(:heavy_surcharge) do
  condition(items) do
    weight = items.sum { |i| (MockDB.find_product(i[:product_id]) || {weight: 0})[:weight] * i[:qty] }
    
    # Guard clause
    condition(weight > 10) do
       emit(50.0)
    end
  end
end

# Heavy Surcharge: Inactive (Fallback)
HyperEngine::Rules.register(:heavy_surcharge) do
   emit(0.0, priority: 0)
end

# Region Surcharge: Logic
HyperEngine::Rules.register(:region_surcharge) do
  condition(user && inventory_status) do
    # Functional check
    cross_region = inventory_status.any? do |status|
       w = MockDB.find_warehouse(status[:warehouse])
       w && w[:location] != user[:region]
    end
    
    condition(cross_region) do
      emit(20.0)
    end
  end
end

# Region Surcharge: Fallback
HyperEngine::Rules.register(:region_surcharge) do
  emit(0.0, priority: 0)
end


# 5. Discount Rules (Atomic)
# --------------------------

# Type 1: Percent Coupon
HyperEngine::Rules.register(:discount_amount) do
  condition(coupon[:type] == "percent" && subtotal) do
    # We assume simple percent for now to avoid nested IF for category
    # Or strict "No Category"
    condition(coupon[:category].nil?) do
      emit(subtotal * coupon[:value], priority: 10)
    end
  end
end

# Type 1b: Percent Coupon w/ Category
HyperEngine::Rules.register(:discount_amount) do
  condition(coupon[:type] == "percent" && coupon[:category]) do
    eligible = items.sum do |item|
       p = MockDB.find_product(item[:product_id])
       same_cat = (p && p[:category] == coupon[:category])
       
       # Guard inside map via 'next' allowed
       next 0 unless same_cat
       p[:price] * item[:qty]
    end
    emit(eligible * coupon[:value], priority: 10)
  end
end

# Type 2: Fixed Coupon
HyperEngine::Rules.register(:discount_amount) do
  condition(coupon[:type] == "fixed") do
    condition(subtotal >= (coupon[:min_spend] || 0)) do
      emit(coupon[:value], priority: 10)
    end
  end
end

# Strategy B: Gold Member
HyperEngine::Rules.register(:discount_amount) do
  condition(user[:vip_level] == "Gold") do
    emit(subtotal * 0.1, priority: 5)
  end
end

# Strategy C: Seasonal
HyperEngine::Rules.register(:discount_amount) do
  condition(subtotal > 100) do
    emit(5.0, priority: 1)
  end
end

# Fallback
HyperEngine::Rules.register(:discount_amount) do
  emit(0, priority: 0)
end


# 6. Fraud (Atomic)
# -----------------

# High Risk Rule
HyperEngine::Rules.register(:fraud_risk) do
  # Combined condition
  condition(subtotal > 1000 && user[:risk_score] > 50) do
    emit(:high, priority: 10)
  end
end

# Safe Rule (Explicit condition for safety, or implicit fallback)
HyperEngine::Rules.register(:fraud_risk) do
  condition(subtotal <= 1000 || user[:risk_score] <= 50) do
    emit(:safe, priority: 5)
  end
end

# 7. Final Bill
# -------------
HyperEngine::Rules.register(:final_bill) do
  # Reject Path
  condition(fraud_risk == :high) do
     emit({ status: "rejected", reason: "Fraud" }, priority: 100)
  end
end

HyperEngine::Rules.register(:final_bill) do
  # Approve Path
  condition(fraud_risk != :high) do
    # Dependencies
    d = discount_amount
    ship = shipping_cost
    tot = subtotal + ship - d
    
    emit({
      status: "approved",
      subtotal: subtotal,
      shipping: ship,
      discount: d,
      total: tot,
      items_stock: inventory_status
    }, priority: 1)
  end
end

# User ID
HyperEngine::Rules.register(:user_id) do
  emit(user_id_input)
end
