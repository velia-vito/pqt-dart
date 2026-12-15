import 'package:analyzer/error/error.dart';
import 'package:analyzer/src/diagnostic/diagnostic.dart'
    as diag; // ignore: implementation_imports
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/debt_markers_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DebtMarkersRuleTest);
  });
}

/// Builds a config that sets only the debt-markers limit.
PqtConfig debtConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  debt_markers:
    limit: $limit
''');

/// Builds a config that disables the debt-markers gate. The [limit] keeps
/// a firing-capable value so the disabled test is not vacuous (the rule
/// would report everything at that limit if enabled).
PqtConfig debtConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  debt_markers:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class DebtMarkersRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = DebtMarkersRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(DebtMarkersRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(DebtMarkersRule(debtConfigWithLimit(limit)));

  // The analyzer CORE has a built-in TodoFinder that reports every
  // TODO/FIXME/HACK/UNDONE comment as an info diagnostic. These fixtures
  // intentionally contain the markers, so the built-in codes join the
  // default ignored set for this suite (NOTES.md).

  @override
  List<DiagnosticCode> get ignoredDiagnosticCodes => [
    ...super.ignoredDiagnosticCodes,
    diag.todo,
    diag.fixme,
    diag.hack,
    diag.undone,
  ];

  // ---------------------------------------------------------------------
  // Counts COMMENTS containing the uppercase markers TODO, FIXME, HACK or
  // XXX (case-sensitive word-boundary match — the analyzer's own
  // TodoFinder uses the same convention). One comment counts ONCE even
  // with several markers. Reported once per file at the first code token
  // (sloc convention); fires when the count exceeds the limit
  // (`debt_markers`, default 10).
  // ---------------------------------------------------------------------

  void test_eleven_markers_fire_at_default_limit() async {
    _useLimit(10);
    final source = '''
// TODO: one
// TODO: two
// TODO: three
// TODO: four
// TODO: five
// TODO: six
// TODO: seven
// TODO: eight
// TODO: nine
// TODO: ten
// TODO: eleven
int a = 1;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('int a'), 'int'.length),
    ]);
  }

  void test_ten_markers_are_clean_at_limit_10() async {
    _useLimit(10);
    await assertNoDiagnostics('''
// TODO: one
// TODO: two
// TODO: three
// TODO: four
// TODO: five
// TODO: six
// TODO: seven
// TODO: eight
// TODO: nine
// TODO: ten
int a = 1;
''');
  }

  // All four markers count (XXX is OUR addition — the analyzer's
  // TodoFinder covers TODO/FIXME/HACK/UNDONE only). 4 > 3 fires.

  void test_all_four_markers_count() async {
    _useLimit(3);
    final source = '''
// TODO: a
// FIXME: b
// HACK: c
// XXX: d
int a = 1;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('int a'), 'int'.length),
    ]);
  }

  // Case-sensitive: lowercase/mixed-case mentions are prose, not markers
  // (the analyzer's TodoFinder is case-sensitive too).

  void test_case_sensitive() async {
    _useLimit(1);
    await assertNoDiagnostics('''
// todo: x
// FixMe: y
// hack: z
// xxx: w
int a = 1;
''');
  }

  // Word boundaries: TODOS/hackathon/FIXMEED/XXXXXX contain the marker
  // letters but are not the marker.

  void test_word_boundaries() async {
    _useLimit(1);
    await assertNoDiagnostics('''
// TODOS
// hackathon
// FIXMEED
// XXXXXX
int a = 1;
''');
  }

  // Markers inside STRING literals are string content, not comments.

  void test_string_markers_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
final s = '// TODO: nope';
final t = "/* FIXME: nope */";
int a = 1;
''');
  }

  // Doc comments and block comments count like any other comment:
  // 2 markers > 1 fires.

  void test_doc_and_block_comments_count() async {
    _useLimit(1);
    final source = '''
/// TODO: doc
/* FIXME: block */
int a = 1;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('int a'), 'int'.length),
    ]);
  }

  // One comment with two markers counts ONCE (comment-counting
  // semantics, not occurrence-counting): 1 is clean at limit 1.

  void test_one_comment_with_two_markers_counts_once() async {
    _useLimit(1);
    await assertNoDiagnostics('''
// TODO and FIXME in one
int a = 1;
''');
  }

  // Trailing comments (after the last code token) attach to EOF and must
  // count: 2 markers > 1 fires at the first code token.

  void test_trailing_comments_count() async {
    _useLimit(1);
    final source = '''
int a = 1; // TODO: trailing
// TODO: last line
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('int a'), 'int'.length),
    ]);
  }

  // A comments-only file has NO code token to anchor at. The count must
  // still fire (S7-7 red-team finding: an anchor-null guard silently
  // skipped the whole file -- a gate bypass); the report anchors at the
  // FIRST COMMENT instead. 3 marker comments > 1 (the block comment
  // counts once despite holding HACK and XXX).

  void test_comments_only_file_fires_at_first_comment() async {
    _useLimit(1);
    final source = '''
// TODO one
// FIXME two
/* HACK three
   XXX four */
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('// TODO'), '// TODO one'.length),
    ]);
  }

  // Boundary pair: a comments-only file AT the limit stays quiet, so the
  // fallback anchor does not over-fire.

  void test_comments_only_file_at_boundary_is_quiet() async {
    _useLimit(2);
    await assertNoDiagnostics('''
// TODO one
// FIXME two
''');
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(DebtMarkersRule(debtConfigDisabled(1)));
    await assertNoDiagnostics('''
// TODO: one
// TODO: two
int a = 1;
''');
  }
}
