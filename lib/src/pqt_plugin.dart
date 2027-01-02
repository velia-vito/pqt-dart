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

/// The pqt_dart analyzer plugin: all quality gates as warning rules.
class PqtDartPlugin extends Plugin {
  @override
  String get name => 'pqt_dart';

  @override
  void register(PluginRegistry registry) =>
      _rules().forEach(registry.registerWarningRule);
}

/// Every rule, and the one that reports unusable settings.
List<AbstractAnalysisRule> _rules() => [
  ArgumentCountRule(),
  CognitiveComplexityRule(),
  CouplingRule(),
  CyclomaticComplexityRule(),
  HalsteadVolumeRule(),
  MaintainabilityIndexRule(),
  StatementCountRule(),
  CallNestingRule(),
  ClassCohesionRule(),
  ClassSlocRule(),
  DuplicationRule(),
  NestingRule(),
  ResponseForClassRule(),
  SlocRule(),
  AwaitInLoopRule(),
  SyncInAsyncRule(),
  UnawaitedDependencyRule(),
  DebtMarkersRule(),
  DocCommentRule(),
  FlagArgumentsRule(),
  IgnoreBudgetRule(),
  MagicNumbersRule(),
  SwallowedErrorsRule(),
  ConfigErrorRule(),
];
