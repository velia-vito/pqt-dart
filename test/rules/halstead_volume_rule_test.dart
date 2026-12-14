import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/halstead_volume_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(HalsteadVolumeRuleTest);
  });
}

/// Builds a config that sets only the halstead-volume limit.
PqtConfig halsteadConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  halstead_volume:
    limit: $limit
''');

/// Builds a config that disables the halstead-volume gate.
PqtConfig halsteadConfigDisabled() => PqtConfig.parseYaml('''
gates:
  halstead_volume:
    enabled: false
''');

@reflectiveTest
class HalsteadVolumeRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = HalsteadVolumeRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(HalsteadVolumeRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(HalsteadVolumeRule(halsteadConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Hand-computed boundary pair.
  //
  //   int add(int a, int b) { return a + b; }
  //
  // Tokens (comments excluded, none here): int, add, (, int, a, ',', int,
  // b, ), '{', return, a, +, b, ';', '}' -> N = 16.
  // Operands (identifiers + literals): add, a, b, a, b -> N2 = 5,
  // distinct {add, a, b} = 3. Operators: the other 11 tokens, distinct
  // {int, '(', ',', ')', '{', return, +, ';', '}'} = 9. n = 3 + 9 = 12.
  // V = N * log2(n) = 16 * log2(12) ~= 57.36.
  // ---------------------------------------------------------------------

  void test_sixteen_tokens_twelve_distinct_violates_at_limit_57() async {
    _useLimit(57);
    final source = '''
int add(int a, int b) {
  return a + b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('add'), 'add'.length),
    ]);
  }

  void test_same_function_is_clean_at_limit_58() async {
    _useLimit(58);
    await assertNoDiagnostics('''
int add(int a, int b) {
  return a + b;
}
''');
  }

  // ---------------------------------------------------------------------
  // Fix-forward regression: documented declarations must measure the SAME
  // volume as undocumented ones. On analyzer 14.7.0 a declaration's
  // beginToken IS the doc-comment token and its `next` is null, so the
  // walk must start at firstTokenAfterCommentAndMetadata instead.
  // ---------------------------------------------------------------------

  void test_documented_function_measures_same_volume() async {
    _useLimit(57);
    final source = '''
/// Adds two numbers.
///
/// - [a] and [b] are the operands.
int add(int a, int b) {
  return a + b;
}
''';
    // Doc-comment tokens are excluded: identical volume to the
    // undocumented fixture (N=16, n=12, V ~= 57.36 > 57).
    await assertDiagnostics(source, [
      lint(source.indexOf('add(int'), 'add'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // An empty body still has a signature; distinct tokens n >= 1 always
  // (guard against log2(0)).
  //
  //   void noop() {}
  //
  // Tokens: void, noop, (, ), '{', '}' -> N = 6, all distinct -> n = 6.
  // V = 6 * log2(6) ~= 15.51.
  // ---------------------------------------------------------------------

  void test_empty_body_violates_at_limit_15() async {
    _useLimit(15);
    final source = '''
void noop() {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('noop'), 'noop'.length),
    ]);
  }

  void test_empty_body_is_clean_at_limit_16() async {
    _useLimit(16);
    await assertNoDiagnostics('''
void noop() {}
''');
  }

  // ---------------------------------------------------------------------
  // Comments (line, block, doc) are excluded from the token stream —
  // otherwise the volume would jump well past the limit.
  // ---------------------------------------------------------------------

  void test_comments_are_excluded() async {
    _useLimit(30);
    // Excluding comments: int, noop, (, ), '{', return, 1, ';', '}'
    // -> N = 9, distinct: {noop, 1} + {int, '(', ')', '{', return, ';',
    // '}'} = 2 + 7 = 9. V = 9 * log2(9) ~= 28.53 <= 30.
    await assertNoDiagnostics('''
int noop() {
  // a plain line comment with several words
  /* a block comment */
  /// a doc comment
  return 1;
}
''');
  }

  // ---------------------------------------------------------------------
  // Scoping: nested named functions are measured on their own; their
  // tokens stay out of the enclosing function's stream.
  //
  // Outer: void, outerFn, (, ), '{', innerFn, (, ), ';', '}' -> N = 10;
  // operands {outerFn, innerFn} = 2; operators {void, '(', ')', '{',
  // ';', '}'} = 6; n = 8; V = 10 * 3 = 30 <= 95.
  // Inner: 56 tokens, 12 distinct operands, 8 distinct operators
  // (n = 20); V = 56 * log2(20) ~= 242.03 > 95.
  // ---------------------------------------------------------------------

  void test_nested_named_functions_are_measured_independently() async {
    _useLimit(95);
    final source = '''
void outerFn() {
  void innerFn() {
    int a = 1;
    int b = 2;
    int c = 3;
    int d = 4;
    int e = 5;
    sink(a);
    sink(b);
    sink(c);
    sink(d);
    sink(e);
  }
  innerFn();
}

void sink(int x) {}
''';
    // Only the inner function violates; the outer one stays clean.
    await assertDiagnostics(source, [
      lint(source.indexOf('innerFn'), 'innerFn'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Where the rule reports + config toggle.
  // ---------------------------------------------------------------------

  void test_methods_and_constructors_are_measured() async {
    _useLimit(25);
    // Constructor: Epsilon, (, ), '{', sink, (, 1, ), ';', '}' -> N = 10,
    // distinct {Epsilon, sink, 1} + {'(', ')', '{', ';', '}'} = 8, V = 30.
    // Method: 10 tokens, distinct {zeta, sink, 2} + {void, '(', ')', '{',
    // ';', '}'} = 9, V ~= 31.70. Both exceed 25.
    // Top-level sink: void, sink, (, int, x, ), '{', '}' -> N = 8,
    // distinct {sink, x} + {void, '(', int, ')', '{', '}'} = 8,
    // V = 8 * 3 = 24 <= 25 (stays clean).
    final source = '''
class Epsilon {
  Epsilon() {
    sink(1);
  }

  void zeta() {
    sink(2);
  }
}

void sink(int x) {}
''';
    // The unnamed constructor reports at its name — which is the class
    // name — so search for 'Epsilon()' to avoid matching 'class Epsilon'.
    await assertDiagnostics(source, [
      lint(source.indexOf('Epsilon()'), 'Epsilon'.length),
      lint(source.indexOf('zeta'), 'zeta'.length),
    ]);
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(HalsteadVolumeRule(halsteadConfigDisabled()));
    final source = '''
void eta() {
  sink(0);
  sink(1);
  sink(2);
  sink(3);
}

void sink(int x) {}
''';
    await assertNoDiagnostics(source);
  }

  // ---------------------------------------------------------------------
  // Standalone function expressions (red-team finding: a closure in a
  // variable used to escape measurement entirely).
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    _useLimit(3);
    final closure = '() => 1 + 2';
    final source = 'final handler = $closure;\n';
    // 6 tokens, all distinct: V = 6 * log2(6) ~= 15.51 > 3.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_nested_standalone_closures_report_outer_only() async {
    _useLimit(3);
    final outer = '''() {
  final inner = () => 1 + 2;
}''';
    final source = 'final outer = $outer;\n';
    // Only the outermost standalone closure is measured (the inner one
    // folds into it): exactly one lint, at the outer expression.
    await assertDiagnostics(source, [
      lint(source.indexOf(outer), outer.length),
    ]);
  }
}
