# HyperEngine

[![Ruby](https://img.shields.io/badge/Language-Ruby-red.svg)](https://www.ruby-lang.org/)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE.txt)

**A Concurrent Backward-Chaining Rule Engine based on Static Graph Analysis.**

HyperEngine transforms your business logic into a dependency graph, allowing for **Implicit Discovery**, **Concurrent Resolution**, and **Strategy Racing**.

It is designed for building complex, high-performance decision systems—such as **AI Agents**, **Dynamic Pricing**, **Risk Control**, and **Recommendation Systems**.

---

## 📖 Documentation / 文档

- [English Version](#english-version)
- [中文版本](#chinese-version)

---

<a name="english-version"></a>
## English Version

### 1. Installation

```ruby
# Gemfile
gem 'hyper_engine'
```

### 2. Practical Guide: Building a System

To build a maintainable HyperEngine system (e.g., an E-Commerce Pricing System), we recommend the following structure:

```
my_app/
├── app/
│   ├── rules/                 # Where your logic lives
│   │   ├── pricing_rules.rb
│   │   ├── risk_rules.rb
│   │   └── ai_rules.rb
│   └── services/              # Entry points for your app
│       └── pricing_service.rb
├── config/
│   └── initializers/
│       └── hyper_engine.rb           # HyperEngine configuration
└── Gemfile
```

#### Step 1: Define Rules (`app/rules/pricing_rules.rb`)

Write your business logic as atomic rules. Do not worry about execution order; HyperEngine handles that.

```ruby
# 1. Define the Goal
HyperEngine::Rules.register(:final_price) do
  # "I need base_price and discount to calculate final_price"
  base_price * discount
end

# 2. Define Strategies for Dependencies

# Strategy A: VIP Discount
HyperEngine::Rules.register(:discount) do
  # If is_vip is false, this strategy is skipped (returns nil)
  condition(is_vip) 
  emit(0.8, priority: 10)
end

# Strategy B: Normal User (Fallback)
HyperEngine::Rules.register(:discount) do
  emit(1.0, priority: 1)
end

# 3. External Data (Inputs)
# You don't need to register input data. If the specific key is passed in the Context, 
# HyperEngine uses it automatically.
```

#### Step 2: Create the Service (`app/services/pricing_service.rb`)

Wrap the engine execution in a service object.

```ruby
class PricingService
  def self.calculate(user:, product:)
    # 1. Prepare Context (Facts)
    # Gather everything "known" at this moment.
    context = {
      is_vip: user.vip?,
      base_price: product.price,
      user_id: user.id
    }

    # 2. Initialize Engine
    engine = HyperEngine::Engine.new(context)

    # 3. Ask for the Goal
    # HyperEngine will figure out it needs to calculate :discount first.
    engine.resolve(:final_price)
  end
end
```

### 3. Core Capabilities

HyperEngine comes with built-in tools to help you manage complexity.

#### A. Cycle Detection (Self-Check)

Run this in your test suite or initializer to ensure no circular dependencies (e.g., A -> B -> A).

```ruby
# config/initializers/hyper_engine.rb
HyperEngine.check! 
# Output: ✅ No circular dependencies detected.
```

#### B. Visualization (The Brain Map)

Export your rule graph to see exactly how your system "thinks".

```ruby
# Rakefile or script
File.write("logic.dot", HyperEngine.graph)
# Convert to PNG: `dot -Tpng logic.dot -o logic.png`
```

---

<a name="chinese-version"></a>
## 中文版本

### 1. 安装

```ruby
# Gemfile
gem 'hyper_engine'
```

### 2. 实战指南：如何搭建一个系统

为了构建可维护的 HyperEngine 系统（例如电商定价系统），我们推荐以下目录结构：

```
my_app/
├── app/
│   ├── rules/                 # 存放业务逻辑
│   │   ├── pricing_rules.rb   # 定价规则
│   │   ├── risk_rules.rb      # 风控规则
│   │   └── ai_rules.rb        # AI 相关的 Prompt 规则
│   └── services/              # 应用入口
│       └── pricing_service.rb
├── config/
│   └── initializers/
│       └── hyper_engine.rb           # HyperEngine 初始化配置
└── Gemfile
```

#### 第一步：定义规则 (`app/rules/pricing_rules.rb`)

将业务逻辑拆解为原子化的规则。不需要关心执行顺序，HyperEngine 会自动处理。

```ruby
# 1. 定义最终目标
HyperEngine::Rules.register(:final_price) do
  # 隐式依赖：基础价格 * 折扣
  # 引擎会自动发现并计算这两个依赖
  base_price * discount
end

# 2. 定义计算策略

# 策略 A：VIP 折扣
HyperEngine::Rules.register(:discount) do
  condition(is_vip) # 如果不是 VIP，此策略跳过
  emit(0.8, priority: 10)
end

# 策略 B：普通用户 (兜底)
HyperEngine::Rules.register(:discount) do
  emit(1.0, priority: 1)
end

# 3. 外部数据 (Inputs)
# 不需要特别注册。只要在 Context 中传入了 :base_price，
# 引擎就会自动使用它。
```

#### 第二步：创建服务 (`app/services/pricing_service.rb`)

使用 Service Object 封装引擎调用。

```ruby
class PricingService
  def self.calculate(user:, product:)
    # 1. 准备上下文 (Context)
    # 收集当前时刻所有“已知事实”
    context = {
      is_vip: user.vip?,
      base_price: product.price,
      user_id: user.id
    }

    # 2. 初始化引擎
    engine = HyperEngine::Engine.new(context)

    # 3. 请求目标
    # 引擎会自动发现它需要先算 :discount，并并发执行
    engine.resolve(:final_price)
  end
end
```

### 3. 核心能力 (Core Capabilities)

HyperEngine 内置了强大的工具来帮助你管理复杂度。

#### A. 循环依赖检测 (Self-Check)

建议在测试环境或初始化时运行，确保没有死循环（如 A -> B -> A）。

```ruby
# config/initializers/hyper_engine.rb
HyperEngine.check! 
# 输出: ✅ No circular dependencies detected.
```

#### B. 可视化 (The Brain Map)

导出规则图，直观地看到你的系统是如何“思考”的。

```ruby
# Rakefile 或脚本
File.write("logic.dot", HyperEngine.graph)
# 转为图片: `dot -Tpng logic.dot -o logic.png`
```
