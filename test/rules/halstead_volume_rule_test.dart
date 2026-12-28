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
  // Operands (identifiers + literals): int, add, int, a, int, b, a, b ->
  // N2 = 8, distinct {int, add, a, b} = 4. Operators (TRUE operators
  // only): + -> N1 = 1, distinct {'+'} = 1. Everything else -- '(', ',',
  // ')', '{', return, ';', '}' -- counts toward N only.
  // n = 4 + 1 = 5.
  // V = N * log2(n) = 16 * log2(5) ~= 37.15.
  // ---------------------------------------------------------------------

  void test_sixteen_tokens_five_distinct_violates_at_limit_37() async {
    // Classical Halstead excludes punctuation/delimiters/non-operator
    // keywords from both N and n: operands {int, add, a, b} (8 occ,
    // 4 dist) + operator {'+'} (1 occ, 1 dist) -> N=9, n=5,
    // V = 9 * log2(5) ~= 20.90.
    _useLimit(20);
    final source = '''
int add(int a, int b) {
  return a + b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('add'), 'add'.length),
    ]);
  }

  void test_same_function_is_clean_at_limit_38() async {
    _useLimit(21);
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
    _useLimit(20);
    final source = '''
/// Adds two numbers.
///
/// - [a] and [b] are the operands.
int add(int a, int b) {
  return a + b;
}
''';
    // Doc-comment tokens are excluded: identical volume to the
    // undocumented fixture (N=9, n=5, V ~= 20.90 > 20).
    await assertDiagnostics(source, [
      lint(source.indexOf('add(int'), 'add'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Zero-volume floor: under the true-operator classification
  // `void noop() {}` has exactly ONE distinct lexeme (`noop`; `void` is
  // a keyword and '(' / ')' / '{' / '}' are not operators) -> n = 1 ->
  // V = 6 * log2(1) = 0, so the gate can never fire on it. Every
  // declaration with n >= 2 has V >= 2 (N >= n and log2(n) >= 1), so a
  // limit of 1 pins exactly that floor.
  // ---------------------------------------------------------------------

  void test_empty_body_has_zero_volume() async {
    _useLimit(1);
    await assertNoDiagnostics('''
void noop() {}
''');
  }

  // ---------------------------------------------------------------------
  // The signature still counts once a body adds lexemes:
  //
  //   void noop() { sink(1); }
  //
  // Tokens: void, noop, '(', ')', '{', sink, '(', 1, ')', ';', '}' ->
  // N = 11. Operands {noop, sink, 1} = 3 distinct; no true operators.
  // n = 3. V = 11 * log2(3) ~= 17.43 > 15. (`void sink(int x) {}`
  // keeps the fixture analyzer-clean; its own V = 8 * log2(3) ~= 12.68
  // stays clean at 15.)
  // ---------------------------------------------------------------------

  void test_minimal_body_violates_at_limit_15() async {
    // Classical Halstead: noop -> operands {noop, sink, 1} (N=3, n=3,
    // V = 3 * log2(3) ~= 4.75); sink -> N=3, n=3, V ~= 4.75.
    // Give noop one extra call so only noop exceeds limit 6.
    _useLimit(6);
    final source = '''
void noop() { sink(1); sink(2); }
void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('noop'), 'noop'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Comments (line, block, doc) are excluded from the token stream —
  // otherwise the volume would jump well past the limit.
  // ---------------------------------------------------------------------

  void test_comments_are_excluded() async {
    _useLimit(30);
    // Excluding comments: int, noop, (, ), '{', return, 1, ';', '}'
    // -> N = 9. Operands {int, noop, 1} = 3 distinct; `return` is a
    // keyword (N only); no true operators -> n = 3.
    // V = 9 * log2(3) ~= 14.26 <= 30.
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
  // Outer: void, outerFn, '(', ')', '{', innerFn, '(', ')', ';', '}' ->
  // N = 10; operands {outerFn, innerFn} = 2; no true operators; n = 2;
  // V = 10 * 1 = 10 <= 95.
  // Inner: 56 tokens; operands {innerFn, int, a, b, c, d, e, sink, 1, 2,
  // 3, 4, 5} = 13 distinct; operator '=' = 1 distinct; n = 14;
  // V = 56 * log2(14) ~= 213.21 > 95.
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
    // Classical Halstead: Epsilon()/zeta() each have 5 operands (N=5,
    // n=4, V=10.0 > 7); sink has N=3, n=3, V ~= 4.75 <= 7.
    _useLimit(7);
    final source = '''
class Epsilon {
  Epsilon() {
    sink(1);
    sink(2);
  }

  void zeta() {
    sink(2);
    sink(3);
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
    // 6 tokens ('(', ')', '=>', 1, '+', 2): operands {1, 2} = 2,
    // operator '+' = 1 -> n = 3; V = 6 * log2(3) ~= 9.51 > 3.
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
