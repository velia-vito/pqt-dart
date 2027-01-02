import 'package:pqt_dart/src/rules/await_in_loop_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AwaitInLoopRuleTest);
  });
}

@reflectiveTest
class AwaitInLoopRuleTest extends PqtRuleTest {
  AwaitInLoopRuleTest() : super('await_in_loop', AwaitInLoopRule.new);

  void test_await_in_for_in_loop_fires_at_limit_0() async {
    useLimit(0);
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
    // The lint is anchored at the occurrence itself, not the function.
    await assertDiagnostics(source, [
      lint(source.indexOf('await g(i)'), 'await g(i)'.length),
    ]);
  }

  void test_awaits_outside_loops_are_clean() async {
    useLimit(0);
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
    useLimit(1);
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
    useLimit(1);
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
    // Per-occurrence reporting: one lint per in-loop await, each anchored
    // at the occurrence itself; each carries the scope's total count.
    final first = source.indexOf('await g(i)');
    final second = source.indexOf('await g(i)', first + 1);
    await assertDiagnostics(source, [
      lint(
        first,
        'await g(i)'.length,
        messageContainsAll: ['f has 2 awaits inside loops', 'limit of 1.'],
      ),
      lint(
        second,
        'await g(i)'.length,
        messageContainsAll: ['f has 2 awaits inside loops', 'limit of 1.'],
      ),
    ]);
  }

  // All loop kinds count (probe-verified loop node types).

  void test_await_in_while_loop_is_clean() async {
    useLimit(0);
    // Whether there is a next step is only known after this one.
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  while (xs.isNotEmpty) {
    await g(1);
  }
}
''');
  }

  void test_await_in_do_while_loop_is_clean() async {
    useLimit(0);
    // Whether there is a next step is only known after this one.
    await assertNoDiagnostics('''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  do {
    await g(1);
  } while (xs.isNotEmpty);
}
''');
  }

  void test_await_in_collection_for_fires() async {
    useLimit(0);
    final source = '''
import 'dart:async';

final xs = [1];

Future<void> g(int i) async {}

Future<void> f() async {
  final ys = [for (final i in xs) await g(i)];
  print(ys);
}
''';
    // The collection-for itself is the loop; the occurrence is the
    // AwaitExpression inside it.
    await assertDiagnostics(source, [
      lint(source.indexOf('await g(i)'), 'await g(i)'.length),
    ]);
  }

  // `for await` regressions (T8-B1 await-for fix): the loop's implicit
  // await is its `awaitKeyword` token — no AwaitExpression node exists —
  // so the LOOP NODE carries the occurrence. It counts only when an
  // outer loop encloses it; its lint is anchored at the whole
  // `await for ... { ... }` statement span.

  void test_for_await_inside_loop_fires_at_statement_span() async {
    useLimit(0);
    final source = '''
import 'dart:async';

Stream<int> gen() async* {
  yield 1;
}

Future<void> f() async {
  for (final _ in [1]) {
    await for (final x in gen()) {
      print(x);
    }
  }
}
''';
    // The occurrence is the whole `await for ... { ... }` statement: the
    // loop node (not an inner expression) carries the implicit await.
    final awaitFor = 'await for (final x in gen()) {\n      print(x);\n    }';
    await assertDiagnostics(source, [
      lint(
        source.indexOf(awaitFor),
        awaitFor.length,
        messageContainsAll: ['f has 1 awaits inside loops', 'limit of 0.'],
      ),
    ]);
  }

  void test_top_level_for_await_statement_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

Stream<int> gen() async* {
  yield 1;
}

Future<void> f() async {
  await for (final x in gen()) {
    print(x);
  }
}
''');
  }

  void test_top_level_for_await_element_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

Stream<int> gen() async* {
  yield 1;
}

Future<void> f() async {
  final ys = [await for (final x in gen()) x];
  print(ys);
}
''');
  }

  // A closure inside the loop is a boundary: the closure's awaits run
  // when the closure runs, not per iteration, so they are not attributed
  // to the enclosing function.

  void test_await_inside_closure_is_not_attributed() async {
    useLimit(0);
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
    useLimit(0);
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
    // The closure's entity label is `closure at line N`, N the one-based
    // line of the closure literal's first character. DERIVED from the
    // fixture text (line numbers are newline-style immune).
    final closureLine = source
        .substring(0, source.indexOf('() async'))
        .split('\n')
        .length;
    await assertDiagnostics(source, [
      lint(
        source.indexOf('await g(i)'),
        'await g(i)'.length,
        messageContainsAll: [
          'closure at line $closureLine has 1 awaits inside loops',
        ],
      ),
    ]);
  }

  // Local functions measure on their own: the inner function's loop-await
  // fires naming the inner function; the enclosing function stays quiet
  // (its walk skips the local function's subtree — no double counting).

  void test_local_function_measured_on_its_own() async {
    useLimit(0);
    await assertFires(
      '''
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
''',
      'await g(i)',
      says: ['inner has 1 awaits inside loops'],
    );
  }

  // Methods measure on their own; the lint names the method.

  void test_method_with_await_in_loop_fires() async {
    useLimit(0);
    await assertFires(
      '''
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
''',
      'await g(i)',
      says: ['m has 1 awaits inside loops'],
    );
  }

  // Constructors can never fire: a constructor body cannot be async, and
  // any await inside one sits behind a closure boundary.

  void test_constructor_with_loop_is_quiet() async {
    useLimit(0);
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

  // Loops whose steps have to run in order are no findings: Future.wait
  // could not replace them.

  void test_loop_that_can_leave_early_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<int?> firstOver(Store store, int most) async {
  for (final x in xs) {
    if (await store.read(x) > most) return x;
  }
  return null;
}

Future<void> until(Store store, int most) async {
  for (final x in xs) {
    final value = await store.read(x);
    if (value > most) break;
  }
}
''');
  }

  void test_break_of_an_inner_switch_does_not_leave_the_loop() async {
    await assertFires('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<void> f(Store store) async {
  for (final x in xs) {
    final value = await store.read(x);
    switch (value) {
      case 1:
        print(value);
        break;
    }
  }
}
''', 'await store.read(x)');
  }

  void test_generator_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Stream<int> f(Store store) async* {
  for (final x in xs) {
    yield await store.read(x);
  }
}
''');
  }

  void test_step_that_uses_the_last_result_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<int> f(Store store) async {
  var root = 0;
  for (final x in xs) {
    root = await store.read(root + x);
  }
  return root;
}
''');
  }

  void test_step_that_checks_what_was_collected_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<List<int>> f(Store store) async {
  final batch = <int>[];
  for (final x in xs) {
    batch.add(await store.read(x));
    if (batch.length > 9) batch.clear();
  }
  return batch;
}
''');
  }

  void test_collecting_independent_results_fires() async {
    // The list is only filled: Future.wait returns the same one.
    await assertFires('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<List<int>> f(Store store) async {
  final out = <int>[];
  for (final x in xs) {
    out.add(await store.read(x));
  }
  return out;
}
''', 'await store.read(x)');
  }

  void test_summing_independent_results_fires() async {
    await assertFires('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<int> f(Store store) async {
  var sum = 0;
  for (final x in xs) {
    sum += await store.read(x);
  }
  return sum;
}
''', 'await store.read(x)');
  }

  void test_effects_on_a_shared_object_are_clean() async {
    // Writes to one store, whose order may matter.
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

class Desk {
  final Store store = Store();

  Future<void> save(int i) async {}

  Future<void> all() async {
    for (final x in xs) {
      await store.write(x);
    }
    for (final x in xs) {
      await save(x);
    }
  }
}
''');
  }

  void test_effects_on_an_object_of_the_step_fire() async {
    await assertFires('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<void> f(List<Store> stores) async {
  for (final store in stores) {
    await store.write(1);
  }
}
''', 'await store.write(1)');
  }

  void test_change_of_an_object_of_the_step_does_not_tie_steps() async {
    await assertFires('''
class Item {
  int size = 0;
}

Future<int> read(int i) async => i;

Future<void> f(List<Item> items) async {
  for (final item in items) {
    item.size = await read(item.size);
  }
}
''', 'await read(item.size)');
  }

  void test_pause_between_steps_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

Future<void> f() async {
  for (final x in xs) {
    print(x);
    await Future<void>.delayed(Duration.zero);
  }
}
''');
  }

  void test_steps_of_a_stream_are_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<void> f(Store store, Stream<int> values) async {
  await for (final x in values) {
    print(await store.read(x));
  }
}
''');
  }

  void test_loop_bounded_by_what_it_changes_is_clean() async {
    await assertNoDiagnostics('''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<void> f(Store store, List<int> queue) async {
  for (var i = 0; i < queue.length; i++) {
    queue.add(await store.read(i));
  }
}
''');
  }

  void test_test_files_are_not_measured() async {
    final path = '$testPackageTestPath/a_test.dart';
    newFile(path, '''
final xs = [1];

class Store {
  Future<int> read(int i) async => i;

  Future<void> write(int i) async {}
}

Future<void> f(Store store) async {
  for (final x in xs) {
    print(await store.read(x));
  }
}
''');
    await assertNoDiagnosticsInFile(path);
  }

  void test_disabled_gate_is_quiet() async {
    use('enabled: false, limit: 0');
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

  void test_await_in_for_in_iterable_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

Future<List<int>> load() async => [1, 2];

Future<void> f() async {
  for (final i in await load()) {
    i;
  }
}
''');
  }

  void test_await_in_for_initializer_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
import 'dart:async';

Future<int> start() async => 0;

Future<void> f() async {
  for (var i = await start(); i < 3; i++) {
    i;
  }
}
''');
  }

  void test_last_answer_wins_is_clean() async {
    // Started together, whoever answers last would win.
    useLimit(0);
    await assertNoDiagnostics('''
Future<int> send(int part) async => part;

Future<int?> f(List<int> parts) async {
  int? answer;
  for (final part in parts) {
    answer = await send(part);
  }
  return answer;
}
''');
  }

  void test_sum_of_answers_fires() async {
    useLimit(0);
    await assertFires('''
Future<int> send(int part) async => part;

Future<int> f(List<int> parts) async {
  var sum = 0;
  for (final part in parts) {
    sum += await send(part);
  }
  return sum;
}
''', 'await send(part)');
  }

  void test_answers_by_key_fire() async {
    useLimit(0);
    await assertFires('''
Future<int> send(int part) async => part;

Future<Map<int, int>> f(List<int> parts) async {
  final answers = <int, int>{};
  for (final part in parts) {
    answers[part] = await send(part);
  }
  return answers;
}
''', 'await send(part)');
  }

  void test_shared_effect_with_a_continuation_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
class Session {
  Future<void> insert(int line) async {}
}

Future<void> f(Session session, List<int> lines) async {
  for (final line in lines) {
    await session.insert(line).then((_) {});
  }
}
''');
  }

  void test_shared_effect_turned_into_a_future_is_clean() async {
    useLimit(0);
    await assertNoDiagnostics('''
class Promise {
  Future<void> get toDart async {}
}

class Browser {
  Promise say(String text) => Promise();
}

Future<void> f(Browser browser, List<String> texts) async {
  for (final text in texts) {
    await browser.say(text).toDart;
  }
}
''');
  }

  void test_effect_on_what_each_step_has_fires_with_a_continuation() async {
    useLimit(0);
    await assertFires('''
class Session {
  Future<void> close() async {}
}

Future<void> f(List<Session> sessions) async {
  for (final session in sessions) {
    await session.close().then((_) {});
  }
}
''', 'await session.close().then((_) {})');
  }
}
