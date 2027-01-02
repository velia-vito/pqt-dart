import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import 'function_gate.dart';

/// Reports functions with a higher [cyclomaticComplexity] than the limit
/// (`cyclomatic_complexity`, default 10). Closures count toward the function around
/// them.
class CyclomaticComplexityRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cyclomatic_complexity',
    '{0} has a cyclomatic complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its decisions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  CyclomaticComplexityRule([PqtConfig? config])
    : super(
        'cyclomatic_complexity',
        code,
        description: 'Cyclomatic complexity per function.',
        config: config,
        check: bodyCheck(cyclomaticComplexity),
      );
}
