import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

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
    registry.registerWarningRule(ArgumentCountRule());
    registry.registerWarningRule(AwaitInLoopRule());
    registry.registerWarningRule(CallNestingRule());
    registry.registerWarningRule(ClassCohesionRule());
    registry.registerWarningRule(CognitiveComplexityRule());
    registry.registerWarningRule(CouplingRule());
    registry.registerWarningRule(CyclomaticComplexityRule());
    registry.registerWarningRule(DebtMarkersRule());
    registry.registerWarningRule(DocCommentRule());
    registry.registerWarningRule(DuplicationRule());
    registry.registerWarningRule(FlagArgumentsRule());
    registry.registerWarningRule(HalsteadVolumeRule());
    registry.registerWarningRule(MaintainabilityIndexRule());
    registry.registerWarningRule(NestingRule());
    registry.registerWarningRule(ResponseForClassRule());
    registry.registerWarningRule(SlocRule());
    registry.registerWarningRule(StatementCountRule());
    registry.registerWarningRule(SwallowedErrorsRule());
    // Infrastructure, not a gate: surfaces an unusable pqt_dart.yaml.
    registry.registerWarningRule(ConfigErrorRule());
  }
}
