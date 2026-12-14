import 'package:analyzer/error/error.dart';
import 'package:analyzer/src/diagnostic/diagnostic.dart'
    as diag; // ignore: implementation_imports
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/swallowed_errors_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SwallowedErrorsRuleTest);
  });
}

/// Builds a config that sets only the swallowed-errors limit.
PqtConfig swallowConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  swallowed_errors:
    limit: $limit
''');

/// Builds a config that disables the swallowed-errors gate. The [limit]
/// keeps a firing-capable value so the disabled test is not vacuous (the
/// rule would report everything at that limit if enabled).
PqtConfig swallowConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  swallowed_errors:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class SwallowedErrorsRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = SwallowedErrorsRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(SwallowedErrorsRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(SwallowedErrorsRule(swallowConfigWithLimit(limit)));

  // The analyzer CORE has a built-in `unusedCatchStack` diagnostic that
  // reports an unused stack-trace parameter; one fixture intentionally
  // leaves `s` unused, so the built-in joins the default ignored set for
  // this suite (NOTES.md; same pattern as the debt_markers suite's
  // TodoFinder overrides).

  @override
  List<DiagnosticCode> get ignoredDiagnosticCodes => [
    ...super.ignoredDiagnosticCodes,
    diag.unusedCatchStack,
  ];

  // ---------------------------------------------------------------------
  // Counts catch clauses that SWALLOW the exception. A clause swallows
  // when (probe-verified semantics):
  //
  // * its body is empty or comment-only (comments are not statements, so
  //   an empty statement list covers both forms), OR
  // * it declares an exception parameter that is never used (no
  //   identifier in the body resolves to the parameter element) AND the
  //   body contains no throw/rethrow.
  //
  // An `on`-only clause (no capture parameter) is only flagged for an
  // empty body — documented edge. Bare `catch { }` is INVALID Dart
  // (catchSyntax), so it never appears in valid code. Counting is per
  // measured function: catches inside nested closures fold into the
  // enclosing declaration (they are statements, attribution is
  // unambiguous, and closures are never measured separately); catches
  // inside local functions belong to those functions, never to the
  // enclosing one (local functions measure on their own — no double
  // counting). Scope = the function family. Fires when the count EXCEEDS
  // the limit (`swallowed_errors`, default 0 — fire on any occurrence).
  //
  // Delta over the standard `empty_catches` lint: comment-only bodies,
  // unused exception parameters without throw/rethrow, and per-function
  // counting. Fixtures avoid TODO/FIXME/HACK/XXX markers (the analyzer's
  // built-in TodoFinder would report them).
  // ---------------------------------------------------------------------

  void test_empty_catch_fires_at_limit_0() async {
    _useLimit(0);
    final source = '''
void g() {}

void f() {
  try {
    g();
  } catch (e) {}
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  void test_comment_only_catch_fires() async {
    _useLimit(0);
    final source = '''
void g() {}

void f() {
  try {
    g();
  } catch (e) {
    /* nothing useful to do here */
  }
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  void test_unused_param_without_throw_fires() async {
    _useLimit(0);
    final source = '''
void g() {}

void f() {
  try {
    g();
  } catch (e) {
    print('operation failed');
  }
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  // A used parameter surfaces the exception: clean.

  void test_used_param_is_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
void g() {}

void f() {
  try {
    g();
  } catch (e) {
    print(e);
  }
}
''');
  }

  void test_rethrow_is_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
void g() {}

void f() {
  try {
    g();
  } catch (e) {
    rethrow;
  }
}
''');
  }

  void test_throw_is_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } catch (e) {
    throw MyError();
  }
}
''');
  }

  // An `on`-only clause: empty body fires (condition 1), non-empty body
  // is the documented clean edge (no capture parameter to be unused).

  void test_on_clause_empty_body_fires() async {
    _useLimit(0);
    final source = '''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } on MyError {}
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  void test_on_clause_with_body_is_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } on MyError {
    print('handled');
  }
}
''');
  }

  // Count semantics + boundary pair at limit 1/2.

  void test_two_swallowed_clauses_fire_at_limit_1() async {
    _useLimit(1);
    final source = '''
void g() {}

void f() {
  try {
    g();
  } catch (e) {}
  try {
    g();
  } catch (e) {}
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  void test_two_swallowed_clauses_clean_at_limit_2() async {
    _useLimit(2);
    await assertNoDiagnostics('''
void g() {}

void f() {
  try {
    g();
  } catch (e) {}
  try {
    g();
  } catch (e) {}
}
''');
  }

  // Catches inside a nested closure fold into the enclosing declaration.

  void test_catch_inside_nested_closure_folds_into_function() async {
    _useLimit(0);
    final source = '''
void g() {}

void f() {
  final task = () {
    try {
      g();
    } catch (e) {}
  };
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f()'), 'f'.length)]);
  }

  // Local functions measure on their own: the catch fires at the inner
  // name; the enclosing function stays quiet (no double counting).

  void test_local_function_catch_measured_on_its_own() async {
    _useLimit(0);
    final source = '''
void g() {}

void f() {
  void inner() {
    try {
      g();
    } catch (e) {}
  }
  inner();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner()'), 'inner'.length),
    ]);
  }

  // Only the exception parameter matters: a used exception with an
  // unused stack-trace parameter is clean.

  void test_used_exception_with_unused_stack_trace_is_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
void g() {}

void f() {
  try {
    g();
  } catch (e, s) {
    print(e);
  }
}
''');
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(SwallowedErrorsRule(swallowConfigDisabled(0)));
    await assertNoDiagnostics('''
void g() {}

void f() {
  try {
    g();
  } catch (e) {}
}
''');
  }
}
