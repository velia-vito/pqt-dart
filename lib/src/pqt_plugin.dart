import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'rules/argument_count_rule.dart';
import 'rules/cognitive_complexity_rule.dart';
import 'rules/cyclomatic_complexity_rule.dart';
import 'rules/nesting_rule.dart';
import 'rules/statement_count_rule.dart';

/// The [Plugin] implementation that registers every pqt_dart gate.
class PqtDartPlugin extends Plugin {
  @override
  String get name => 'pqt_dart';

  @override
  void register(PluginRegistry registry) {
    registry.registerWarningRule(ArgumentCountRule());
    registry.registerWarningRule(CognitiveComplexityRule());
    registry.registerWarningRule(CyclomaticComplexityRule());
    registry.registerWarningRule(NestingRule());
    registry.registerWarningRule(StatementCountRule());
  }
}
