import 'package:analyzer/error/error.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/config_store.dart';
import 'package:pqt_dart/src/rules/config_error_rule.dart';
import 'package:test/test.dart' show expect, hasLength;
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ConfigErrorRuleTest);
  });
}

/// A [ConfigStore] that always yields [result], for any root.
class _StubStore extends ConfigStore {
  /// Creates a store that yields [result] from every [load].
  _StubStore(this.result);

  /// The outcome every [load] returns.
  final ConfigResult result;

  @override
  ConfigResult load(String rootPath) => result;
}

/// Builds a broken-config result carrying [errorMessage].
ConfigResult _brokenResult(String errorMessage) =>
    ConfigResult(config: PqtConfig.defaults(), errorMessage: errorMessage);

/// T8-B3 once-per-run semantics for [ConfigErrorRule]: the config error
/// fires EXACTLY ONCE per analysis run (rule-level latch), at the first
/// code token of the first unit the run reaches; a healthy config stays
/// quiet. Message text is the frozen T7 template.
@reflectiveTest
class ConfigErrorRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = ConfigErrorRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(ConfigErrorRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  static const String _message =
      'gates.cognitive.limit in pqt_dart.yaml must be a positive integer';

  // ---------------------------------------------------------------------
  // Once per run, with the deterministic anchor and the frozen message
  // ---------------------------------------------------------------------

  void test_broken_config_fires_once_at_first_code_token() async {
    _useRule(ConfigErrorRule(_StubStore(_brokenResult(_message))));
    final source = '''
void main() {}
''';
    // The single diagnostic sits at the first code token ('void') and
    // carries the config error through the frozen T7 template.
    await assertDiagnostics(source, [
      lint(
        source.indexOf('void'),
        'void'.length,
        messageContainsAll: ['Invalid pqt_dart.yaml', _message],
      ),
    ]);
  }

  void test_file_without_code_reports_at_offset_zero() async {
    _useRule(ConfigErrorRule(_StubStore(_brokenResult(_message))));
    // A comment-only file has no code token; the run's single report
    // still surfaces, anchored at offset 0.
    await assertDiagnostics(
      '''
// A comment-only file has no code token.
''',
      [lint(0, 0)],
    );
  }

  // ---------------------------------------------------------------------
  // Once per RUN -- not once per unit (T8-B3 latch)
  // ---------------------------------------------------------------------

  void test_broken_config_does_not_repeat_across_units() async {
    _useRule(ConfigErrorRule(_StubStore(_brokenResult(_message))));
    final otherPath = '$testPackageLibPath/other.dart';
    newFile(otherPath, '''
void helper() {}
''');
    // The entry file imports the second one, so a SINGLE resolution run
    // visits BOTH compilation units. The latch gives the run exactly one
    // report: whichever unit the driver reaches first claims the slot,
    // the other unit stays quiet (T8-B3: no per-unit repetition). Which
    // unit wins is driver-internal order (probe evidence: the eager pass
    // may reach the imported file first), so the assertion is
    // order-agnostic -- exactly ONE pqt_config_error across both units.
    final entry = '''
import 'other.dart';

void main() {
  helper();
}
''';
    testFile.writeAsStringSync(entry);
    final entryResult = await resolveFile(testFilePath);
    final otherResult = await resolveFile(otherPath);
    final configErrors =
        [...entryResult.diagnostics, ...otherResult.diagnostics]
            .where(
              (d) =>
                  d.diagnosticCode is LintCode &&
                  (d.diagnosticCode as LintCode).lowerCaseName ==
                      'pqt_config_error',
            )
            .toList();
    expect(configErrors, hasLength(1));
  }

  // ---------------------------------------------------------------------
  // Healthy config: quiet
  // ---------------------------------------------------------------------

  void test_healthy_config_is_quiet() async {
    _useRule(
      ConfigErrorRule(_StubStore(ConfigResult(config: PqtConfig.defaults()))),
    );
    await assertNoDiagnostics('''
void main() {}
''');
  }
}
