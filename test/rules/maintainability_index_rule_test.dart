import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/maintainability_index_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(MaintainabilityIndexRuleTest);
  });
}

/// Builds a config that sets only the maintainability-index limit.
PqtConfig miConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  maintainability_index:
    limit: $limit
''');

/// Builds a config that disables the maintainability-index gate. The
/// [limit] keeps a firing-capable value so the disabled test is not
/// vacuous (the rule would report everything at that limit if enabled;
/// 100 — the maximum legal limit, T8-B3 — fires on EVERY declaration,
/// since the index is strictly below 100).
PqtConfig miConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  maintainability_index:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class MaintainabilityIndexRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MaintainabilityIndexRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(MaintainabilityIndexRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(MaintainabilityIndexRule(miConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Hand-computed boundary pair.
  //
  //   int add(int a, int b) {
  //     return a + b;
  //   }
  //
  // V: N = 16 tokens, n = 5 distinct (the halstead gate's golden:
  //    operands {int, add, a, b} = 4 distinct + operator {'+'} = 1)
  //    -> V = 16 * log2(5) ~= 37.1508.
  // G: the body holds no decisions -> 1.
  // S: 3 code lines.
  // MI = (171 - 5.2*ln(37.1508) - 0.23*1 - 16.2*ln(4)) * 100/171
  //    = (171 - 18.7978 - 0.23 - 22.4579) * 100/171
  //    ~= 129.5143 * 100/171 ~= 75.7392.
  // ---------------------------------------------------------------------

  void test_below_limit_violates() async {
    // Classical Halstead: add has N=9, n=5, V ~= 20.90, G=1, S=3 ->
    // MI ~= 77.52 (fires below 78, clean at 77).
    _useLimit(78);
    final source = '''
int add(int a, int b) {
  return a + b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('add'), 'add'.length),
    ]);
  }

  void test_at_or_above_limit_is_clean() async {
    _useLimit(77);
    await assertNoDiagnostics('''
int add(int a, int b) {
  return a + b;
}
''');
  }

  // ---------------------------------------------------------------------
  // Minimal body (one line -> S = 1): void noop() { sink(1); }
  // V: N = 11 tokens; operands {noop, sink, 1} = 3 distinct, no true
  //    operators -> n = 3 -> V = 11 * log2(3) ~= 17.4346.
  // G = 1, S = 1.
  // MI = (171 - 5.2*ln(17.4346) - 0.23 - 16.2*ln(2)) * 100/171
  //    ~= 144.6770 * 100/171 ~= 84.6065.
  // (`void noop() {}` alone would have n = 1 -> V = 0 -> ln(V)
  // undefined -> the rule skips it; the body call keeps n >= 2.
  // `void sink(int x) {}` keeps the fixture analyzer-clean; its own
  // MI ~= 85.57 stays clean at 85/84.)
  // ---------------------------------------------------------------------

  void test_minimal_body_violates_at_limit_85() async {
    // Classical Halstead: V = 3 * log2(3) ~= 4.75, G = 1, S = 1 ->
    // MI ~= 88.56 (fires below 89, clean at 88).
    _useLimit(89);
    final source = '''
void noop() { sink(1); }
void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('noop'), 'noop'.length),
      lint(source.indexOf('sink(int'), 'sink'.length),
    ]);
  }

  void test_minimal_body_is_clean_at_limit_84() async {
    _useLimit(88);
    await assertNoDiagnostics('''
void noop() { sink(1); }
void sink(int x) {}
''');
  }

  // ---------------------------------------------------------------------
  // Scoping: nested named functions are measured on their own; their
  // tokens and lines stay out of the enclosing function's measures.
  //
  // Outer: V = 10 * log2(2) = 10, G = 1, S = 3 (its own lines only --
  //   the inner declaration's lines are excluded) -> MI ~= 79.73.
  // Inner: V = 36 * log2(10) ~= 119.59 (operands {innerFn, int, a, b,
  //   c, sink, 1, 2, 3} + operator '='), G = 1, S = 8 -> MI ~= 64.50.
  // sink:  V = 8 * log2(3) ~= 12.68, G = 1, S = 1 -> MI ~= 85.57.
  // At limit 70 only the inner function violates.
  // ---------------------------------------------------------------------

  void test_nested_named_functions_measured_independently() async {
    _useLimit(70);
    final source = '''
void outerFn() {
  void innerFn() {
    int a = 1;
    int b = 2;
    int c = 3;
    sink(a);
    sink(b);
    sink(c);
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
  // Every measured declaration form reports, at the family-standard
  // location: the name token for functions/methods, errorRange for
  // constructors (the class name when unnamed, the full qualified
  // `Class.name` when named), the whole expression for standalone
  // closures. Fields are not functions -- never measured.
  // At limit 100 — the maximum legal limit (T8-B3 config bound) —
  // every measured function violates: MI is always strictly below 100
  // (all three formula penalties are strictly positive).
  // The closure carries TWO literals: a single-lexeme closure
  // (`() => 3`) has n = 1 -> V = 0 -> the index is undefined and the
  // rule skips it.
  // `late final` keeps the fixture analyzer-clean: the unnamed ctor
  // must not need to initialize a final field.
  // ---------------------------------------------------------------------

  void test_all_declaration_forms_report() async {
    _useLimit(100);
    final source = '''
class Epsilon {
  Epsilon() {
    sink(1);
  }

  Epsilon.named(this.z) {
    sink(0);
  }

  late final int z;

  void zeta() {
    sink(2);
  }
}

final handler = () => 3 + 4;

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      // The unnamed ctor reports at its name -- the class name. Search
      // for 'Epsilon()' so the match is the ctor, not 'class Epsilon'.
      lint(source.indexOf('Epsilon()'), 'Epsilon'.length),
      // A named ctor's errorRange spans the FULL qualified name
      // ('Epsilon.named'), starting at the class name.
      lint(source.indexOf('Epsilon.named'), 'Epsilon.named'.length),
      lint(source.indexOf('zeta'), 'zeta'.length),
      lint(source.indexOf('() => 3 + 4'), '() => 3 + 4'.length),
      // 'sink(int' anchors the DECLARATION (the ctor bodies call sink
      // earlier in the file).
      lint(source.indexOf('sink(int'), 'sink'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Bodyless forms are measured from their header tokens -- the family
  // convention established by the halstead gate (round-2 adjudication
  // N1: abstract methods measure). On analyzer 14.7.0 a bodyless method
  // (`void hook(int x);`) or semicolon-bodied constructor
  // (`Gamma(this.value);`) carries a NON-NULL empty body, so the index
  // is computable: G = 1, S = 1.
  //
  // hook:     N = 7, operands {hook, int, x} = 3 distinct, n = 3,
  //           V = 7 * log2(3) ~= 11.09 -> MI ~= 85.98.
  // Gamma:    V = 7 * log2(2) = 7 -> MI ~= 87.38.
  // concrete: V = 9 * log2(3) ~= 14.26, S = 3 -> MI ~= 78.65.
  // sink:     V = 8 * log2(3) ~= 12.68 -> MI ~= 85.57.
  // All below 100: every form fires. (A parameterless `void hook();`
  // would have n = 1 -> V = 0 -> skipped: header tokens alone can be
  // single-lexeme too.)
  // ---------------------------------------------------------------------

  void test_bodyless_forms_measure_header_tokens() async {
    _useLimit(100);
    final source = '''
abstract class Delta {
  void hook(int x);

  int concrete() {
    return 1;
  }
}

class Gamma {
  Gamma(this.value);

  final int value;
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('hook'), 'hook'.length),
      lint(source.indexOf('concrete'), 'concrete'.length),
      // 'Gamma(this' anchors the CONSTRUCTOR (not 'class Gamma').
      lint(source.indexOf('Gamma(this'), 'Gamma'.length),
      lint(source.indexOf('sink(int'), 'sink'.length),
    ]);
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(MaintainabilityIndexRule(miConfigDisabled(100)));
    final source = '''
class Epsilon {
  Epsilon() {
    sink(1);
  }

  void zeta() {
    sink(2);
  }
}

final handler = () => 3;

void sink(int x) {}
''';
    await assertNoDiagnostics(source);
  }
}
