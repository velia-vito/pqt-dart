import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/rules/unawaited_dependency_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(UnawaitedDependencyRuleTest);
  });
}

@reflectiveTest
class UnawaitedDependencyRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = UnawaitedDependencyRule();
    super.setUp();
  }

  void test_async_call_in_sync_function_fires() async {
    final source = '''
Future<void> save() async {}

void trigger() {
  save();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('save();'), 'save()'.length),
    ]);
  }

  void test_unawaited_wrapper_in_sync_is_clean() async {
    await assertNoDiagnostics('''
import 'dart:async';

Future<void> save() async {}

void trigger() {
  unawaited(save());
}
''');
  }

  void test_unawaited_async_before_dependent_statement_fires() async {
    final source = '''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store store) async {
  store.refresh();
  return store.read();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('store.refresh()'), 'store.refresh()'.length),
    ]);
  }

  void test_awaited_async_before_dependent_statement_is_clean() async {
    await assertNoDiagnostics('''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store store) async {
  await store.refresh();
  return store.read();
}
''');
  }

  void test_unawaited_async_before_independent_statement_is_clean() async {
    await assertNoDiagnostics('''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store a, Store b) async {
  a.refresh();
  return b.read();
}
''');
  }

  void test_assigned_future_read_before_await_fires() async {
    final source = '''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store store) async {
  final f = store.refresh();
  final v = store.read();
  await f;
  return v;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('store.refresh()'), 'store.refresh()'.length),
    ]);
  }

  void test_assigned_future_awaited_before_read_is_clean() async {
    await assertNoDiagnostics('''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store store) async {
  final f = store.refresh();
  await f;
  return store.read();
}
''');
  }

  void test_independent_assigned_futures_with_future_wait_are_clean() async {
    await assertNoDiagnostics('''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store a, Store b) async {
  final f = a.refresh();
  final g = b.refresh();
  await Future.wait([f, g]);
  return a.read();
}
''');
  }

  void test_dependent_access_inside_following_if_fires() async {
    final source = '''
class Store {
  Future<void> refresh() async {}
  int read() => 1;
}

Future<int> run(Store store, bool ready) async {
  store.refresh();
  if (ready) {
    return store.read();
  }
  return 0;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('store.refresh()'), 'store.refresh()'.length),
    ]);
  }

  void test_sync_closure_inside_async_calling_future_fires() async {
    final source = '''
Future<void> save(int x) async {}

Future<void> run(List<int> items) async {
  items.forEach((x) {
    save(x);
  });
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('save(x)'), 'save(x)'.length),
    ]);
  }

  void test_parallel_futures_same_receiver_with_future_wait_are_clean() async {
    await assertNoDiagnostics('''
class Api {
  Future<String> getUser(int id) async => '';
  Future<String> getPosts(int id) async => '';
}

Future<void> load(Api api, int id) async {
  final user = api.getUser(id);
  final posts = api.getPosts(id);
  await Future.wait([user, posts]);
}
''');
  }

  void test_parallel_futures_with_record_wait_are_clean() async {
    await assertNoDiagnostics('''
extension FutureRecord2<A, B> on (Future<A>, Future<B>) {
  Future<(A, B)> get wait async => (await \$1, await \$2);
}

class Api {
  Future<String> getUser(int id) async => '';
  Future<String> getPosts(int id) async => '';
}

Future<void> load(Api api, int id) async {
  final user = api.getUser(id);
  final posts = api.getPosts(id);
  await (user, posts).wait;
}
''');
  }

  void test_distinct_receivers_same_field_name_are_clean() async {
    await assertNoDiagnostics('''
class Item {
  int id = 0;
  Future<void> load() async {}
}

Future<int> run(Item a, Item b) async {
  a.load();
  return b.id;
}
''');
  }

  // A future that is kept and awaited further down runs alongside the code in
  // between on purpose: that may read the same state, but not change it.

  void test_reading_state_alongside_a_kept_future_is_clean() async {
    await assertNoDiagnostics('''
class Server {
  int port = 0;

  Future<void> serve() async {}
}

Future<int> run(Server server) async {
  final serving = server.serve();
  final port = server.port;
  print(server.port);
  await Future.wait([serving]);
  return port;
}
''');
  }

  void test_changing_state_alongside_a_kept_future_fires() async {
    final source = '''
class User {
  String name = '';
}

Future<void> save(User user) async {}

Future<void> run(User user) async {
  final saving = save(user);
  user.name = 'b';
  await saving;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('save(user);'), 'save(user)'.length),
    ]);
  }

  void test_reading_state_beside_a_future_nobody_awaits_fires() async {
    final source = '''
class Server {
  int port = 0;

  Future<void> serve() async {}
}

Future<int> run(Server server) async {
  final serving = server.serve();
  print(serving);
  return server.port;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('server.serve()'), 'server.serve()'.length),
    ]);
  }

  void test_named_ui_callback_firing_future_is_clean() async {
    await assertNoDiagnostics('''
Future<void> push() async {}
void button({required void Function() onPressed}) => onPressed();

void build() {
  button(onPressed: () {
    push();
  });
}
''');
  }

  void test_awaiting_through_a_continuation_is_awaiting() async {
    await assertNoDiagnostics('''
class Server {
  Future<int> open() async => 0;

  void close() {}
}

Future<int> run(Server server) async {
  final opening = server.open();
  final port = await opening.then((port) => port);
  server.close();
  return port;
}
''');
  }

  void test_change_before_awaiting_through_a_continuation_fires() async {
    final source = '''
class Server {
  Future<int> open() async => 0;

  void close() {}
}

Future<int> run(Server server) async {
  final opening = server.open();
  server.close();
  return await opening.then((port) => port);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('server.open()'), 'server.open()'.length),
    ]);
  }
}
