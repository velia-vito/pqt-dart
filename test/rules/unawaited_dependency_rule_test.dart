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
}
