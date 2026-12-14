import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/config_store.dart';
import 'package:pqt_dart/src/rules/config_error_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ConfigErrorRuleTest);
  });
}

/// A [ConfigStore] that always yields [result], for any root.
class _StubStore extends ConfigStore {
  _StubStore(this.result);

  final ConfigResult result;

  @override
  ConfigResult load(String rootPath) => result;
}

/// Builds a broken-config result carrying [errorMessage].
ConfigResult brokenResult(String message) =>
    ConfigResult(config: PqtConfig.defaults(), errorMessage: message);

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
      'malformed YAML in pqt_dart.yaml: mapping values are not allowed here';

  void test_broken_config_reports_at_first_code_token() async {
    _useRule(ConfigErrorRule(_StubStore(brokenResult(_message))));
    final source = '''
void main() {}
''';
    // The lint sits at the first code token ('void').
    await assertDiagnostics(source, [
      lint(source.indexOf('void'), 'void'.length),
    ]);
  }

  void test_healthy_config_is_quiet() async {
    _useRule(
      ConfigErrorRule(_StubStore(ConfigResult(config: PqtConfig.defaults()))),
    );
    await assertNoDiagnostics('''
void main() {}
''');
  }

  void test_missing_config_file_is_quiet() async {
    // The default rule instance uses the process-wide store; the test
    // package has no pqt_dart.yaml, which is normal and error-free.
    await assertNoDiagnostics('''
void main() {}
''');
  }

  void test_file_without_code_reports_at_offset_zero() async {
    _useRule(ConfigErrorRule(_StubStore(brokenResult(_message))));
    // A comment-only file has no code token; the error still surfaces.
    await assertDiagnostics(
      '''
// A comment-only file has no code token.
''',
      [lint(0, 0)],
    );
  }
}
