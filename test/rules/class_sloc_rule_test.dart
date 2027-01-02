import 'package:pqt_dart/src/rules/class_sloc_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ClassSlocRuleTest);
  });
}

@reflectiveTest
class ClassSlocRuleTest extends PqtRuleTest {
  ClassSlocRuleTest() : super('class_sloc', ClassSlocRule.new);

  void test_class_over_limit_violates() async {
    useLimit(3);
    await assertFires('''
class Big {
  int a = 1;
  int b = 2;
  int c = 3;
}
''', 'Big');
  }

  void test_class_at_limit_is_clean() async {
    useLimit(5);
    await assertNoDiagnostics('''
class Small {
  int a = 1;
  int b = 2;
  int c = 3;
}
''');
  }

  void test_blank_and_comment_lines_excluded() async {
    useLimit(3);
    await assertNoDiagnostics('''
class Commented {
  // comment

  /// doc
  int a = 1;
}
''');
  }

  void test_enum_and_extension_are_measured() async {
    useLimit(2);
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
