import 'package:analyzer/error/error.dart';
import 'package:pqt_dart/src/rules/sloc_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SlocRuleTest);
  });
}

@reflectiveTest
class SlocRuleTest extends PqtRuleTest {
  SlocRuleTest() : super('sloc', SlocRule.new);

  void test_exactly_limit_code_lines_are_clean() async {
    useLimit(3);
    await assertNoDiagnostics('''
void a() {}
void b() {}
void c() {}
''');
  }

  void test_one_more_code_line_violates() async {
    useLimit(3);
    final source = '''
void a() {}
void b() {}
void c() {}
void d() {}
''';
    await assertDiagnostics(source, [lint(source.indexOf('void'), 4)]);
  }

  void test_default_limit_1000_lines_are_clean() async {
    // Default limit is 1000: exactly 1000 code lines is clean. (One
    // assert per test: the framework caches per-file analysis results,
    // so two different contents in one test can go stale.)
    final atLimit = List.generate(1000, (i) => 'void f$i() {}').join('\n');
    await assertNoDiagnostics('$atLimit\n');
  }

  void test_default_limit_1001_lines_violate() async {
    final overLimit = List.generate(1001, (i) => 'void f$i() {}').join('\n');
    final source = '$overLimit\n';
    await assertDiagnostics(source, [lint(source.indexOf('void'), 4)]);
  }

  // ---------------------------------------------------------------------
  // What counts as a line of code.
  // ---------------------------------------------------------------------

  void test_blank_lines_do_not_count() async {
    useLimit(3);
    await assertNoDiagnostics('''
void a() {}

void b() {}

void c() {}
''');
  }

  void test_comment_only_lines_do_not_count() async {
    useLimit(3);
    await assertNoDiagnostics('''
// line comment
void a() {}
/* block comment */
void b() {}
// trailing note below
''');
  }

  void test_trailing_comments_do_not_add_lines() async {
    useLimit(2);
    await assertNoDiagnostics('''
void a() {} // trailing line comment
void b() {} /* trailing block comment */
''');
  }

  void test_raw_string_lines_count_as_code_at_limit() async {
    // `//` and `///` INSIDE a (raw) string are string content, not
    // comments: the string token spans those lines and they count.
    // (One assert per test — the framework caches per-file results.)
    useLimit(4);
    await assertNoDiagnostics("""
String get r => r'''
// inside string
/// inside string
''';
""");
  }

  void test_raw_string_lines_violate_one_over() async {
    useLimit(3);
    final source = """
String get r => r'''
// inside string
/// inside string
''';
""";
    await assertDiagnostics(source, [
      lint(source.indexOf('String'), 'String'.length),
    ]);
  }

  void test_multiline_string_span_counts_each_line() async {
    useLimit(2);
    // One token spanning 3 lines counts as 3 lines of code. (Single-
    // quoted strings cannot span lines in Dart; use triple quotes.)
    final source = """
const s = '''a
b
c''';
""";
    await assertDiagnostics(source, [
      lint(source.indexOf('const'), 'const'.length),
    ]);
  }

  void test_comments_only_file_is_clean() async {
    useLimit(1);
    await assertNoDiagnostics('''
// nothing but comments
/* here */
''');
  }

  void test_disabled_gate_reports_nothing() async {
    use('enabled: false');
    final lines = List.generate(50, (i) => 'void f$i() {}').join('\n');
    await assertNoDiagnostics('$lines\n');
  }

  // ---------------------------------------------------------------------
  // T8-B3: zero-length recovery tokens.
  // ---------------------------------------------------------------------

  void test_zero_length_recovery_token_keeps_count_and_anchor() async {
    // Error-tolerant recovery puts zero-length tokens in the chain
    // (`part of;` recovers with a zero-length STRING at offset 7; probe
    // evidence). The count guard skips them: their `end - 1` points
    // backwards, so the line range would be empty or misattributed.
    // The parse error is expected; the sloc count must stay at the two
    // true code lines (message-pinned) and the diagnostic must anchor
    // at the first code token.
    useLimit(1);
    final source = 'part of;\nvoid b() {}\n';
    await assertDiagnostics(source, [
      error(errorCodeByUniqueName('expected_string_literal')!, 7, 1),
      lint(
        source.indexOf('part'),
        'part'.length,
        messageContainsAll: ['has 2 lines of code, exceeding the limit of 1.'],
      ),
    ]);
  }
}
