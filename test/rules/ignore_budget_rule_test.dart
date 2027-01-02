import 'package:pqt_dart/src/rules/ignore_budget_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(IgnoreBudgetRuleTest);
  });
}

@reflectiveTest
class IgnoreBudgetRuleTest extends PqtRuleTest {
  IgnoreBudgetRuleTest() : super('ignore_budget', IgnoreBudgetRule.new);

  void test_pqt_ignore_comment_fires_at_limit_zero() async {
    use('limit: 0');
    await assertFires('''
// ignore: pqt_dart/pqt_nesting
void f() {}
''', 'void');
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
    use('limit: 0, pqt_only: false');
    await assertFires('''
// ignore: unused_local_variable
void f() {}
''', 'void');
  }

  void test_doc_comment_mentioning_ignore_is_clean() async {
    await assertNoDiagnostics('''
/// Documents `// ignore: pqt_dart/pqt_nesting`.
void f() {}
''');
  }

  void test_ignore_for_file_is_counted() async {
    use('limit: 0');
    await assertFires('''
// ignore_for_file: pqt_dart/pqt_nesting
void f() {}
''', 'void');
  }

  void test_limit_allows_up_to_budget() async {
    use('limit: 1');
    await assertNoDiagnostics('''
// ignore: pqt_dart/pqt_nesting
void f() {}
''');
  }
}
