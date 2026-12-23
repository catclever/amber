# frozen_string_literal: true

require_relative "test_helper"

class AmberGuardedLazyAndAuditTest < AmberTest::TestCase
  class MockLogger
    attr_reader :warnings

    def initialize
      @warnings = []
    end

    def warn(msg)
      @warnings << msg
    end
  end

  def setup
    Amber::Rules.clear!
    Amber.reset_config!
  end

  def teardown
    Amber::Rules.clear!
    Amber.reset_config!
  end

  def test_condition_guarded_lazy_dep_false_vs_true
    calls = 0
    mutex = Mutex.new

    Amber::Rules.register(:expensive_dep) do
      mutex.synchronize { calls += 1 }
      emit(:expensive_value)
    end

    Amber::Rules.register(:guarded_target) do
      condition(flag) do
        emit(expensive_dep, priority: 10)
      end
    end

    Amber::Rules.register(:guarded_target) do
      emit(:default_value, priority: 1)
    end

    primary = Amber::Rules.definitions[:guarded_target].first
    assert_equal [:flag], primary[:eager_deps]
    assert_equal [:expensive_dep], primary[:lazy_deps]
    assert_equal 10, primary[:priority]

    calls = 0 # Reset after boot-time dry run
    engine_false = Amber::Engine.new(flag: false)
    assert_equal :default_value, engine_false.resolve(:guarded_target)
    assert_equal 0, calls

    engine_true = Amber::Engine.new(flag: true)
    assert_equal :expensive_value, engine_true.resolve(:guarded_target)
    assert_equal 1, calls
  end

  def test_nested_condition_guards
    a_calls = 0
    b_calls = 0

    Amber::Rules.register(:dep_a) do
      a_calls += 1
      emit(true)
    end

    Amber::Rules.register(:dep_b) do
      b_calls += 1
      emit(:b_result)
    end

    Amber::Rules.register(:nested_target) do
      condition(outer_flag) do
        condition(inner_flag && dep_a) do
          emit(dep_b, priority: 10)
        end
      end
    end

    Amber::Rules.register(:nested_target) do
      emit(:fallback, priority: 1)
    end

    meta = Amber::Rules.definitions[:nested_target].first
    assert_equal [:outer_flag], meta[:eager_deps]
    assert_includes meta[:lazy_deps], :inner_flag
    assert_includes meta[:lazy_deps], :dep_a
    assert_includes meta[:lazy_deps], :dep_b

    a_calls = 0
    b_calls = 0
    assert_equal :fallback, Amber::Engine.new(outer_flag: false, inner_flag: true).resolve(:nested_target)
    assert_equal 0, a_calls
    assert_equal 0, b_calls

    assert_equal :fallback, Amber::Engine.new(outer_flag: true, inner_flag: false).resolve(:nested_target)
    assert_equal 0, a_calls
    assert_equal 0, b_calls

    assert_equal :b_result, Amber::Engine.new(outer_flag: true, inner_flag: true).resolve(:nested_target)
    assert_equal 1, a_calls
    assert_equal 1, b_calls
  end

  def test_calculate_only_prefetches_eager_deps
    lazy_calls = 0
    Amber::Rules.register(:lazy_calc_dep) do
      lazy_calls += 1
      emit(99)
    end

    lazy_calls = 0
    res_false = Amber::Engine.new(run_it: false).calculate do
      condition(run_it) { lazy_calc_dep }
    end
    assert_nil res_false
    assert_equal 0, lazy_calls

    res_true = Amber::Engine.new(run_it: true).calculate do
      condition(run_it) { lazy_calc_dep }
    end
    assert_equal 99, res_true
    assert_equal 1, lazy_calls
  end

  def test_high_priority_short_circuit_silent_vs_llm
    llm_calls = 0
    mutex = Mutex.new

    Amber::Rules.register(:llm_response) do
      mutex.synchronize { llm_calls += 1 }
      emit("llm_answer")
    end

    Amber::Rules.register(:assistant_reply) do
      condition(silent_mode) do
        emit("silent_ack", priority: 100)
      end
    end

    Amber::Rules.register(:assistant_reply) do
      emit(llm_response, priority: 10)
    end

    llm_calls = 0
    assert_equal "silent_ack", Amber::Engine.new(silent_mode: true).resolve(:assistant_reply)
    assert_equal 0, llm_calls

    assert_equal "llm_answer", Amber::Engine.new(silent_mode: false).resolve(:assistant_reply)
    assert_equal 1, llm_calls
  end

  def test_explicit_register_guards_and_lazy_deps
    eager_calls = 0
    body_calls = 0
    deferred_calls = 0

    Amber::Rules.register(:body_eager) do
      eager_calls += 1
      emit(10)
    end

    Amber::Rules.register(:deferred_dep) do
      deferred_calls += 1
      emit(5)
    end

    # Symbol guard
    Amber::Rules.register(:sym_guarded, priority: 50, guard: :feature_on, lazy_deps: [:deferred_dep]) do
      body_calls += 1
      base = body_eager
      extra = use_deferred ? deferred_dep : 0
      emit(base + extra)
    end

    Amber::Rules.register(:sym_guarded, priority: 1) do
      emit(0)
    end

    eager_calls = 0
    body_calls = 0
    deferred_calls = 0
    eng_off = Amber::Engine.new(feature_on: false, use_deferred: false)
    assert_equal 0, eng_off.resolve(:sym_guarded)
    assert_equal 0, eager_calls
    assert_equal 0, body_calls
    assert_equal 0, deferred_calls
    assert_equal [], eng_off.audit_log

    eng_on_no_deferred = Amber::Engine.new(feature_on: true, use_deferred: false)
    assert_equal 10, eng_on_no_deferred.resolve(:sym_guarded)
    assert_equal 1, eager_calls
    assert_equal 1, body_calls
    assert_equal 0, deferred_calls

    # Proc / lambda guard returning raw value without explicit emit
    Amber::Rules.register(:proc_guarded, priority: 80, guard: -> { mode == :fast }) do
      :fast_path
    end
    Amber::Rules.register(:proc_guarded, priority: 10, guard: proc { mode == :slow }) do
      :slow_path
    end

    assert_equal :fast_path, Amber::Engine.new(mode: :fast).resolve(:proc_guarded)
    assert_equal :slow_path, Amber::Engine.new(mode: :slow).resolve(:proc_guarded)
  end

  def test_graph_json_dot_and_cycle_detection_for_lazy_and_guarded_deps
    Amber::Rules.register(:shared_dep) { emit(1) }
    Amber::Rules.register(:lazy_only_dep) { emit(2) }
    Amber::Rules.register(:guarded_body_dep) { emit(3) }

    Amber::Rules.register(:combo, priority: 20, guard: :flag) do
      guarded_body_dep + shared_dep
    end

    Amber::Rules.register(:combo) do
      condition(shared_dep) do
        emit(lazy_only_dep, priority: 5)
      end
    end

    graph_json = Amber::Rules.to_graph_json
    combo_edges = graph_json[:edges].select { |e| e[:from] == :combo }
    by_to = combo_edges.each_with_object({}) { |e, h| h[e[:to]] = e }

    assert_equal combo_edges.size, combo_edges.map { |e| [e[:from], e[:to]] }.uniq.size
    assert_equal false, by_to[:flag][:lazy]
    assert_equal false, by_to[:shared_dep][:lazy]
    assert_equal false, by_to[:guarded_body_dep][:lazy]
    assert_equal true, by_to[:lazy_only_dep][:lazy]

    dot = Amber.graph
    assert_match(/Strategy 1 \(p=20\)/, dot)
    assert_match(/Strategy 2 \(p=5\)/, dot)
    assert_match(/"guarded_body_dep" -> "combo_s0" \[style=dotted, label="lazy"\];/, dot)
    assert_match(/"lazy_only_dep" -> "combo_s1" \[style=dotted, label="lazy"\];/, dot)
    assert_match(/"flag" -> "combo_s0";/, dot)
    assert_match(/"shared_dep" -> "combo_s1";/, dot)

    # Cycle through lazy dep
    Amber::Rules.clear!
    Amber::Rules.register(:cyc_a) { condition(true) { emit(cyc_b) } }
    Amber::Rules.register(:cyc_b) { emit(cyc_a) }
    err = assert_raises(Amber::CycleError) { Amber.check! }
    assert_match(/Circular dependency detected/, err.message)

    # Cycle through guard dep
    Amber::Rules.clear!
    Amber::Rules.register(:g_a, guard: :g_b) { emit(1) }
    Amber::Rules.register(:g_b) { emit(g_a) }
    assert_raises(Amber::CycleError) { Amber.check! }
  end

  def test_same_tier_concurrency_single_flight_and_ambiguity_error
    slow_calls = 0
    mutex = Mutex.new

    Amber::Rules.register(:slow_shared) do
      mutex.synchronize { slow_calls += 1 }
      sleep 0.05
      emit(42)
    end

    # Two concurrent strategies at same priority 10, one skips after sleeping
    Amber::Rules.register(:concurrent_rule) do
      val = slow_shared
      sleep 0.05
      condition(false) { emit(val, priority: 10) }
    end

    Amber::Rules.register(:concurrent_rule) do
      val = slow_shared
      sleep 0.05
      emit(val + 1, priority: 10)
    end

    slow_calls = 0
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = Amber::Engine.new.resolve(:concurrent_rule)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0

    assert_equal 43, result
    assert_equal 1, slow_calls
    assert elapsed < 0.14, "Expected concurrent same-tier strategies, took #{elapsed}s"

    # AmbiguityError when two strategies at highest priority both emit
    Amber::Rules.register(:ambig_rule) { emit(:one, priority: 10) }
    Amber::Rules.register(:ambig_rule) { emit(:two, priority: 10) }

    assert_raises(Amber::AmbiguityError) { Amber::Engine.new.resolve(:ambig_rule) }
  end

  def test_dynamic_priority_not_wrongly_skipped_and_ast_branching
    static_calls = 0

    Amber::Rules.register(:dyn_rule) do
      if boost
        emit(:dynamic_win, priority: 200)
      else
        emit(:dynamic_low, priority: 5)
      end
    end

    Amber::Rules.register(:dyn_rule) do
      static_calls += 1
      emit(:static_mid, priority: 100)
    end

    assert_nil Amber::Rules.definitions[:dyn_rule][0][:priority]
    assert_equal 100, Amber::Rules.definitions[:dyn_rule][1][:priority]

    static_calls = 0
    assert_equal :dynamic_win, Amber::Engine.new(boost: true).resolve(:dyn_rule)
    assert_equal 0, static_calls

    assert_equal :static_mid, Amber::Engine.new(boost: false).resolve(:dyn_rule)
    assert_equal 1, static_calls

    # Dynamic priority expression via dependency
    Amber::Rules.register(:expr_prio_rule) do
      emit(:from_expr, priority: custom_prio)
    end
    Amber::Rules.register(:expr_prio_rule) do
      emit(:from_static, priority: 50)
    end
    assert_nil Amber::Rules.definitions[:expr_prio_rule][0][:priority]
    assert_equal :from_expr, Amber::Engine.new(custom_prio: 90).resolve(:expr_prio_rule)
    assert_equal :from_static, Amber::Engine.new(custom_prio: 10).resolve(:expr_prio_rule)

    # Branching inside map/sum NOT around emit preserves static priority
    Amber::Rules.register(:non_emit_branch) do
      total = [1, 2, 3].sum do |n|
        next 0 unless n > 1

        n
      end
      emit(total, priority: 15)
    end
    assert_equal 15, Amber::Rules.definitions[:non_emit_branch][0][:priority]
    assert_equal 5, Amber::Engine.new.resolve(:non_emit_branch)
  end

  def test_error_audit_logging_and_lazy_dep_error_preservation
    Amber::Rules.register(:boom_rule) do
      1 / 0
    end
    Amber::Rules.register(:boom_rule) do
      emit(:recovered, priority: 0)
    end

    Amber::Rules.register(:business_skip_rule, guard: :allow) do
      emit(:ok, priority: 10)
    end
    Amber::Rules.register(:business_skip_rule) do
      emit(:skipped_fallback, priority: 0)
    end

    Amber::Rules.register(:rejection_rule) do
      emit(Amber::Failure.new("Invalid payload", { code: 422 }), priority: 10)
    end
    Amber::Rules.register(:rejection_rule) do
      emit(:valid_fallback, priority: 0)
    end

    Amber::Rules.register(:lazy_err_dep) do
      raise ArgumentError, "bad lazy input"
    end
    Amber::Rules.register(:lazy_caller) do
      condition(trigger) { emit(lazy_err_dep, priority: 10) }
    end

    eng = Amber::Engine.new(allow: false, trigger: true)

    # Fallback succeeds and error is audited
    assert_equal :recovered, eng.resolve(:boom_rule)
    assert_equal 1, eng.error_log.size
    entry = eng.error_log.first
    assert_equal :boom_rule, entry[:rule]
    assert_equal :error, entry[:type]
    assert_equal "ZeroDivisionError", entry[:error_class]
    assert_match(/divided by 0/, entry[:error_message])
    assert entry[:exception].is_a?(ZeroDivisionError)
    assert entry[:failure].is_a?(Amber::Failure)
    assert_equal 0, entry[:strategy_index]

    # Business skip is NOT logged
    assert_equal :skipped_fallback, eng.resolve(:business_skip_rule)
    assert_equal 1, eng.audit_log.size

    # Failure object logged as :rejection, not :error
    assert_equal :valid_fallback, eng.resolve(:rejection_rule)
    assert_equal 1, eng.rejection_log.size
    assert_equal :rejection, eng.rejection_log.first[:type]
    assert_equal "Data contained error", eng.rejection_log.first[:failure].error_msg
    assert_equal "Invalid payload", eng.rejection_log.first[:failure].data.error_msg
    assert_equal 1, eng.error_log.size

    # Lazy dep error preserves original exception class/message
    eng_lazy = Amber::Engine.new(trigger: true, strict: true)
    raised = assert_raises(ArgumentError) { eng_lazy.resolve(:lazy_caller) }
    assert_equal "bad lazy input", raised.message
    assert_equal 1, eng_lazy.error_log.size
    assert_equal "ArgumentError", eng_lazy.error_log.first[:error_class]
    assert_equal "bad lazy input", eng_lazy.error_log.first[:error_message]
  end

  def test_strict_true_dedup_debug_logger_and_global_config
    Amber::Rules.register(:inner_fail) do
      raise RuntimeError, "inner failure"
    end
    Amber::Rules.register(:outer_caller) do
      emit(inner_fail + 1)
    end
    Amber::Rules.register(:clean_skip, guard: -> { false }) do
      emit(:never)
    end
    Amber::Rules.register(:clean_skip) do
      emit(:clean_fallback, priority: 0)
    end

    logger = MockLogger.new
    Amber.configure do |c|
      c.strict = true
      c.debug = true
      c.logger = logger
    end

    eng = Amber::Engine.new
    assert_equal :clean_fallback, eng.resolve(:clean_skip)
    assert_equal [], eng.audit_log

    err = assert_raises(RuntimeError) { eng.resolve(:outer_caller) }
    assert_equal "inner failure", err.message
    assert_equal 1, eng.error_log.size
    assert_equal 1, logger.warnings.size
    assert_match(/inner failure/, logger.warnings.first)

    Amber.reset_config!
    assert_equal false, Amber.config.strict
    assert_equal false, Amber.config.debug
    assert_nil Amber.config.logger
  end

  def test_complex_example_regression
    load File.expand_path("../examples/complex/rules.rb", __dir__)
    Object.include(ComplexExample) unless Object.include?(ComplexExample)

    # Demo 1: Alice (Gold) + SAVE10 coupon -> approved
    demo1 = Amber::Engine.new(
      user_id_input: 1,
      items: [{ product_id: "p1", qty: 1 }],
      coupon_code: "SAVE10"
    ).resolve(:final_bill)
    assert_equal "approved", demo1[:status]
    assert_equal 1200, demo1[:subtotal]
    assert_equal 120.0, demo1[:discount]
    assert_equal 12.5, demo1[:shipping]
    assert_equal 1092.5, demo1[:total]

    # Demo 2: Bob (High Risk) without coupon -> rejected for Fraud
    demo2 = Amber::Engine.new(
      user_id_input: 2,
      items: [{ product_id: "p1", qty: 1 }]
    ).resolve(:final_bill)
    assert_equal({ status: "rejected", reason: "Fraud" }, demo2)

    # Demo 3: Charlie (Diamond) free shipping, no coupon
    demo3 = Amber::Engine.new(
      user_id_input: 3,
      items: [{ product_id: "p3", qty: 1 }]
    ).resolve(:final_bill)
    assert_equal "approved", demo3[:status]
    assert_equal 800, demo3[:subtotal]
    assert_equal 0.0, demo3[:shipping]
    assert_equal 5.0, demo3[:discount]
    assert_equal 795.0, demo3[:total]

    # Demo 4: Invalid product -> MissingDataError + rejection logged
    eng4 = Amber::Engine.new(
      user_id_input: 1,
      items: [{ product_id: "BAD_ID", qty: 1 }]
    )
    assert_raises(Amber::MissingDataError) { eng4.resolve(:final_bill) }
    assert eng4.rejection_log.any? { |e| e[:rule] == :inventory_status && e[:failure].error_msg == "Data contained error" }
  end
end
