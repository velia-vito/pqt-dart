import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/statement_count_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(StatementCountRuleTest);
  });
}

/// Builds a config that sets only the statement-count limit.
PqtConfig statementConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  statement_count:
    limit: $limit
''');

/// Builds a config that disables the statement-count gate.
PqtConfig statementConfigDisabled() => PqtConfig.parseYaml('''
gates:
  statement_count:
    enabled: false
''');

@reflectiveTest
class StatementCountRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = StatementCountRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(StatementCountRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(StatementCountRule(statementConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Default limit (40) — boundary pair at exactly limit / limit + 1.
  // `sink` keeps every fixture statement used (no unused-variable noise).
  // ---------------------------------------------------------------------

  void test_forty_statements_are_clean_at_default_limit() async {
    final statements = List.generate(40, (i) => '  sink($i);').join('\n');
    await assertNoDiagnostics('''
void alpha() {
$statements
}

void sink(int x) {}
''');
  }

  void test_forty_one_statements_violate_default_limit() async {
    final statements = List.generate(41, (i) => '  sink($i);').join('\n');
    final source =
        '''
void alpha() {
$statements
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('alpha'), 'alpha'.length),
    ]);
  }

  void test_empty_function_is_clean_at_limit_one() async {
    _useLimit(1);
    await assertNoDiagnostics('''
void beta() {}
''');
  }

  // ---------------------------------------------------------------------
  // What counts as a statement.
  // ---------------------------------------------------------------------

  void test_if_and_its_body_each_count() async {
    _useLimit(1);
    // var + IfStatement + inner ExpressionStatement = 3 -> violation
    // (the brace block itself does not count).
    final source = '''
void gamma() {
  var a = true;
  if (a) {
    sink(0);
  }
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('gamma'), 'gamma'.length),
    ]);
  }

  void test_for_counter_is_not_a_statement() async {
    _useLimit(1);
    // Only the ForStatement counts; its variable declaration is part of
    // the loop header, not a statement -> exactly 1, clean at limit 1.
    await assertNoDiagnostics('''
void delta() {
  for (var i = 0; i < 3; i++) {}
}
''');
  }

  void test_labeled_statement_counts_its_inner_statement_only() async {
    _useLimit(2);
    // WhileStatement + BreakStatement = 2. The LabeledStatement itself is
    // decoration and must NOT add a third statement.
    await assertNoDiagnostics('''
void epsilon(bool c) {
  outer:
  while (c) {
    break outer;
  }
}
''');
  }

  void test_try_catch_finally_statements() async {
    _useLimit(3);
    // TryStatement + sink(0) + sink(1) = 3 (the catch clause itself is
    // not a statement) -> exactly at limit 3, clean.
    await assertNoDiagnostics('''
void zeta() {
  try {
    sink(0);
  } catch (e) {
    sink(1);
  }
}

void sink(int x) {}
''');
  }

  void test_switch_case_statements_count() async {
    _useLimit(4);
    // SwitchStatement + sink(0) + return 0 + return 1 = 4 (case keywords
    // and brace blocks are not statements) -> exactly at limit 4, clean.
    await assertNoDiagnostics('''
int eta(int x) {
  switch (x) {
    case 1:
      sink(0);
      return 0;
    default:
      return 1;
  }
}

void sink(int v) {}
''');
  }

  void test_arrow_body_has_no_statements() async {
    _useLimit(1);
    await assertNoDiagnostics('''
int theta() => 1;
''');
  }

  // ---------------------------------------------------------------------
  // Scoping: closures count toward the enclosing function; nested named
  // functions are excluded entirely (their declaration is invisible).
  // ---------------------------------------------------------------------

  void test_closure_statements_count_toward_enclosing_function() async {
    _useLimit(1);
    // forEach call + the closure's sink call = 2 -> violation.
    final source = '''
void iota() {
  [1].forEach((x) {
    sink(x);
  });
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('iota'), 'iota'.length),
    ]);
  }

  void test_nested_named_functions_are_excluded_entirely() async {
    _useLimit(1);
    // Outer: only the `inner();` call counts (1) -> clean at limit 1.
    // Inner: 5 sink calls -> violation. The nested declaration itself
    // does not count toward the outer function.
    final source = '''
void kappa() {
  void inner() {
    sink(0);
    sink(1);
    sink(2);
    sink(3);
    sink(4);
  }
  inner();
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Where the rule reports + config toggle.
  // ---------------------------------------------------------------------

  void test_methods_and_constructors_are_measured() async {
    _useLimit(1);
    final source = '''
class lambda {
  lambda() {
    sink(0);
    sink(1);
  }

  void mu() {
    sink(2);
    sink(3);
  }
}

void sink(int x) {}
''';
    // The unnamed constructor reports at its name — which is the class
    // name — so search for 'lambda()' to avoid matching 'class lambda'.
    await assertDiagnostics(source, [
      lint(source.indexOf('lambda()'), 'lambda'.length),
      lint(source.indexOf('mu'), 'mu'.length),
    ]);
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(StatementCountRule(statementConfigDisabled()));
    final source = '''
void nu() {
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
  // Standalone function expressions.
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    _useLimit(1);
    final closure = '''() {
  var a = 1;
  var b = 2;
}''';
    final source = 'final build = $closure;\n';
    // Two statements > limit 1.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_closure_inside_named_function_reports_on_declaration_only() async {
    _useLimit(1);
    final source = '''
void host() {
  final f = () {
    var a = 1;
    var b = 2;
  };
}
''';
    // Host: its own declaration statement plus the folded closure's two
    // statements = 3 > 1: one lint at the declaration name.
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }
}
