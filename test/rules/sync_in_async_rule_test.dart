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
    // Extend mock dart:io with heavy blocking calls absent from mock_sdk.
    final ioFile = getFile('${sdkRoot.path}/lib/io/io.dart');
    final original = ioFile.readAsStringSync();
    ioFile.writeAsStringSync(
      original.replaceFirst(
        'DateTime lastModifiedSync();',
        'DateTime lastModifiedSync();\n  String readAsStringSync();',
      ),
    );
  }

  void test_heavy_sync_io_inside_async_fires() async {
    final source = '''
import 'dart:io';

Future<String> read(File f) async {
  return f.readAsStringSync();
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('f.readAsStringSync()'),
        'f.readAsStringSync()'.length,
      ),
    ]);
  }

  void test_fast_metadata_sync_calls_are_clean() async {
    await assertNoDiagnostics('''
import 'dart:io';

Future<bool> check(File f) async {
  final a = f.existsSync();
  final b = FileSystemEntity.isFileSync('a.txt');
  final c = f.statSync();
  return a && b && c != f.statSync();
}
''');
  }

  void test_sync_io_inside_sync_function_is_clean() async {
    await assertNoDiagnostics('''
import 'dart:io';

String read(File f) => f.readAsStringSync();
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

Stream<String> watch(File f) async* {
  yield f.readAsStringSync();
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('f.readAsStringSync()'),
        'f.readAsStringSync()'.length,
      ),
    ]);
  }

  void test_test_files_are_not_measured() async {
    final path = '$testPackageTestPath/a_test.dart';
    newFile(path, '''
import 'dart:io';

Future<String> f() async => File('a').readAsStringSync();
''');
    await assertNoDiagnosticsInFile(path);
  }

  void test_sync_io_inside_nested_async_closure_fires() async {
    final source = '''
import 'dart:io';

void schedule(void Function() cb) => cb();

void outer(File f) {
  schedule(() async {
    f.readAsStringSync();
  });
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('f.readAsStringSync()'),
        'f.readAsStringSync()'.length,
      ),
    ]);
  }
}
