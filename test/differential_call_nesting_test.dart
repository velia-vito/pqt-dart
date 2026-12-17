// Differential test suite pinning the EXISTING behavior of the call-nesting
// gate. Each case group pins a boundary pair as TWO test methods: the _clean
// method asserts the fixture is clean at limit == expected; the _fires
// method asserts the lint fires on the function-name token at limit ==
// expected - 1. One assertion per METHOD is load-bearing: within one test
// method the analyzer driver caches resolution by PATH (content never
// participates in invalidation), so a second assert in the same method
// re-serves the first's result. Each test method gets a fresh instance, a
// fresh in-memory filesystem, and a fresh driver (empty path-keyed cache),
// so a lone assertion always resolves with that method's registered rule +
// config. Spec mismatches are recorded as FINDINGS, not fixes.
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/call_nesting_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCallNestingTest);
  });
}

/// Builds a config that sets only the call-nesting limit.
PqtConfig nestingConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  call_nesting:
    limit: $limit
''');

@reflectiveTest
class DifferentialCallNestingTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = CallNestingRule();
    super.setUp();
  }

  /// Registers the call-nesting rule at [limit] and asserts that [source]
  /// produces no diagnostics at all.
  ///
  /// Called from exactly one test method per boundary pair: every test
  /// method gets a fresh instance, a fresh in-memory filesystem, and a fresh
  /// analysis driver, so this single assertion always resolves [source] with
  /// the rule registered here. Within one method the driver caches resolution
  /// by path, which is why each pair is split across two methods.
  Future<void> _assertCleanAtLimit(String source, int limit) async {
    rule = CallNestingRule(nestingConfigWithLimit(limit));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertNoDiagnostics(source);
  }

  /// Registers the call-nesting rule at [limit] minus one and asserts that
  /// [source]'s only call-nesting violation fires on the [name] token
  /// (`lint(source.indexOf(name), name.length)`).
  ///
  /// Mirrors [_assertCleanAtLimit]: the fires side lives in its own test
  /// method so the per-method, path-keyed resolution cache cannot serve the
  /// clean side's result.
  Future<void> _assertFiresAtLimit(
    String source,
    String name,
    int limit,
  ) async {
    rule = CallNestingRule(nestingConfigWithLimit(limit - 1));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertDiagnostics(source, [lint(source.indexOf(name), name.length)]);
  }

  // ---------------------------------------------------------------------
  // Default limit (4) — boundary pair at PURE DEFAULT (no config swap).
  // ---------------------------------------------------------------------

  void test_four_deep_calls_are_clean_at_pure_default() async {
    await assertNoDiagnostics('''
void alpha() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''');
  }

  void test_five_deep_calls_violate_at_pure_default() async {
    final source = '''
void alpha() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('alpha'), 'alpha'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Depth pins at explicit limits: nested calls 2/3/4/5.
  // ---------------------------------------------------------------------

  void test_depth_two_boundary_clean() async {
    await _assertCleanAtLimit('''
void host() {
  sink(sink(1));
}

int sink(int x) => x;
''', 2);
  }

  void test_depth_two_boundary_fires() async {
    await _assertFiresAtLimit(
      '''
void host() {
  sink(sink(1));
}

int sink(int x) => x;
''',
      'host',
      2,
    );
  }

  void test_depth_three_boundary_clean() async {
    await _assertCleanAtLimit('''
void host() {
  sink(sink(sink(1)));
}

int sink(int x) => x;
''', 3);
  }

  void test_depth_three_boundary_fires() async {
    await _assertFiresAtLimit(
      '''
void host() {
  sink(sink(sink(1)));
}

int sink(int x) => x;
''',
      'host',
      3,
    );
  }

  void test_depth_four_boundary_clean() async {
    await _assertCleanAtLimit('''
void host() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''', 4);
  }

  void test_depth_four_boundary_fires() async {
    await _assertFiresAtLimit(
      '''
void host() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''',
      'host',
      4,
    );
  }

  void test_depth_five_boundary_clean() async {
    await _assertCleanAtLimit('''
void host() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''', 5);
  }

  void test_depth_five_boundary_fires() async {
    await _assertFiresAtLimit(
      '''
void host() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''',
      'host',
      5,
    );
  }

  void test_mixed_call_kinds_nest_at_matching_depth_clean() async {
    // f(g(H().m(k(1)))): f = 1, g = 2, H().m = 3 (receiver H() stays
    // flat), k = 4 (m's argument list adds). H.m's arrow body holds no
    // call, so only host fires at limit 3.
    await _assertCleanAtLimit('''
class H {
  int m(int x) => x;
}

int k(int x) => x;

int g(int x) => x;

int f(int x) => x;

void host() {
  f(g(H().m(k(1))));
}
''', 4);
  }

  void test_mixed_call_kinds_nest_at_matching_depth_fires() async {
    // f(g(H().m(k(1)))): f = 1, g = 2, H().m = 3 (receiver H() stays
    // flat), k = 4 (m's argument list adds). H.m's arrow body holds no
    // call, so only host fires at limit 3.
    await _assertFiresAtLimit(
      '''
class H {
  int m(int x) => x;
}

int k(int x) => x;

int g(int x) => x;

int f(int x) => x;

void host() {
  f(g(H().m(k(1))));
}
''',
      'host',
      4,
    );
  }

  // ---------------------------------------------------------------------
  // Receivers stay flat: fluent chains and receivers-with-arguments.
  // ---------------------------------------------------------------------

  void test_fluent_chain_is_depth_one() async {
    // Beta().step().go(): three linked calls, but no argument nesting.
    // The Beta methods' arrow bodies each hold one construction (depth 1),
    // so everything stays exactly at the limit.
    await _assertCleanAtLimit('''
class Beta {
  Beta step() => Beta();
  Beta go() => Beta();
}

void host() {
  Beta().step().go();
}
''', 1);
  }

  // Firing-side twin of test_fluent_chain_is_depth_one: the same chain
  // shape at the same limit, but one argument now nests a call, so the
  // gate must fire. (_assertFiresAtLimit at limit 2 registers limit 1.)
  void test_fluent_chain_twin_fires_when_argument_nests() async {
    final source = '''
class Beta {
  Beta step() => Beta();
  Beta go(int x) => x > 0 ? Beta() : Beta();
}

int sink(int x) => x;

void host() {
  Beta().step().go(sink(1));
}
''';
    await _assertFiresAtLimit(source, 'host', 2);
  }

  void test_receiver_with_argument_stays_depth_one() async {
    // Delta().step(1).go(): the literal argument holds no call, so the
    // chain stays at depth 1 even though step takes an argument.
    await _assertCleanAtLimit('''
class Delta {
  Delta step(int x) => x > 0 ? Delta() : Delta();
  Delta go() => Delta();
}

void host() {
  Delta().step(1).go();
}
''', 1);
  }

  // Firing-side twin of test_receiver_with_argument_stays_depth_one:
  // swapping the literal for a call argument must fire at the same limit.
  // (_assertFiresAtLimit at limit 2 registers limit 1.)
  void test_receiver_with_argument_twin_fires_when_argument_nests() async {
    final source = '''
class Delta {
  Delta step(int x) => x > 0 ? Delta() : Delta();
  Delta go() => Delta();
}

int sink(int x) => x;

void host() {
  Delta().step(sink(1)).go();
}
''';
    await _assertFiresAtLimit(source, 'host', 2);
  }

  // ---------------------------------------------------------------------
  // Named arguments and spreads: the wrappers add no depth of their own,
  // but calls inside them nest like positional arguments (see FINDINGS).
  // ---------------------------------------------------------------------

  void test_named_argument_list_is_transparent_clean() async {
    // FINDING: the previous comment claimed a call inside a named argument
    // sits at the enclosing call's depth (outer g = 1, inner g = 2, E = 2);
    // the implementation visits every argument expression — named included —
    // at the enclosing call's depth, so a call there records +1 exactly like
    // a positional argument: observed "host has a call nesting depth of 3,
    // exceeding the limit of 2". The named-argument list is transparent as a
    // WRAPPER (adds no level of its own), but calls inside it still nest.
    // Re-pinned at E = 3. Name kept.
    await _assertCleanAtLimit('''
int g(int x) => x;

int f(int x, {required int named}) => x + named;

void host() {
  f(1, named: g(g(1)));
}
''', 3);
  }

  void test_named_argument_list_is_transparent_fires() async {
    // FINDING: as test_named_argument_list_is_transparent_clean — the
    // named-argument wrapper adds no level of its own, but the calls inside
    // it nest like positional arguments: observed depth 3. Re-pinned at
    // E = 3. Name kept.
    await _assertFiresAtLimit(
      '''
int g(int x) => x;

int f(int x, {required int named}) => x + named;

void host() {
  f(1, named: g(g(1)));
}
''',
      'host',
      3,
    );
  }

  void test_spread_is_transparent_clean() async {
    // FINDING: two corrections. (1) A spread element does not parse in a
    // plain call argument list in this SDK — the original `f(...g(h(1)))`
    // fixture was a parse error (missing_identifier on `...`); spreads only
    // appear inside collection literals, so the fixture now nests the spread
    // in a list-literal argument: `f([...g(h(1))])` with `f(List<int>)`.
    // (2) The original comment claimed the spread puts g at depth 1 and h at
    // depth 2; the implementation visits a spread's argument expression at
    // the surrounding argument depth, so g records 2 and h records 3 —
    // observed depth 3, re-pinned at E = 3. The wrappers (list literal,
    // spread) add no depth of their own. Name kept.
    await _assertCleanAtLimit('''
Iterable<int> g(int x) => [x, x];

int h(int x) => x;

int f(List<int> xs) => xs.length;

void host() {
  f([...g(h(1))]);
}
''', 3);
  }

  void test_spread_is_transparent_fires() async {
    // FINDING: as test_spread_is_transparent_clean — `f(...g(h(1)))` does
    // not parse (a spread needs a collection literal), so the fixture is
    // restructured to `f([...g(h(1))])`; observed depth 3. Re-pinned at
    // E = 3. Name kept.
    await _assertFiresAtLimit(
      '''
Iterable<int> g(int x) => [x, x];

int h(int x) => x;

int f(List<int> xs) => xs.length;

void host() {
  f([...g(h(1))]);
}
''',
      'host',
      3,
    );
  }

  // ---------------------------------------------------------------------
  // Call-like nodes: generics, constructors, FEIs, cascades, super.
  // ---------------------------------------------------------------------

  void test_generic_instantiation_nests_normally_clean() async {
    // sink<int>(sink(1)): an explicit type argument does not change the
    // measurement — the inner call still nests one argument list deep.
    await _assertCleanAtLimit('''
T sink<T>(T x) => x;

void host() {
  sink<int>(sink(1));
}
''', 2);
  }

  void test_generic_instantiation_nests_normally_fires() async {
    // sink<int>(sink(1)): an explicit type argument does not change the
    // measurement — the inner call still nests one argument list deep.
    await _assertFiresAtLimit(
      '''
T sink<T>(T x) => x;

void host() {
  sink<int>(sink(1));
}
''',
      'host',
      2,
    );
  }

  void test_constructor_arguments_nest_clean() async {
    // Box(Box(1)): the inner construction is an argument of the outer
    // one -> depth 2. The field is Object? so both arguments type-check.
    await _assertCleanAtLimit('''
class Box {
  Box(this.value);
  final Object? value;
}

void host() {
  Box(Box(1));
}
''', 2);
  }

  void test_constructor_arguments_nest_fires() async {
    // Box(Box(1)): the inner construction is an argument of the outer
    // one -> depth 2. The field is Object? so both arguments type-check.
    await _assertFiresAtLimit(
      '''
class Box {
  Box(this.value);
  final Object? value;
}

void host() {
  Box(Box(1));
}
''',
      'host',
      2,
    );
  }

  void test_function_expression_invocation_nests_clean() async {
    // (f)(gamma(1)): the FEI's argument holds another call -> depth 2.
    await _assertCleanAtLimit('''
int gamma(int x) => x;

void host() {
  var f = gamma;
  (f)(gamma(1));
}
''', 2);
  }

  void test_function_expression_invocation_nests_fires() async {
    // (f)(gamma(1)): the FEI's argument holds another call -> depth 2.
    await _assertFiresAtLimit(
      '''
int gamma(int x) => x;

void host() {
  var f = gamma;
  (f)(gamma(1));
}
''',
      'host',
      2,
    );
  }

  void test_cascade_chain_is_depth_one_clean() async {
    // Beta()..a(sink(1))..b(): the cascade receivers stay flat, so a and
    // b are depth 1; only sink inside a's argument list reaches depth 2.
    await _assertCleanAtLimit('''
class Beta {
  Beta a(int x) => x > 0 ? Beta() : Beta();
  Beta b() => Beta();
}

int sink(int x) => x;

void host() {
  Beta()..a(sink(1))..b();
}
''', 2);
  }

  void test_cascade_chain_is_depth_one_fires() async {
    // Beta()..a(sink(1))..b(): the cascade receivers stay flat, so a and
    // b are depth 1; only sink inside a's argument list reaches depth 2.
    await _assertFiresAtLimit(
      '''
class Beta {
  Beta a(int x) => x > 0 ? Beta() : Beta();
  Beta b() => Beta();
}

int sink(int x) => x;

void host() {
  Beta()..a(sink(1))..b();
}
''',
      'host',
      2,
    );
  }

  void test_super_initializer_arguments_are_not_measured_clean() async {
    // super(sink(sink(sink(1)))) lives in the initializer list, which is
    // never measured; Sub.run's body holds sink(sink(2)) at depth 2, so
    // the pin fires on run alone. Were initializer lists measured, the
    // clean side at limit 2 would fire instead (3 > 2).
    await _assertCleanAtLimit('''
class Base {
  Base(this.x);
  final int x;
}

class Sub extends Base {
  Sub() : super(sink(sink(sink(1))));

  void run() {
    sink(sink(2));
  }
}

int sink(int x) => x;
''', 2);
  }

  void test_super_initializer_arguments_are_not_measured_fires() async {
    // super(sink(sink(sink(1)))) lives in the initializer list, which is
    // never measured; Sub.run's body holds sink(sink(2)) at depth 2, so
    // the pin fires on run alone. Were initializer lists measured, the
    // clean side at limit 2 would fire instead (3 > 2).
    await _assertFiresAtLimit(
      '''
class Base {
  Base(this.x);
  final int x;
}

class Sub extends Base {
  Sub() : super(sink(sink(sink(1))));

  void run() {
    sink(sink(2));
  }
}

int sink(int x) => x;
''',
      'run',
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Scoping.
  // ---------------------------------------------------------------------

  void test_nested_named_functions_are_measured_independently_clean() async {
    // Outer holds only the `inner();` call -> depth 1, clean at limit 2.
    // Inner: sink(sink(1)) -> depth 2 -> fires at limit 1 on inner only.
    await _assertCleanAtLimit('''
void outer() {
  void inner() {
    sink(sink(1));
  }
  inner();
}

int sink(int x) => x;
''', 2);
  }

  void test_nested_named_functions_are_measured_independently_fires() async {
    // Outer holds only the `inner();` call -> depth 1, clean at limit 2.
    // Inner: sink(sink(1)) -> depth 2 -> fires at limit 1 on inner only.
    await _assertFiresAtLimit(
      '''
void outer() {
  void inner() {
    sink(sink(1));
  }
  inner();
}

int sink(int x) => x;
''',
      'inner',
      2,
    );
  }

  void test_standalone_closure_is_measured_on_itself_clean() async {
    final closure = '''() {
  sink(sink(1));
}''';
    await _assertCleanAtLimit('''
final deep = $closure;

int sink(int x) => x;
''', 2);
  }

  void test_standalone_closure_is_measured_on_itself_fires() async {
    final closure = '''() {
  sink(sink(1));
}''';
    await _assertFiresAtLimit(
      '''
final deep = $closure;

int sink(int x) => x;
''',
      closure,
      2,
    );
  }

  void test_closure_inside_named_function_folds_into_host_clean() async {
    // The closure folds into host's depth (2 > 1 at the firing side):
    // exactly one lint, at the declaration name.
    await _assertCleanAtLimit('''
void host() {
  final f = () {
    sink(sink(1));
  };
}

int sink(int x) => x;
''', 2);
  }

  void test_closure_inside_named_function_folds_into_host_fires() async {
    // The closure folds into host's depth (2 > 1 at the firing side):
    // exactly one lint, at the declaration name.
    await _assertFiresAtLimit(
      '''
void host() {
  final f = () {
    sink(sink(1));
  };
}

int sink(int x) => x;
''',
      'host',
      2,
    );
  }
}
