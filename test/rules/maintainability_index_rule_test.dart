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
/// vacuous (the rule would report everything at that limit if enabled).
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
  // V: N = 16 tokens, n = 12 distinct (the halstead gate's golden:
  //    operands {add, a, b} = 3 distinct + operators 9 distinct)
  //    -> V = 16 * log2(12) ~= 57.3594.
  // G: the body holds no decisions -> 1.
  // S: 3 code lines.
  // MI = (171 - 5.2*ln(57.3594) - 0.23*1 - 16.2*ln(4)) * 100/171
  //    = (171 - 21.0566 - 0.23 - 22.4580) * 100/171
  //    ~= 127.2555 * 100/171 ~= 74.42.
  // ---------------------------------------------------------------------

  void test_below_limit_violates() async {
    _useLimit(75);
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
    _useLimit(74);
    await assertNoDiagnostics('''
int add(int a, int b) {
  return a + b;
}
''');
  }

  // ---------------------------------------------------------------------
  // Empty body: void noop() {}
  // V: 6 tokens, all distinct -> V = 6 * log2(6) ~= 15.5098.
  // G = 1, S = 1.
  // MI = (171 - 5.2*ln(15.5098) - 0.23 - 16.2*ln(2)) * 100/171
  //    ~= 145.2854 * 100/171 ~= 84.96.
  // ---------------------------------------------------------------------

  void test_empty_body_violates_at_limit_85() async {
    _useLimit(85);
    final source = '''
void noop() {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('noop'), 'noop'.length),
    ]);
  }

  void test_empty_body_is_clean_at_limit_84() async {
    _useLimit(84);
    await assertNoDiagnostics('''
void noop() {}
''');
  }

  // ---------------------------------------------------------------------
  // Scoping: nested named functions are measured on their own; their
  // tokens and lines stay out of the enclosing function's measures.
  //
  // Outer: V = 10 * log2(8) = 30, G = 1, S = 3 (its own lines only --
  //   the inner declaration's lines are excluded) -> MI ~= 76.39.
  // Inner: V = 33 * log2(16) = 132, G = 1, S = 8 -> MI ~= 64.20.
  // sink:  V = 8 * log2(8) = 24, G = 1, S = 1 -> MI ~= 83.63.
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
  // At limit 200 every measured function violates: MI is always below
  // 100 (all three formula penalties are strictly positive).
  // `late final` keeps the fixture analyzer-clean: the unnamed ctor
  // must not need to initialize a final field.
  // ---------------------------------------------------------------------

  void test_all_declaration_forms_report() async {
    _useLimit(200);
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

final handler = () => 3;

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
      lint(source.indexOf('() => 3'), '() => 3'.length),
      // 'sink(int' anchors the DECLARATION (the ctor bodies call sink
      // earlier in the file).
      lint(source.indexOf('sink(int'), 'sink'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Bodyless forms are measured from their header tokens -- the family
  // convention established by the halstead gate (round-2 adjudication
  // N1: abstract methods measure). On analyzer 14.7.0 a bodyless method
  // (`void hook();`) or semicolon-bodied constructor (`Gamma(this.value);`)
  // carries a NON-NULL empty body, so the index is computable: G = 1,
  // S = 1.
  //
  // hook:     V = 5 * log2(5) ~= 11.61 -> MI ~= 85.84.
  // Gamma:    V = 7 * log2(7) ~= 19.65 -> MI ~= 84.24.
  // concrete: V = 9 * log2(9) ~= 28.53, S = 3 -> MI ~= 76.54.
  // sink:     V = 8 * log2(8) = 24 -> MI ~= 83.63.
  // All below 200: every form fires.
  // ---------------------------------------------------------------------

  void test_bodyless_forms_measure_header_tokens() async {
    _useLimit(200);
    final source = '''
abstract class Delta {
  void hook();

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
    _useRule(MaintainabilityIndexRule(miConfigDisabled(200)));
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
