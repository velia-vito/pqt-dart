import 'package:pqt_dart/src/rules/call_nesting_rule.dart';

import 'rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCallNestingTest);
  });
}

@reflectiveTest
class DifferentialCallNestingTest extends PqtRuleTest {
  DifferentialCallNestingTest() : super('call_nesting', CallNestingRule.new);

  void test_four_deep_calls_are_clean_at_pure_default() async {
    await assertNoDiagnostics('''
void alpha() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''');
  }

  void test_five_deep_calls_violate_at_pure_default() async {
    await assertFires('''
void alpha() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''', 'alpha');
  }

  // ---------------------------------------------------------------------
  // Depth pins at explicit limits: nested calls 2/3/4/5.
  // ---------------------------------------------------------------------

  static const _depthTwoBoundary = '''
void host() {
  sink(sink(1));
}

int sink(int x) => x;
''';

  void test_depth_two_boundary_clean() => assertAtMost(2, _depthTwoBoundary);

  void test_depth_two_boundary_fires() =>
      assertAtLeast(2, _depthTwoBoundary, 'host');

  static const _depthThreeBoundary = '''
void host() {
  sink(sink(sink(1)));
}

int sink(int x) => x;
''';

  void test_depth_three_boundary_clean() =>
      assertAtMost(3, _depthThreeBoundary);

  void test_depth_three_boundary_fires() =>
      assertAtLeast(3, _depthThreeBoundary, 'host');

  static const _depthFourBoundary = '''
void host() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''';

  void test_depth_four_boundary_clean() => assertAtMost(4, _depthFourBoundary);

  void test_depth_four_boundary_fires() =>
      assertAtLeast(4, _depthFourBoundary, 'host');

  static const _depthFiveBoundary = '''
void host() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''';

  void test_depth_five_boundary_clean() => assertAtMost(5, _depthFiveBoundary);

  void test_depth_five_boundary_fires() =>
      assertAtLeast(5, _depthFiveBoundary, 'host');

  // f(g(H().m(k(1)))): f = 1, g = 2, H().m = 3 (receiver H() stays
  // flat), k = 4 (m's argument list adds). H.m's arrow body holds no
  // call, so only host fires at limit 3.
  static const _mixedCallKindsNestAtMatchingDepth = '''
class H {
  int m(int x) => x;
}

int k(int x) => x;

int g(int x) => x;

int f(int x) => x;

void host() {
  f(g(H().m(k(1))));
}
''';

  void test_mixed_call_kinds_nest_at_matching_depth_clean() =>
      assertAtMost(4, _mixedCallKindsNestAtMatchingDepth);

  void test_mixed_call_kinds_nest_at_matching_depth_fires() =>
      assertAtLeast(4, _mixedCallKindsNestAtMatchingDepth, 'host');

  // ---------------------------------------------------------------------
  // Receivers stay flat: fluent chains and receivers-with-arguments.
  // ---------------------------------------------------------------------

  void test_fluent_chain_is_depth_one() async {
    // Beta().step().go(): three linked calls, but no argument nesting.
    // The Beta methods' arrow bodies each hold one construction (depth 1),
    // so everything stays exactly at the limit.
    await assertAtMost(1, '''
class Beta {
  Beta step() => Beta();
  Beta go() => Beta();
}

void host() {
  Beta().step().go();
}
''');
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
    await assertAtLeast(2, source, 'host');
  }

  void test_receiver_with_argument_stays_depth_one() async {
    // Delta().step(1).go(): the literal argument holds no call, so the
    // chain stays at depth 1 even though step takes an argument.
    await assertAtMost(1, '''
class Delta {
  Delta step(int x) => x > 0 ? Delta() : Delta();
  Delta go() => Delta();
}

void host() {
  Delta().step(1).go();
}
''');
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
    await assertAtLeast(2, source, 'host');
  }

  // ---------------------------------------------------------------------
  // Named arguments and spreads: the wrappers add no depth of their own,
  // but calls inside them nest like positional arguments (see FINDINGS).
  // ---------------------------------------------------------------------

  // FINDING: the previous comment claimed a call inside a named argument
  // sits at the enclosing call's depth (outer g = 1, inner g = 2, E = 2);
  // the implementation visits every argument expression — named included —
  // at the enclosing call's depth, so a call there records +1 exactly like
  // a positional argument: observed "host has a call nesting depth of 3,
  // exceeding the limit of 2". The named-argument list is transparent as a
  // WRAPPER (adds no level of its own), but calls inside it still nest.
  // Re-pinned at E = 3. Name kept.
  static const _namedArgumentListIsTransparent = '''
int g(int x) => x;

int f(int x, {required int named}) => x + named;

void host() {
  f(1, named: g(g(1)));
}
''';

  void test_named_argument_list_is_transparent_clean() =>
      assertAtMost(3, _namedArgumentListIsTransparent);

  void test_named_argument_list_is_transparent_fires() =>
      assertAtLeast(3, _namedArgumentListIsTransparent, 'host');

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
  static const _spreadIsTransparent = '''
Iterable<int> g(int x) => [x, x];

int h(int x) => x;

int f(List<int> xs) => xs.length;

void host() {
  f([...g(h(1))]);
}
''';

  void test_spread_is_transparent_clean() =>
      assertAtMost(3, _spreadIsTransparent);

  void test_spread_is_transparent_fires() =>
      assertAtLeast(3, _spreadIsTransparent, 'host');

  // ---------------------------------------------------------------------
  // Call-like nodes: generics, constructors, FEIs, cascades, super.
  // ---------------------------------------------------------------------

  // sink<int>(sink(1)): an explicit type argument does not change the
  // measurement — the inner call still nests one argument list deep.
  static const _genericInstantiationNestsNormally = '''
T sink<T>(T x) => x;

void host() {
  sink<int>(sink(1));
}
''';

  void test_generic_instantiation_nests_normally_clean() =>
      assertAtMost(2, _genericInstantiationNestsNormally);

  void test_generic_instantiation_nests_normally_fires() =>
      assertAtLeast(2, _genericInstantiationNestsNormally, 'host');

  // Box(Box(1)): the inner construction is an argument of the outer
  // one -> depth 2. The field is Object? so both arguments type-check.
  static const _constructorArgumentsNest = '''
class Box {
  Box(this.value);
  final Object? value;
}

void host() {
  Box(Box(1));
}
''';

  void test_constructor_arguments_nest_clean() =>
      assertAtMost(2, _constructorArgumentsNest);

  void test_constructor_arguments_nest_fires() =>
      assertAtLeast(2, _constructorArgumentsNest, 'host');

  // (f)(gamma(1)): the FEI's argument holds another call -> depth 2.
  static const _functionExpressionInvocationNests = '''
int gamma(int x) => x;

void host() {
  var f = gamma;
  (f)(gamma(1));
}
''';

  void test_function_expression_invocation_nests_clean() =>
      assertAtMost(2, _functionExpressionInvocationNests);

  void test_function_expression_invocation_nests_fires() =>
      assertAtLeast(2, _functionExpressionInvocationNests, 'host');

  // Beta()..a(sink(1))..b(): the cascade receivers stay flat, so a and
  // b are depth 1; only sink inside a's argument list reaches depth 2.
  static const _cascadeChainIsDepthOne = '''
class Beta {
  Beta a(int x) => x > 0 ? Beta() : Beta();
  Beta b() => Beta();
}

int sink(int x) => x;

void host() {
  Beta()..a(sink(1))..b();
}
''';

  void test_cascade_chain_is_depth_one_clean() =>
      assertAtMost(2, _cascadeChainIsDepthOne);

  void test_cascade_chain_is_depth_one_fires() =>
      assertAtLeast(2, _cascadeChainIsDepthOne, 'host');

  // super(sink(sink(sink(1)))) lives in the initializer list, which is
  // never measured; Sub.run's body holds sink(sink(2)) at depth 2, so
  // the pin fires on run alone. Were initializer lists measured, the
  // clean side at limit 2 would fire instead (3 > 2).
  static const _superInitializerArgumentsAreNotMeasured = '''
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
''';

  void test_super_initializer_arguments_are_not_measured_clean() =>
      assertAtMost(2, _superInitializerArgumentsAreNotMeasured);

  void test_super_initializer_arguments_are_not_measured_fires() =>
      assertAtLeast(2, _superInitializerArgumentsAreNotMeasured, 'run');

  // ---------------------------------------------------------------------
  // Scoping.
  // ---------------------------------------------------------------------

  // Outer holds only the `inner();` call -> depth 1, clean at limit 2.
  // Inner: sink(sink(1)) -> depth 2 -> fires at limit 1 on inner only.
  static const _nestedNamedFunctionsAreMeasuredIndependently = '''
void outer() {
  void inner() {
    sink(sink(1));
  }
  inner();
}

int sink(int x) => x;
''';

  void test_nested_named_functions_are_measured_independently_clean() =>
      assertAtMost(2, _nestedNamedFunctionsAreMeasuredIndependently);

  void test_nested_named_functions_are_measured_independently_fires() =>
      assertAtLeast(2, _nestedNamedFunctionsAreMeasuredIndependently, 'inner');

  void test_standalone_closure_is_measured_on_itself_clean() async {
    final closure = '''() {
  sink(sink(1));
}''';
    await assertAtMost(2, '''
final deep = $closure;

int sink(int x) => x;
''');
  }

  void test_standalone_closure_is_measured_on_itself_fires() async {
    final closure = '''() {
  sink(sink(1));
}''';
    await assertAtLeast(2, '''
final deep = $closure;

int sink(int x) => x;
''', closure);
  }

  // The closure folds into host's depth (2 > 1 at the firing side):
  // exactly one lint, at the declaration name.
  static const _closureInsideNamedFunctionFoldsIntoHost = '''
void host() {
  final f = () {
    sink(sink(1));
  };
}

int sink(int x) => x;
''';

  void test_closure_inside_named_function_folds_into_host_clean() =>
      assertAtMost(2, _closureInsideNamedFunctionFoldsIntoHost);

  void test_closure_inside_named_function_folds_into_host_fires() =>
      assertAtLeast(2, _closureInsideNamedFunctionFoldsIntoHost, 'host');
}
