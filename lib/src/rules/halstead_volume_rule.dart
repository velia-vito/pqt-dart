import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports functions with a higher [halsteadVolume] than the limit
/// (`halstead_volume`, default 1000).
class HalsteadVolumeRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_halstead_volume',
    '{0} has Halstead volume {1}, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  HalsteadVolumeRule([PqtConfig? config])
    : super(
        'halstead_volume',
        code,
        description: 'Halstead volume per function.',
        config: config,
        check: _checkVolume,
      );
}

/// Reports [shape] when its volume is over the limit.
void _checkVolume(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) {
  final volume = halsteadVolume(shape.owner);
  if (volume > gate.limit) {
    reportFunction(gate, shape, volume.toStringAsFixed(2));
  }
}
