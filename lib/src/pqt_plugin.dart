import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';

import 'rules/argument_count_rule.dart';
import 'rules/await_in_loop_rule.dart';
import 'rules/call_nesting_rule.dart';
import 'rules/class_cohesion_rule.dart';
import 'rules/class_sloc_rule.dart';
import 'rules/cognitive_complexity_rule.dart';
import 'rules/config_error_rule.dart';
import 'rules/coupling_rule.dart';
import 'rules/cyclomatic_complexity_rule.dart';
import 'rules/debt_markers_rule.dart';
import 'rules/doc_comment_rule.dart';
import 'rules/duplication_rule.dart';
import 'rules/flag_arguments_rule.dart';
import 'rules/halstead_volume_rule.dart';
import 'rules/ignore_budget_rule.dart';
import 'rules/magic_numbers_rule.dart';
import 'rules/maintainability_index_rule.dart';
import 'rules/nesting_rule.dart';
import 'rules/response_for_class_rule.dart';
import 'rules/sloc_rule.dart';
import 'rules/statement_count_rule.dart';
import 'rules/swallowed_errors_rule.dart';
import 'rules/sync_in_async_rule.dart';
import 'rules/unawaited_dependency_rule.dart';

/// The [Plugin] implementation that registers every pqt_dart gate.
class PqtDartPlugin extends Plugin {
  @override
  String get name => 'pqt_dart';

  @override
  void register(PluginRegistry registry) {
    _registerAllRules(registry);
  }
}

/// Complexity gate keys, in registration order.
const List<String> _complexityGates = <String>[
  'argument_count',
  'cognitive',
  'coupling',
  'cyclomatic_complexity',
  'halstead_volume',
  'maintainability_index',
  'statement_count',
];

/// Structure gate keys, in registration order.
const List<String> _structureGates = <String>[
  'call_nesting',
  'class_cohesion',
  'class_sloc',
  'duplication',
  'nesting',
  'response_for_class',
  'sloc',
];

/// Hygiene gate keys, in registration order.
const List<String> _hygieneGates = <String>[
  'await_in_loop',
  'sync_in_async',
  'unawaited_dependency',
  'debt_markers',
  'doc_comment',
  'flag_arguments',
  'ignore_budget',
  'magic_numbers',
  'swallowed_errors',
];

/// Registers every pqt_dart warning rule and the config-error diagnostic.
void _registerAllRules(
  /// The plugin registry that receives the rule registrations.
  PluginRegistry registry,
) {
  for (final gate in _complexityGates) {
    registry.registerWarningRule(_complexityRule(gate));
  }
  for (final gate in _structureGates) {
    registry.registerWarningRule(_structureRule(gate));
  }
  for (final gate in _hygieneGates) {
    registry.registerWarningRule(_hygieneRule(gate));
  }
  // Infrastructure, not a gate: surfaces an unusable pqt_dart.yaml.
  registry.registerWarningRule(ConfigErrorRule());
}

/// Builds the complexity gate rule for [gate].
AbstractAnalysisRule _complexityRule(
  /// Canonical complexity gate key.
  String gate,
) => switch (gate) {
  'argument_count' => ArgumentCountRule(),
  'cognitive' => CognitiveComplexityRule(),
  'coupling' => CouplingRule(),
  'cyclomatic_complexity' => CyclomaticComplexityRule(),
  'halstead_volume' => HalsteadVolumeRule(),
  'maintainability_index' => MaintainabilityIndexRule(),
  'statement_count' => StatementCountRule(),
  _ => throw ArgumentError.value(gate, 'gate', 'unknown complexity gate'),
};

/// Builds the structure gate rule for [gate].
AbstractAnalysisRule _structureRule(
  /// Canonical structure gate key.
  String gate,
) => switch (gate) {
  'call_nesting' => CallNestingRule(),
  'class_cohesion' => ClassCohesionRule(),
  'class_sloc' => ClassSlocRule(),
  'duplication' => DuplicationRule(),
  'nesting' => NestingRule(),
  'response_for_class' => ResponseForClassRule(),
  'sloc' => SlocRule(),
  _ => throw ArgumentError.value(gate, 'gate', 'unknown structure gate'),
};

/// Builds the hygiene gate rule for [gate].
AbstractAnalysisRule _hygieneRule(
  /// Canonical hygiene gate key.
  String gate,
) => switch (gate) {
  'await_in_loop' => AwaitInLoopRule(),
  'sync_in_async' => SyncInAsyncRule(),
  'unawaited_dependency' => UnawaitedDependencyRule(),
  'debt_markers' => DebtMarkersRule(),
  'doc_comment' => DocCommentRule(),
  'flag_arguments' => FlagArgumentsRule(),
  'ignore_budget' => IgnoreBudgetRule(),
  'magic_numbers' => MagicNumbersRule(),
  'swallowed_errors' => SwallowedErrorsRule(),
  _ => throw ArgumentError.value(gate, 'gate', 'unknown hygiene gate'),
};
