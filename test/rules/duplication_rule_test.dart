import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/duplication_rule.dart';
import 'package:pqt_dart/src/support/duplicate_store.dart';
import 'package:pqt_dart/src/support/fingerprint.dart';
import 'package:test/test.dart' show addTearDown;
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
