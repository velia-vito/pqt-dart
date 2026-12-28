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
}
