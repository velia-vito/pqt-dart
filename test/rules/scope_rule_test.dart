// Rule-level tests for the `paths`/`exclude` scope enforcement
// (DECISION 2026-12-15 in NOTES.md): every file-level gate runs only for
// libraries whose DEFINING file is selected by the patterns.
//
// Harness shapes (probe-verified 2026-12-15): package root
// `C:\home\test`, analyzed file `lib\test.dart` -> the relative,
// slash-normalized path the patterns match against is `lib/test.dart`.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/duplication_rule.dart';
import 'package:pqt_dart/src/rules/sloc_rule.dart';
import 'package:pqt_dart/src/support/duplicate_store.dart';
import 'package:pqt_dart/src/support/fingerprint.dart';
import 'package:test/test.dart' show addTearDown;
import 'package:test_reflective_loader/test_reflective_loader.dart';

/// Parses [content] and returns its fingerprint-relevant tokens.
List<SourceToken> tokensOf(String content) => extractTokens(
  parseString(content: content, throwIfDiagnostics: false).unit,
);

/// Renders a YAML list value for the config builder.
String _yamlList(String key, List<String> values) {
  if (values.isEmpty) return '$key: []';
  return '$key:\n${values.map((value) => "  - '$value'").join('\n')}';
}

/// Builds a config with the given scope patterns and a sloc limit of 2.
PqtConfig slocScopeConfig({
  List<String> paths = const [],
  List<String> exclude = const [],
}) => PqtConfig.parseYaml('''
${_yamlList('paths', paths)}
${_yamlList('exclude', exclude)}
gates:
  sloc:
    limit: 2
''');

/// Builds a config with the given scope patterns and a tiny duplication
/// window (the gate defaults otherwise).
PqtConfig dupScopeConfig({
  List<String> paths = const [],
  List<String> exclude = const [],
}) => PqtConfig.parseYaml('''
${_yamlList('paths', paths)}
${_yamlList('exclude', exclude)}
gates:
  duplication:
    min_tokens: 6
''');

// ---------------------------------------------------------------------------
// Sloc: the simplest file-level gate — ideal scope probe.
// ---------------------------------------------------------------------------

@reflectiveTest
class ScopeSlocTest extends AnalysisRuleTest {
  // Five code lines against a limit of 2: fires whenever the gate runs.
  static const _source = '''
void f() {
  var a = 1;
  var b = 2;
  var c = 3;
}
''';

  @override
  void setUp() {
    rule = SlocRule(slocScopeConfig());
    super.setUp();
  }

  void _use({List<String> paths = const [], List<String> exclude = const []}) {
    final scoped = SlocRule(slocScopeConfig(paths: paths, exclude: exclude));
    rule = scoped;
    Registry.ruleRegistry.registerLintRule(scoped);
  }

  // Control: empty pattern lists (the default) select every file — the
  // scope guard must not silence the default path.
  void test_default_scope_fires() async {
    await assertDiagnostics(_source, [
      lint(_source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_paths_selecting_lib_fires() async {
    _use(paths: ['lib']);
    await assertDiagnostics(_source, [
      lint(_source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_paths_not_matching_is_silent() async {
    _use(paths: ['bin']);
    await assertNoDiagnostics(_source);
  }

  void test_exclude_not_matching_fires() async {
    _use(exclude: ['other']);
    await assertDiagnostics(_source, [
      lint(_source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_exclude_matching_is_silent() async {
    _use(exclude: ['lib']);
    await assertNoDiagnostics(_source);
  }

  void test_glob_exclude_is_silent() async {
    _use(exclude: ['**/test.dart']);
    await assertNoDiagnostics(_source);
  }

  void test_glob_paths_not_matching_is_silent() async {
    _use(paths: ['**/*.gen.dart']);
    await assertNoDiagnostics(_source);
  }
}

// ---------------------------------------------------------------------------
// Duplication: the scope guard must skip the WHOLE rule — including the
// fingerprint recording — for out-of-scope files.
// ---------------------------------------------------------------------------

@reflectiveTest
class ScopeDuplicationTest extends AnalysisRuleTest {
  late Directory tempRoot;
  late DuplicateStore store;

  // A self-unique block (no in-file repeat); ~24 tokens against a window
  // of 6, so a cross-file clone makes every window a clone (100% share).
  static const _block = '''
int alphaBravoCharlie() {
  final first = 11111;
  final second = 22222;
  return first + second;
}
''';

  @override
  void setUp() {
    tempRoot = Directory.systemTemp.createTempSync('pqt_scope_dup');
    addTearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });
    store = DuplicateStore(tempRoot.path);
    rule = DuplicationRule(dupScopeConfig(), store);
    super.setUp();
  }

  /// Records [content] as ANOTHER file's fingerprint under the temp root
  /// (harness paths for the analyzed file do not exist on the real FS).
  void _recordOtherFile(String content) {
    final path = '${tempRoot.path}/lib/other.dart';
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
    store.recordFile(
      path: path,
      tokens: tokensOf(content),
      minTokens: 6,
      content: content,
    );
  }

  void _use({List<String> paths = const [], List<String> exclude = const []}) {
    final scoped = DuplicationRule(
      dupScopeConfig(paths: paths, exclude: exclude),
      store,
    );
    rule = scoped;
    Registry.ruleRegistry.registerLintRule(scoped);
  }

  // Control: in scope, the analyzed file duplicates the recorded other
  // file -> cross-file clone -> fires at the first token.
  void test_in_scope_cross_file_fires() async {
    _use(paths: ['lib']);
    _recordOtherFile(_block);
    await assertDiagnostics(_block, [lint(_block.indexOf('int'), 3)]);
  }

  // Out of scope: the rule must not record or query at all, so the
  // identical cross-file clone stays silent.
  void test_out_of_scope_is_silent() async {
    _use(paths: ['nowhere']);
    _recordOtherFile(_block);
    await assertNoDiagnostics(_block);
  }
}

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ScopeSlocTest);
    defineReflectiveTests(ScopeDuplicationTest);
  });
}
