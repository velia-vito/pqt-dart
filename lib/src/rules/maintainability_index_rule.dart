import 'dart:math' as math;

import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports functions whose maintainability index is BELOW the limit
/// (`maintainability_index`, default 40); a high index is good. It runs from 0 to
/// 100 and combines three other measures of the function, the Halstead volume V,
/// the cyclomatic complexity G and the lines of code S:
///
/// ```
/// MI = (171 - 5.2*ln(V) - 0.23*G - 16.2*ln(S+1)) * 100 / 171
/// ```
class MaintainabilityIndexRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_maintainability_index',
    '{0} has a maintainability index of {1}, below the limit of {2}.',
    correctionMessage: 'Split the function or reduce its size and complexity.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  MaintainabilityIndexRule([PqtConfig? config])
    : super(
        'maintainability_index',
        code,
        description: 'Maintainability index per function.',
        config: config,
        check: _checkIndex,
      );
}

/// Reports [shape] when its index is below the limit.
void _checkIndex(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) {
  final (:owner, :body, parameters: _, name: _) = shape;
  final unit = gate.context.currentUnit?.unit;
  final volume = halsteadVolume(owner);
  if (body == null || unit == null || volume <= 0) return;
  final index = _indexOf(
    volume,
    cyclomaticComplexity(body),
    codeLineCount(owner, unit),
  );
  if (index < gate.limit) {
    reportFunction(gate, shape, index.toStringAsFixed(2));
  }
}

/// The index of something perfect, before it is scaled.
const double _highest = 171;

/// How much each measure takes off it.
const _weights = (volume: 5.2, complexity: 0.23, lines: 16.2);

/// The top of the scale.
const double _scale = 100;

/// Returns the maintainability index on a scale from 0 to 100.
double _indexOf(
  /// Halstead volume.
  double volume,

  /// Cyclomatic complexity.
  int complexity,

  /// Lines of code.
  int lines,
) {
  final raw =
      _highest -
      _weights.volume * math.log(volume) -
      _weights.complexity * complexity -
      _weights.lines * math.log(lines + 1);
  return (raw * _scale / _highest).clamp(0, _scale).toDouble();
}
