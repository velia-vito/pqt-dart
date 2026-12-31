import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/duplication_rule.dart';
import 'package:pqt_dart/src/support/duplicate_store.dart';
import 'package:pqt_dart/src/support/fingerprint.dart';
import 'package:test/test.dart'
    show addTearDown, containsAll, expect, greaterThan, isNotEmpty;
import 'package:test_reflective_loader/test_reflective_loader.dart';

/// Parses [content] and returns its fingerprint-relevant tokens.
List<SourceToken> tokensOf(String content) => extractTokens(
  parseString(content: content, throwIfDiagnostics: false).unit,
);

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DuplicationRuleTest);
  });
}

/// Builds a config for the duplication gate.
PqtConfig dupConfig({
  num limitPercent = 5.0,
  int minTokens = 50,
  bool enabled = true,
}) => PqtConfig.parseYaml('''
gates:
  duplication:
    enabled: $enabled
    limit_percent: $limitPercent
    min_tokens: $minTokens
''');

@reflectiveTest
class DuplicationRuleTest extends AnalysisRuleTest {
  late Directory tempRoot;
  late DuplicateStore store;

  @override
  void setUp() {
    tempRoot = Directory.systemTemp.createTempSync('pqt_dup_rule_test');
    addTearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });
    store = DuplicateStore(tempRoot.path);
    rule = DuplicationRule(dupConfig(), store);
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(DuplicationRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  /// Records [content] into the store as ANOTHER file's fingerprint. The
  /// file is written to disk under the temp root so store reloads can
  /// rescan it (harness paths for the analyzed file are fake — they do
  /// not exist on the real file system).
  void _recordOtherFile(String content, {int minTokens = 6}) {
    final path = '${tempRoot.path}/other.dart';
    File(path).writeAsStringSync(content);
    store.recordFile(
      path: path,
      tokens: tokensOf(content),
      minTokens: minTokens,
      content: content,
    );
  }

  // ---------------------------------------------------------------------
  // Duplicated-token share per file (PLAN section 2): k-gram token
  // fingerprints (k = `duplication.min_tokens`, default 50) matched
  // across files through the `.pqt-cache/` store; a token is duplicated
  // when a k-gram window covering it occurs in another recorded file
  // (cross-file clone) or more than once within the file itself
  // (in-file repeat). Clones shorter than min_tokens are invisible by
  // design (idiom noise). Comments and EOF are not tokens (the analyzer
  // chain skips comments; EOF's empty lexeme would match everywhere).
  // The share = duplicated tokens / total tokens * 100; the gate fires
  // when the share EXCEEDS `duplication.limit_percent` (default 5.0),
  // reported once per file at the first duplicated token.
  //
  // Interpretation note: "global duplicated-token share" (PLAN §2) is
  // read as the file's share of tokens whose clones are matched
  // GLOBALLY (across the project's fingerprints) — diagnostics stay
  // file-local and actionable, consistent with every other gate.
  // ---------------------------------------------------------------------

  void test_in_file_duplicate_region_fires() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
  compute(1, 2);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('compute(1'), 'compute'.length),
    ]);
  }

  void test_unique_regions_are_clean() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
  compute(3, 4);
}
''');
  }

  // Cross-file matching through the store.

  void test_cross_file_duplicate_fires() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    // FINDING (G1/P3 re-pin): the old pin anchored at the `compute`
    // call site (offset 44): under name-hashed grams the only match was
    // the 7-token call run. Identifier erasure (fingerprint format 2)
    // makes f's header `void <id> ( ) { <id>` match the other file's
    // `void <id> ( ) { <id>` too, so the FIRST duplicated token is f's
    // `void` (offset 31) and the share is 12/24 = 50.0%.
    await assertDiagnostics(source, [
      lint(source.indexOf('void f'), 'void'.length),
    ]);
  }

  // T8 counterpart naming: a cross-file region names the counterpart
  // files from the store (`; also in ...`); the {3} template slot keeps
  // its shape and single-file regions keep the plain form.

  void test_cross_file_region_names_counterpart_file() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    // Same fixture + share as test_cross_file_duplicate_fires (12/24 =
    // 50.0%): the region list now carries the counterpart file name.
    await assertDiagnostics(source, [
      lint(
        source.indexOf('void f'),
        'void'.length,
        messageContainsAll: [
          'Duplicated regions: f (lines 3-4; also in other.dart)',
        ],
      ),
    ]);
  }

  void test_cross_file_regions_list_every_counterpart_file() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    const second = 'void k() { compute(1, 2); print(0); }';
    final secondPath = '${tempRoot.path}/second.dart';
    File(secondPath).writeAsStringSync(second);
    store.recordFile(
      path: secondPath,
      tokens: tokensOf(second),
      minTokens: 6,
      content: second,
    );
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    // Both counterparts are named, sorted alphabetically.
    await assertDiagnostics(source, [
      lint(
        source.indexOf('void f'),
        'void'.length,
        messageContainsAll: [
          'Duplicated regions: f (lines 3-4; also in other.dart, '
              'second.dart)',
        ],
      ),
    ]);
  }

  void test_in_file_regions_carry_no_counterpart_suffix() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
  compute(1, 2);
}
''';
    // The in-file repeat fixture (same as test_in_file_duplicate_region_
    // fires): no store counterpart exists, so the region entry keeps the
    // plain `f (lines 4-5)` form — a `; also in ...` suffix would break
    // this containment pin.
    await assertDiagnostics(source, [
      lint(
        source.indexOf('compute(1'),
        'compute'.length,
        messageContainsAll: ['Duplicated regions: f (lines 4-5)'],
      ),
    ]);
  }

  // filesFor (the store side of the counterpart names), covered through
  // the rule suite per the batch contract (duplicate_store_test.dart is
  // off-limits this batch).

  void test_files_for_lists_the_files_holding_a_gram() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void f'), 'void'.length),
    ]);
    // The analyzed file records itself, so the matched call-run gram is
    // held by BOTH files — filesFor names them.
    final grams = computeGrams(tokensOf(source), 6);
    final holders = {for (final g in grams) ...store.filesFor(g)};
    expect(
      holders,
      containsAll(<String>[
        convertPath(testFilePath),
        '${tempRoot.path}/other.dart',
      ]),
    );
  }

  // Liveness control for the cross-file test: the SAME file is clean
  // when no other fingerprint is recorded.

  void test_same_file_without_other_fingerprint_is_clean() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''');
  }

  // Percentage-math boundaries. FINDING (G1/P3 re-pin): the old pins
  // straddled 29.2% (the 7-token run `compute ( 1 , 2 ) ;` = 7 of 24
  // tokens). Identifier erasure adds the f-header match, so the fixture
  // now measures 12 of 24 tokens = 50.0%; the limits straddle THAT
  // (49 fires, 51 is clean) and the anchor is f's `void` (offset 31).

  void test_fires_just_above_limit_percent() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(limitPercent: 49, minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void f'), 'void'.length),
    ]);
  }

  void test_clean_below_limit_percent() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(limitPercent: 51, minTokens: 6), store));
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''');
  }

  void test_limit_zero_fires_on_any_duplication() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(DuplicationRule(dupConfig(limitPercent: 0, minTokens: 6), store));
    final source = '''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('void f'), 'void'.length),
    ]);
  }

  void test_limit_100_never_fires() async {
    _recordOtherFile('void h() { int q = 0; compute(1, 2); print(0); }');
    _useRule(
      DuplicationRule(dupConfig(limitPercent: 100, minTokens: 6), store),
    );
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''');
  }

  // min_tokens boundary: the 6-token clone is invisible when min_tokens
  // exceeds it.

  void test_clone_shorter_than_min_tokens_is_invisible() async {
    _recordOtherFile(
      'void h() { int q = 0; compute(1, 2); print(0); }',
      minTokens: 20,
    );
    _useRule(DuplicationRule(dupConfig(minTokens: 20), store));
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
}
''');
  }

  void test_file_smaller_than_min_tokens_is_clean() async {
    _useRule(DuplicationRule(dupConfig(), store)); // default min_tokens 50
    await assertNoDiagnostics('void f() {}'); // 6 tokens < 50
  }

  // T8 eviction wiring: a file that shrank below min_tokens has its
  // stale fingerprint evicted on the next analysis — the ghost must not
  // keep counting toward cross-file matches.

  void test_shrunken_file_evicts_its_stale_fingerprint() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 8), store));
    const stale = 'void h() { int q = 0; compute(1, 2); print(0); }';
    final staleTokens = tokensOf(stale);
    final staleGrams = computeGrams(staleTokens, 8);
    expect(staleGrams, isNotEmpty);
    // Pre-record the analyzed file's path with the LONG fingerprint (the
    // ghost stands in for a previous session's cache — the path is fake,
    // so no store reload resurrects it). The path must be the harness-
    // converted one ([convertPath]): that is the form the rule records
    // via context.currentUnit.file.path, and eviction matches on it.
    store.recordFile(
      path: convertPath(testFilePath),
      tokens: staleTokens,
      minTokens: 8,
      content: stale,
    );
    expect(store.fileCountFor(staleGrams.first), greaterThan(0));
    // The file is now SHORT (6 tokens < 8): the rule evicts the ghost
    // instead of fingerprinting it.
    await assertNoDiagnostics('void f() {}');
    expect(store.fileCountFor(staleGrams.first), 0);
  }

  // Comments are not tokens: identical comment blocks must NOT create
  // duplicates (the analyzer's chain skips them; extractTokens guards).

  void test_identical_comments_do_not_count() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    await assertNoDiagnostics('''
/* compute ( 1 , 2 ) ; */
/* compute ( 1 , 2 ) ; */
void f() {
  print(0);
}
''');
  }

  // Only duplication that can be removed counts: copied control flow and
  // renamed copies fire, code that Dart or a supertype dictates does not.

  void test_renamed_straight_line_copy_fires() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 25), store));
    final source = '''
int g(int a) => a;

int f(int a, int b) {
  final c = g(a);
  final d = g(b);
  return c + d;
}

int h(int x, int y) {
  final p = g(x);
  final q = g(y);
  return p + q;
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('int f'),
        'int'.length,
        messageContainsAll: ['f (lines 3-7), h (lines 9-13)'],
      ),
    ]);
  }

  void test_same_shape_with_other_wiring_is_clean() async {
    // As above, but `h` passes its values on differently.
    _useRule(DuplicationRule(dupConfig(minTokens: 25), store));
    await assertNoDiagnostics('''
int g(int a) => a;

int f(int a, int b) {
  final c = g(a);
  final d = g(b);
  return c + d;
}

int h(int x, int y) {
  final p = g(x);
  final q = g(p);
  return y + p;
}
''');
  }

  void test_same_control_flow_with_other_wiring_fires() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 25), store));
    final source = '''
int f(int a, int b) {
  if (a > b) return a - b;
  return a;
}

int h(int x, int y) {
  if (y > x) return x - y;
  return y;
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('int f'),
        'int'.length,
        messageContainsAll: ['f (lines 1-4), h (lines 6-9)'],
      ),
    ]);
  }

  void test_data_type_members_are_clean() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 6), store));
    await assertNoDiagnostics('''
class A {
  const A({required this.x, this.y});
  final int x;
  final int? y;
  Map<String, Object?> toJson() => {'x': x, if (y != null) 'y': y};
  @override
  bool operator ==(Object other) => other is A && other.x == x;
  @override
  int get hashCode => x.hashCode;
}

class B {
  const B({required this.x, this.y});
  final int x;
  final int? y;
  Map<String, Object?> toJson() => {'x': x, if (y != null) 'y': y};
  @override
  bool operator ==(Object other) => other is B && other.x == x;
  @override
  int get hashCode => x.hashCode;
}
''');
  }

  void test_override_signatures_are_clean() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 8), store));
    await assertNoDiagnostics('''
abstract class Base {
  int run(int times, String name, {required bool isLast});
}

class A extends Base {
  @override
  int run(int times, String name, {required bool isLast}) => times;
}

class B extends Base {
  @override
  int run(int times, String name, {required bool isLast}) => name.length;
}
''');
  }

  void test_copied_override_body_fires() async {
    _useRule(DuplicationRule(dupConfig(minTokens: 8), store));
    final source = '''
abstract class Base {
  int run(int times);
}

class A extends Base {
  @override
  int run(int times) {
    if (times > 9) return times - 9;
    return times;
  }
}

class B extends Base {
  @override
  int run(int count) {
    if (count > 9) return count - 9;
    return count;
  }
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('{\n    if'),
        1,
        messageContainsAll: ['run (lines 7-10)', 'run (lines 15-18)'],
      ),
    ]);
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(DuplicationRule(dupConfig(enabled: false, minTokens: 6), store));
    await assertNoDiagnostics('''
void compute(int a, int b) {}

void f() {
  compute(1, 2);
  compute(1, 2);
}
''');
  }
}
