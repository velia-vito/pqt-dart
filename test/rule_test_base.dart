import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';

export 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
export 'package:test_reflective_loader/test_reflective_loader.dart';

/// Runs one rule on small sources.
///
/// Each test can analyze one source: the analyzer remembers the result by path,
/// so a second one in the same test would get the first one's.
abstract class PqtRuleTest extends AnalysisRuleTest {
  /// Creates tests for the rule of [gate].
  PqtRuleTest(this.gate, this.create);

  /// Key of the gate in the settings.
  final String gate;

  /// Creates the rule with settings, or with the defaults.
  final AnalysisRule Function([PqtConfig? config]) create;

  @override
  void setUp() {
    rule = create();
    super.setUp();
  }

  /// Runs [rule] from now on.
  void useRule(AnalysisRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  /// Runs the rule with [settings] for its gate, such as `limit: 3`.
  void use(String settings) =>
      useRule(create(PqtConfig.parseYaml('gates:\n  $gate: {$settings}\n')));

  /// Runs the rule with [limit].
  void useLimit(int limit) => use('limit: $limit');

  /// Asserts one report at the first [anchor] in [source], with a message that
  /// [says] all of this.
  Future<void> assertFires(
    String source,
    String anchor, {
    List<Pattern> says = const [],
  }) => assertDiagnostics(source, [
    lint(source.indexOf(anchor), anchor.length, messageContainsAll: says),
  ]);

  /// Asserts that [source] measures no more than [value].
  Future<void> assertAtMost(int value, String source) {
    useLimit(value);
    return assertNoDiagnostics(source);
  }

  /// Asserts that [source] measures at least [value], reported at [anchor].
  Future<void> assertAtLeast(int value, String source, String anchor) {
    useLimit(value - 1);
    return assertFires(source, anchor);
  }
}
