import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/await_in_loop_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AwaitInLoopRuleTest);
  });
}

/// Builds a config that sets only the await-in-loop limit.
PqtConfig awaitConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  await_in_loop:
    limit: $limit
''');

/// Builds a config that disables the await-in-loop gate. The [limit] keeps
/// a firing-capable value so the disabled test is not vacuous (the rule
/// would report everything at that limit if enabled).
PqtConfig awaitConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  await_in_loop:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class AwaitInLoopRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AwaitInLoopRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(AwaitInLoopRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(AwaitInLoopRule(awaitConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Counts `await` expressions that execute INSIDE a loop: an await counts
  // when its ancestor chain from the loop up to the measured function hits
  // the loop before any function boundary (probe-verified ancestor shapes).
  // Loops are for/for-in/while/do-while statements AND collection-for
  // (ForElement). A nested closure or local function is a boundary: its
  // awaits run when IT runs, not per iteration of the enclosing loop.
  // Local functions are declarations and measure on their own; closures
  // nested inside named declarations fold away (their awaits are neither
  // attributed outward nor measured separately). Awaits in a local
  // function's loop belong to that function, never to the enclosing one
  // (no double counting). Scope = the function family; constructors can
  // never fire (a constructor body cannot be async; any await inside one
  // sits behind a closure boundary). Fires when the count EXCEEDS the
  // limit (`await_in_loop`, default 0 — fire on any occurrence).
  // ---------------------------------------------------------------------

  void test_await_in_for_in_loop_fires_at_limit_0() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  for (final i in xs) {
    await g(i);
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f() async'), 'f'.length),
    ]);
  }

  void test_awaits_outside_loops_are_clean() async {
    _useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

Future<void> g() async {}

Future<void> f() async {
  await g();
  await g();
}
''');
  }

  // Count semantics + boundary pair at limit 1.

  void test_one_await_in_loop_is_clean_at_limit_1() async {
    _useLimit(1);
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  for (final i in xs) {
    await g(i);
  }
}
''');
  }

  void test_two_awaits_in_one_loop_fire_at_limit_1() async {
    _useLimit(1);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  for (final i in xs) {
    await g(i);
    await g(i);
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f() async'), 'f'.length),
    ]);
  }

  // All loop kinds count (probe-verified loop node types).

  void test_await_in_while_loop_fires() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  while (xs.isNotEmpty) {
    await g(1);
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f() async'), 'f'.length),
    ]);
  }

  void test_await_in_do_while_loop_fires() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  do {
    await g(1);
  } while (xs.isNotEmpty);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f() async'), 'f'.length),
    ]);
  }

  void test_await_in_collection_for_fires() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  final ys = [for (final i in xs) await g(i)];
  print(ys);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f() async'), 'f'.length),
    ]);
  }

  // A closure inside the loop is a boundary: the closure's awaits run
  // when the closure runs, not per iteration, so they are not attributed
  // to the enclosing function.

  void test_await_inside_closure_is_not_attributed() async {
    _useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

void schedule(Future<void> Function() task) {}

Future<void> f() async {
  for (final i in xs) {
    schedule(() async {
      await g(i);
    });
  }
}
''');
  }

  // A standalone closure measures on its own (family precedent).

  void test_standalone_closure_measured_on_its_own() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

final handler = () async {
  for (final i in xs) {
    await g(i);
  }
};
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('() async'),
        '() async {\n  for (final i in xs) {\n    await g(i);\n  }\n}'.length,
      ),
    ]);
  }

  // Local functions measure on their own: the inner function's loop-await
  // fires at the inner name; the enclosing function stays quiet (its walk
  // skips the local function's subtree — no double counting).

  void test_local_function_measured_on_its_own() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  Future<void> inner() async {
    for (final i in xs) {
      await g(i);
    }
  }
  await inner();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner() async'), 'inner'.length),
    ]);
  }

  // Methods are measured at their name token.

  void test_method_with_await_in_loop_fires() async {
    _useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

class K {
  Future<void> m() async {
    for (final i in xs) {
      await g(i);
    }
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('m() async'), 'm'.length),
    ]);
  }

  // Constructors can never fire: a constructor body cannot be async, and
  // any await inside one sits behind a closure boundary.

  void test_constructor_with_loop_is_quiet() async {
    _useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

void schedule(Future<void> Function() task) {}

class C {
  C() {
    for (final i in xs) {
      schedule(() async {
        await g(i);
      });
    }
  }
}
''');
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(AwaitInLoopRule(awaitConfigDisabled(0)));
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  for (final i in xs) {
    await g(i);
  }
}
''');
  }
}
