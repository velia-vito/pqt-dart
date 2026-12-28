import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/ignore_budget_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(IgnoreBudgetRuleTest);
  });
}

@reflectiveTest
class IgnoreBudgetRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = IgnoreBudgetRule();
    super.setUp();
  }

  void _useConfig(String yaml) {
    final next = IgnoreBudgetRule(PqtConfig.parseYaml(yaml));
    rule = next;
    Registry.ruleRegistry.registerLintRule(next);
  }

  void test_pqt_ignore_comment_fires_at_limit_zero() async {
    _useConfig('''
gates:
  ignore_budget:
    limit: 0
''');
    final source = '''
// ignore: pqt_dart/pqt_nesting
void f() {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_default_limit_allows_small_escape_hatch() async {
    await assertNoDiagnostics('''
// ignore: pqt_dart/pqt_nesting
void f() {}
''');
  }

  void test_non_pqt_ignore_is_clean_when_pqt_only_true() async {
    await assertNoDiagnostics('''
// ignore: unused_local_variable
void f() {
  var x = 1;
}
''');
  }

  void test_non_pqt_ignore_fires_when_pqt_only_false() async {
    _useConfig('''
gates:
  ignore_budget:
    limit: 0
    pqt_only: false
''');
    final source = '''
// ignore: unused_local_variable
void f() {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_doc_comment_mentioning_ignore_is_clean() async {
    await assertNoDiagnostics('''
/// Documents `// ignore: pqt_dart/pqt_nesting`.
void f() {}
''');
  }

  void test_ignore_for_file_is_counted() async {
    _useConfig('''
gates:
  ignore_budget:
    limit: 0
''');
    final source = '''
// ignore_for_file: pqt_dart/pqt_nesting
void f() {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_limit_allows_up_to_budget() async {
    _useConfig('''
gates:
  ignore_budget:
    limit: 1
''');
    await assertNoDiagnostics('''
// ignore: pqt_dart/pqt_nesting
void f() {}
''');
  }
}
