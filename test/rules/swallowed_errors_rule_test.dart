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
  // T8-B1 reporting semantics: when the count exceeds the limit, EVERY
  // swallowed clause carries a lint, each anchored at the clause itself
  // (span from `catch`/`on` through the body's closing brace) and each
  // reporting the scope's total count and the limit — not one lint per
  // function anchored at the name.
  //
  // T8-B1 throw surfacing is closure-aware: a throw/rethrow inside a
  // closure counts ONLY when that closure is lexically invoked in the
  // try scope — as the callee of an invocation (bare `() {...}()` or
  // parenthesized `(() {...})()`) or as a named or positional argument
  // of a call (`f(cb: c)`, `f(c)`, `Timer(duration, c)`). Detection is
  // lexical (the parent chain): a closure called through a variable is
  // NOT detected — its literal's lexical position is the declaration —
  // so its throw stays inside it (documented edge).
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
    await assertDiagnostics(source, [
      lint(source.indexOf('catch (e) {}'), 'catch (e) {}'.length),
    ]);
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
    // The clause span runs from `catch` to the body's closing brace.
    final clause = 'catch (e) {\n    /* nothing useful to do here */\n  }';
    await assertDiagnostics(source, [
      lint(source.indexOf(clause), clause.length),
    ]);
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
    final clause = "catch (e) {\n    print('operation failed');\n  }";
    await assertDiagnostics(source, [
      lint(source.indexOf(clause), clause.length),
    ]);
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

  // Closure-aware throw surfacing (T8-B1): a throw inside a closure
  // counts ONLY when that closure is lexically invoked in the try scope.

  void test_uncalled_closure_throw_does_not_surface() async {
    _useLimit(0);
    final source = '''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } catch (e) {
    final cb = () {
      throw MyError();
    };
    print(cb.runtimeType);
  }
}
''';
    // The closure literal sits in a variable declaration and is never
    // lexically invoked: its throw stays inside it, `e` is unused, the
    // clause swallows -> fires. Under the old semantics (a throw
    // anywhere in the subtree surfaced) this was clean.
    final clause =
        'catch (e) {\n    final cb = () {\n      throw MyError();\n    };\n'
        '    print(cb.runtimeType);\n  }';
    await assertDiagnostics(source, [
      lint(
        source.indexOf(clause),
        clause.length,
        messageContainsAll: ['f has 1 catch clauses'],
      ),
    ]);
  }

  void test_positional_argument_closure_throw_surfaces() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void handle(void Function() cb) {}

void f() {
  try {
    g();
  } catch (e) {
    handle(() {
      throw MyError();
    });
  }
}
''');
  }

  void test_named_argument_closure_throw_surfaces() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void handleNamed({void Function()? cb}) {}

void f() {
  try {
    g();
  } catch (e) {
    handleNamed(cb: () {
      throw MyError();
    });
  }
}
''');
  }

  void test_immediate_invocation_throw_surfaces() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } catch (e) {
    (() {
      throw MyError();
    })();
  }
}
''');
  }

  void test_bare_invocation_throw_surfaces() async {
    _useLimit(0);
    await assertNoDiagnostics('''
class MyError implements Exception {}

void g() {}

void f() {
  try {
    g();
  } catch (e) {
    () {
      throw MyError();
    }();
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
    await assertDiagnostics(source, [
      lint(source.indexOf('on MyError {}'), 'on MyError {}'.length),
    ]);
  }

  // Naming the one exception and saying why nothing is to be done is a
  // decision. One without the other is not enough.

  void test_explained_clause_for_one_exception_is_clean() async {
    await assertNoDiagnostics('''
class NotThere implements Exception {}

void f() {
  try {
    print(1);
  } on NotThere {
    // It is gone already.
  }
}
''');
  }

  void test_explained_clause_for_any_exception_fires() async {
    final source = '''
void f() {
  try {
    print(1);
  } on Exception {
    // Never mind.
  }
}
''';
    const clause = 'on Exception {\n    // Never mind.\n  }';
    await assertDiagnostics(source, [
      lint(source.indexOf(clause), clause.length),
    ]);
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
    // Per-clause reporting (T8-B1): one lint per swallowed clause, each
    // anchored at the clause and carrying the scope's total (2) and the
    // limit (1).
    final first = source.indexOf('catch (e) {}');
    await assertDiagnostics(source, [
      lint(
        first,
        'catch (e) {}'.length,
        messageContainsAll: [
          'f has 2 catch clauses',
          'exceeding the limit of 1.',
        ],
      ),
      lint(
        source.indexOf('catch (e) {}', first + 1),
        'catch (e) {}'.length,
        messageContainsAll: [
          'f has 2 catch clauses',
          'exceeding the limit of 1.',
        ],
      ),
    ]);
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
    // The catch folds into f's count but anchors at the clause itself.
    await assertDiagnostics(source, [
      lint(source.indexOf('catch (e) {}'), 'catch (e) {}'.length),
    ]);
  }

  // Local functions measure on their own: the catch fires (entity name
  // "inner") anchored at the clause itself; the enclosing function stays
  // quiet (no double counting).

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
      lint(
        source.indexOf('catch (e) {}'),
        'catch (e) {}'.length,
        messageContainsAll: ['inner has 1 catch clauses'],
      ),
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

  /// The mock SDK knows promises, but not how to turn them into futures.
  void _addPromises() {
    newFile('${sdkRoot.path}/lib/js/js_interop.dart', '''
extension type JSPromise._(Object _) implements Object {}

extension JSPromiseToFuture on JSPromise {
  external Future<Object?> get toDart;
}
''');
  }

  void test_explained_refusal_of_a_browser_is_clean() async {
    // A promise is refused with a JavaScript value, which has no Dart type.
    _addPromises();
    _useLimit(0);
    await assertNoDiagnostics('''
import 'dart:js_interop';

Future<Object?> read(JSPromise Function() ask) async {
  try {
    return await ask().toDart;
  } on Object {
    // People can forbid it.
  }
  return null;
}
''');
  }

  void test_unexplained_refusal_of_a_browser_fires() async {
    _addPromises();
    _useLimit(0);
    final source = '''
import 'dart:js_interop';

Future<void> read(JSPromise promise) async {
  try {
    await promise.toDart;
  } on Object {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('on Object {}'), 'on Object {}'.length),
    ]);
  }

  void test_explained_catch_of_everything_else_fires() async {
    _useLimit(0);
    final source = '''
Future<void> read(Future<void> Function() ask) async {
  try {
    await ask();
  } on Object {
    // It may fail.
  }
}
''';
    final clause = source.substring(
      source.indexOf('on Object'),
      source.lastIndexOf('}', source.lastIndexOf('}') - 1) + 1,
    );
    await assertDiagnostics(source, [
      lint(source.indexOf(clause), clause.length),
    ]);
  }
}
