# frozen_string_literal: true

require_relative "mock_db"

# =================================================
# Data Layer Rules (How to get objects)
# =================================================

# 1. Fetch User Object
# Strategy A: If we have user_id, lookup in DB. High Priority.
HyperEngine::Rules.register(:user) do
  condition(user_id) do
    u = MockDB.find_user(user_id)
    # Dynamic Priority: 10
    emit(u, priority: 10)
  end
end

# 2. Fetch Order Object
HyperEngine::Rules.register(:order) do
  condition(order_id) do
    MockDB.find_order(order_id)
  end
end

# 3. Inference Rule (The Magic): Infer user_id from order
# Simplified via DSL
HyperEngine::Rules.infer(:user_id, from: :order)


# =================================================
# Business Layer Rules (Logic on objects)
# =================================================

# 4. VIP Status
# We want :is_vip to be resolvable directly, delegating to user.is_vip
HyperEngine::Rules.infer(:is_vip, from: :user)

# 5. Discount Calculation
# Strategy A: VIP Discount (Priority 10)
HyperEngine::Rules.register(:discount) do
  # Only runs if is_vip is true. 
  # Spy captures :is_vip dependency.
  condition(is_vip) do
    emit(0.8, priority: 10)
  end
end

# Strategy B: Normal Discount (Priority 1)
HyperEngine::Rules.register(:discount) do
  # Always runs.
  emit(1.0, priority: 1)
end
