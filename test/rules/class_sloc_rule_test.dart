import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/class_sloc_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ClassSlocRuleTest);
  });
}

PqtConfig classSlocConfig(int limit) => PqtConfig.parseYaml('''
gates:
  class_sloc:
    limit: $limit
''');

@reflectiveTest
class ClassSlocRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = ClassSlocRule();
    super.setUp();
  }

  void _useLimit(int limit) {
    final next = ClassSlocRule(classSlocConfig(limit));
    rule = next;
    Registry.ruleRegistry.registerLintRule(next);
  }

  void test_class_over_limit_violates() async {
    _useLimit(3);
    final source = '''
class Big {
  int a = 1;
  int b = 2;
  int c = 3;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Big'), 'Big'.length),
    ]);
  }

  void test_class_at_limit_is_clean() async {
    _useLimit(5);
    await assertNoDiagnostics('''
class Small {
  int a = 1;
  int b = 2;
  int c = 3;
}
''');
  }

  void test_blank_and_comment_lines_excluded() async {
    _useLimit(3);
    await assertNoDiagnostics('''
class Commented {
  // comment

  /// doc
  int a = 1;
}
''');
  }

  void test_enum_and_extension_are_measured() async {
    _useLimit(2);
    final source = '''
enum Color {
  red,
  green,
}

extension Ext on int {
  int a() => 1;
  int b() => 2;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Color'), 'Color'.length),
      lint(source.indexOf('Ext'), 'Ext'.length),
    ]);
  }
}
