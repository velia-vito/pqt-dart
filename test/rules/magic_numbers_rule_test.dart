import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/rules/magic_numbers_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(MagicNumbersRuleTest);
  });
}

@reflectiveTest
class MagicNumbersRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MagicNumbersRule();
    super.setUp();
  }

  void test_magic_number_in_expression_fires() async {
    final source = '''
int scale(int x) => x * 42;
''';
    await assertDiagnostics(source, [lint(source.indexOf('42'), '42'.length)]);
  }

  void test_trivial_literals_are_clean() async {
    await assertNoDiagnostics('''
int f(int x) => (x + 1) * 2 - 0 + (-1);
''');
  }

  void test_named_final_and_const_literals_are_clean() async {
    await assertNoDiagnostics('''
int f(int x) {
  const factor = 42;
  final bonus = 7;
  return x * factor + bonus;
}
''');
  }

  void test_double_and_negative_literals_fire() async {
    final source = '''
double scale(double x) => x * 3.14 - 42;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('3.14'), '3.14'.length),
      lint(source.indexOf('42'), '42'.length),
    ]);
  }

  void test_const_literal_and_default_param_are_clean() async {
    await assertNoDiagnostics('''
int f([int limit = 50]) {
  final list = const [10, 20, 30];
  return list.length + limit;
}
''');
  }

  void test_final_constructor_call_initializer_is_clean() async {
    await assertNoDiagnostics('''
Duration timeout() {
  final d = Duration(seconds: 30);
  return d;
}
''');
  }

  void test_test_files_are_not_measured() async {
    final path = '$testPackageTestPath/a_test.dart';
    newFile(path, '''
int f(int x) => x * 42;
''');
    await assertNoDiagnosticsInFile(path);
  }

  void test_magic_number_inside_closure_fires() async {
    final source = '''
void run(void Function() cb) => cb();

int f(int x) {
  run(() {
    x * 42;
  });
  return x;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('42'), '42'.length)]);
  }
}
