import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/rules/sync_in_async_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SyncInAsyncRuleTest);
  });
}

@reflectiveTest
class SyncInAsyncRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = SyncInAsyncRule();
    super.setUp();
  }

  void test_sync_io_inside_async_fires() async {
    final source = '''
import 'dart:io';

Future<bool> check(File f) async {
  return f.existsSync();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f.existsSync()'), 'f.existsSync()'.length),
    ]);
  }

  void test_static_sync_io_inside_async_fires() async {
    final source = '''
import 'dart:io';

Future<bool> check() async {
  return FileSystemEntity.isFileSync('a.txt');
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf("FileSystemEntity.isFileSync('a.txt')"),
        "FileSystemEntity.isFileSync('a.txt')".length,
      ),
    ]);
  }

  void test_sync_io_inside_sync_function_is_clean() async {
    await assertNoDiagnostics('''
import 'dart:io';

bool check(File f) => f.existsSync();
''');
  }

  void test_user_sync_method_is_clean() async {
    await assertNoDiagnostics('''
class Cache {
  String getSync() => 'ok';
}

Future<String> load(Cache c) async => c.getSync();
''');
  }

  void test_sync_io_inside_async_star_generator_fires() async {
    final source = '''
import 'dart:io';

Stream<bool> watch(File f) async* {
  yield f.existsSync();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f.existsSync()'), 'f.existsSync()'.length),
    ]);
  }

  void test_sync_io_inside_nested_async_closure_fires() async {
    final source = '''
import 'dart:io';

void schedule(void Function() cb) => cb();

void outer(File f) {
  schedule(() async {
    f.existsSync();
  });
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('f.existsSync()'), 'f.existsSync()'.length),
    ]);
  }
}
