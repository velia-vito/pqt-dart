import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';

import 'rules/argument_count_rule.dart';
import 'rules/await_in_loop_rule.dart';
import 'rules/call_nesting_rule.dart';
import 'rules/class_cohesion_rule.dart';
import 'rules/cognitive_complexity_rule.dart';
import 'rules/config_error_rule.dart';
import 'rules/coupling_rule.dart';
import 'rules/cyclomatic_complexity_rule.dart';
import 'rules/debt_markers_rule.dart';
import 'rules/doc_comment_rule.dart';
import 'rules/duplication_rule.dart';
import 'rules/flag_arguments_rule.dart';
import 'rules/halstead_volume_rule.dart';
import 'rules/maintainability_index_rule.dart';
import 'rules/nesting_rule.dart';
import 'rules/response_for_class_rule.dart';
import 'rules/sloc_rule.dart';
import 'rules/statement_count_rule.dart';
import 'rules/swallowed_errors_rule.dart';

/// The [Plugin] implementation that registers every pqt_dart gate.
class PqtDartPlugin extends Plugin {
  @override
  String get name => 'pqt_dart';

  @override
  void register(PluginRegistry registry) {
    _registerComplexityGates(registry);
    _registerStructureGates(registry);
    _registerHygieneGates(registry);
  }
}

/// Registers the metric gates that score how hard a declaration is to
/// follow: argument count, the three complexity metrics, coupling,
/// Halstead volume, the maintainability index, and statement count.
void _registerComplexityGates(
  /// The plugin registry that receives the gate registrations.
  PluginRegistry registry,
) {
  _registerWarningRules(registry, [
    ArgumentCountRule(),
    CognitiveComplexityRule(),
    CouplingRule(),
    CyclomaticComplexityRule(),
    HalsteadVolumeRule(),
    MaintainabilityIndexRule(),
    StatementCountRule(),
  ]);
}

/// Registers the gates that score how a declaration is built: call
/// nesting depth, class cohesion, token duplication, nesting depth,
/// response-for-class coverage, and source line count.
void _registerStructureGates(
  /// The plugin registry that receives the gate registrations.
  PluginRegistry registry,
) {
  _registerWarningRules(registry, [
    CallNestingRule(),
    ClassCohesionRule(),
    DuplicationRule(),
    NestingRule(),
    ResponseForClassRule(),
    SlocRule(),
  ]);
}

/// Registers the per-declaration hygiene gates: await placement, debt
/// markers, doc comments, flag arguments, and swallowed errors — plus
/// the infrastructure diagnostic that surfaces an unusable config file.
void _registerHygieneGates(
  /// The plugin registry that receives the gate registrations.
  PluginRegistry registry,
) {
  _registerWarningRules(registry, [
    AwaitInLoopRule(),
    DebtMarkersRule(),
    DocCommentRule(),
    FlagArgumentsRule(),
    SwallowedErrorsRule(),
    // Infrastructure, not a gate: surfaces an unusable pqt_dart.yaml.
    ConfigErrorRule(),
  ]);
}

/// Registers every rule in [rules] as a warning gate on [registry],
/// one registration per rule in list order.
void _registerWarningRules(
  /// The plugin registry that receives the gate registrations.
  PluginRegistry registry,

  /// The rules to register, in the order they should be registered.
  List<AbstractAnalysisRule> rules,
) {
  for (final rule in rules) {
    registry.registerWarningRule(rule);
  }
}
