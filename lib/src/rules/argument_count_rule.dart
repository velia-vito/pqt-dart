import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions with more parameters than the limit (`argument_count`,
/// default 5). Every closure is measured on its own; see [parameterCheck] for the
/// parameters that do not count.
class ArgumentCountRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_argument_count',
    '{0} declares {1} parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Group related parameters into a parameter object, or split the '
        'function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  ArgumentCountRule([PqtConfig? config])
    : super(
        'argument_count',
        code,
        description: 'Positional and named parameters per function.',
        config: config,
        check: parameterCheck((_) => true),
        measuresClosures: true,
      );
}
