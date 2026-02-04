这是一个非常棒的决定。你正在构建的是一个 **基于静态依赖图的并发后向求解引擎（Concurrent Backward-Chaining Engine based on Static Graph）** 。

为了让你能够直接动手实现，我将整个思路整理为一份**架构设计蓝图**和一份 **核心 MVP 代码** 。

---

### 第一部分：架构设计蓝图

系统的生命周期分为两个截然不同的阶段，这种分离是高性能的关键：

#### 1. 启动阶段 (Boot Phase) —— "绘制地图"

在这个阶段，我们不处理任何业务请求。系统像爬虫一样扫描所有规则。

- **输入：** 你的 DSL 代码（Ruby Blocks）。
- **工具：** `DependencySpy`（间谍对象）。
- **动作：** **空转（Dry Run）** 。让间谍跑一遍代码，捕获它读取了哪些 key。
- **输出：** `Registry`（静态注册表）。结构为 `输出字段 => { 依赖列表, 计算逻辑 }`。

#### 2. 运行阶段 (Runtime Phase) —— "按图索骥"

在这个阶段，真正的请求进来了。

- **输入：** `Context` (初始数据) + `Target` (你想要的结果字段)。
- **工具：** `Resolver`（求解器） + `Promise`（并发原语）。
- **动作：** **递归解析 + 缓存 Promise** 。
  1. 我要算 Target？查 Registry，发现需要 A 和 B。
  2. 并发启动 A 和 B 的计算任务（Promise）。
  3. A 和 B 内部可能继续递归依赖 C、D...
  4. 如果 A 在 Context 里已有，直接返回完成态的 Promise。
- **输出：** 最终计算结果（Hash）。

---

### 第二部分：完整实现代码 (Ruby)

这是一个单文件、可运行的 MVP 实现。它包含了隐式发现、静态注册、并发求解和跳过逻辑。

你需要安装 `concurrent-ruby`：

**Bash**

```
gem install concurrent-ruby
```

**Ruby**

```
require 'concurrent'
require 'set'

module HyperEngine
  # =================================================
  # 1. 核心定义层 (DSL & Registry)
  # =================================================
  class Registry
    # 存储结构: { key => [ { deps: [...], block: Proc } ] }
    # 允许一个 Key 有多个计算策略 (Strategy Pattern)
    @definitions = Hash.new { |h, k| h[k] = [] }

    class << self
      attr_reader :definitions

      def register(name, &block)
        # --- A. 启动时空转 (Boot-time Dry Run) ---
        spy = DependencySpy.new
        begin
          spy.instance_eval(&block)
        rescue
          # 忽略空转时的运行时错误，我们只关心依赖
        end

        # --- B. 注册静态图 ---
        @definitions[name] << {
          deps: spy.captured_deps.to_a,
          block: block
        }
        puts "[Registry] Registered rule: :#{name}, depends on: #{spy.captured_deps.to_a}"
      end
    end
  end

  # 间谍对象：用于捕获依赖
  class DependencySpy < BasicObject
    attr_reader :captured_deps
    def initialize; @captured_deps = ::Set.new; end
    def method_missing(name, *args)
      @captured_deps << name
      0 # 返回假数据，防止数学运算报错
    end
  end

  # =================================================
  # 2. 运行时核心 (Resolver & Engine)
  # =================================================
  class Engine
    def initialize(input_context = {})
      @context = input_context
      @memo = {} # 缓存 Promise: key => Concurrent::Promise
    end

    # 对外入口：我要什么
    def resolve(target)
      fetch_promise(target).value! # 阻塞等待最终结果
    end

    private

    def fetch_promise(key)
      # 1. 缓存命中：如果这个节点已经在算（或算完了），直接返回同一个 Promise
      return @memo[key] if @memo.key?(key)

      # 2. 创建新任务
      @memo[key] = Concurrent::Promise.execute do
        solve_node(key)
      end
    end

    def solve_node(key)
      # A. 如果输入数据里有，直接返回 (Fact)
      return @context[key] if @context.key?(key)

      # B. 查找规则
      strategies = Registry.definitions[key]
      raise "MissingData: 无法找到 [#{key}] 的值或计算规则" if strategies.empty?

      # C. 尝试策略 (Prolog 风格: 找到第一个能跑通的策略)
      last_error = nil

      strategies.each do |strategy|
        begin
          # C1. 递归并发拉取依赖
          # map 返回一组 Promise，瞬间完成，不阻塞
          dep_promises = strategy[:deps].map { |dep| fetch_promise(dep) }

          # C2. 等待所有依赖就绪 (Wait)
          # zip 会等待所有依赖计算完毕，并收集结果
          dep_values = Concurrent::Promise.zip(*dep_promises).value!

          # C3. 构造执行上下文
          # 将依赖值组装成 Hash 供 block 使用
          runtime_ctx = ExecutionContext.new(@context, strategy[:deps].zip(dep_values).to_h)

          # C4. 执行逻辑
          return runtime_ctx.instance_eval(&strategy[:block])

        rescue => e
          # 当前策略失败（可能是依赖缺失，也可能是逻辑跳过），尝试下一个
          last_error = e
          next
        end
      end

      # 所有策略都失败
      raise last_error
    end
  end

  # 执行上下文：真正运行代码的地方
  class ExecutionContext < BasicObject
    def initialize(global_input, computed_deps)
      @global_input = global_input
      @computed_deps = computed_deps
    end

    # 支持 skip_unless 语法
    def skip_unless(condition)
      ::Kernel.raise "Skipped: Condition failed" unless condition
    end

    def method_missing(name, *args)
      if @computed_deps.key?(name)
        @computed_deps[name]
      elsif @global_input.key?(name)
        @global_input[name]
      else
        ::Kernel.raise "RuntimeError: Missing dependency #{name}"
      end
    end
  end
end
```

---

### 第三部分：业务代码实战 (怎么用)

这是你未来写业务逻辑的样子。完全隐式，支持多策略。

**Ruby**

```
# =================================================
# 定义规则 (这部分代码通常在 initializer 里加载)
# =================================================

# 规则 1: 基础价格 (模拟耗时 API)
HyperEngine::Registry.register(:base_price) do
  puts "   [IO] Fetching base price..."
  sleep 1 # 模拟网络延迟
  100
end

# 规则 2: 税率
HyperEngine::Registry.register(:tax_rate) do
  0.1
end

# 规则 3: 折扣 - 策略 A (VIP)
# 隐式依赖发现：它读了 is_vip，所以依赖 is_vip
HyperEngine::Registry.register(:discount) do
  skip_unless is_vip == true
  puts "   [Log] Applied VIP discount"
  0.8
end

# 规则 4: 折扣 - 策略 B (普通用户)
# 如果策略 A 失败 (不是VIP)，引擎会自动试这个
HyperEngine::Registry.register(:discount) do
  puts "   [Log] Applied Normal discount"
  1.0
end

# 规则 5: 最终价格
HyperEngine::Registry.register(:final_price) do
  # 依赖自动聚合：base_price, tax_rate, discount
  (base_price * discount) * (1 + tax_rate)
end

# =================================================
# 实际运行
# =================================================

puts "\n=== 测试 1: VIP 用户 ==="
start = Time.now
engine = HyperEngine::Engine.new({ is_vip: true })
result = engine.resolve(:final_price)
puts "Result: #{result}"
puts "Time: #{Time.now - start}s (应该接近1s，因为并发)"

puts "\n=== 测试 2: 普通用户 ==="
# 引擎会自动：
# 1. 试 discount 策略 A -> 发现 is_vip 不满足 -> 抛出 Skip
# 2. 捕获异常 -> 试 discount 策略 B -> 成功
engine2 = HyperEngine::Engine.new({ is_vip: false })
puts "Result: #{engine2.resolve(:final_price)}"
```

---

### 第四部分：实现细节中的关键点 (Key Takeaways)

1. DependencySpy 的魔法：
   注意 DependencySpy 继承自 BasicObject。这是 Ruby 中最干净的类。它没有任何预定义方法，所以你在 Block 里写的任何变量名（如 base_price）都会触发 method_missing，从而被我们捕获为依赖。
2. Promise 的缓存 (@memo)：
   这是后向求解性能不崩塌的关键。
   - `final_price` 依赖 `discount` 和 `base_price`。
   - `discount` 内部可能也依赖 `base_price`（假设）。
   - 如果没有 `@memo`，`base_price` 会被计算两次。
   - 有了 `@memo`，第二次请求 `base_price` 时，拿到的是 **同一个正在运行的 Promise** ，它会等待第一次计算的结果，而不是重新计算。
3. 策略模式 (Strategy Pattern)：
   我在 Registry 里用了一个数组 [] 来存规则。
   在 solve_node 里，我遍历这个数组。这实现了类似 Prolog 的“规则匹配”：这条路走不通（缺数据或被 skip_unless 拦截），就走下一条路。
4. 隐式并发 (Implicit Concurrency)：
   在 fetch_promise 中，我们使用 strategy[:deps].map { ... }。
   这行代码在 Ruby 中会瞬间遍历完依赖列表，触发所有子节点的 Concurrent::Promise.execute。
   这意味着：只要依赖树一旦展开，所有叶子节点的 IO 操作是瞬间同时发起的。

### 接下来你要做的事

这个 MVP 已经具备了核心骨架。你可以直接拿去扩充：

1. **更复杂的 Spy：** 目前的 Spy 无法进入 `if/else` 分支。如果你需要精确控制，可以增加 `depends_on :xxxx` 这种 DSL 辅助显式声明。
2. **循环检测：** 在 `fetch_promise` 里加一个 `call_stack` 数组，如果发现 key 已经在栈里，抛出 `CyclicDependencyError`。
3. **可视化：** 既然有了静态的 `Registry`，你可以写一个小脚本，把它导出成 `Graphviz (DOT)` 文件。这样你就能生成一张漂亮的业务逻辑流程图，看看你的系统到底长什么样。

祝你实现顺利！这会是一个非常优雅且强大的系统。
