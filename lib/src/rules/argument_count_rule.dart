import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose formal-parameter count exceeds the configured
/// limits (`argument_count.limit`, default 5; optional `positional_limit`
/// and `named_limit` split checks by parameter kind).
///
/// Getters and setters never report. `@override` members and `copyWith` are
/// exempt, and named parameters that only fill a field do not count (see
/// [isNamedField]).
/// Primary constructors (Dart 3.13+) and every function expression are
/// measured on their own parameters.
class ArgumentCountRule extends PqtParameterGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_argument_count',
    '{0} declares {1} parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Group related parameters into a parameter object, or split the '
        'function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  ArgumentCountRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'argument_count',
         code,
         description: 'Positional and named parameters per function.',
         config: config,
         check: _checkArgumentCount,
       );

  @override
  bool get measuresEveryExpression => true;
}

/// Counts positional and named parameters and reports when over limit.
void _checkArgumentCount(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  if (hasImposedParameters(shape.owner)) return;
  final parameters = shape.parameters;
  if (parameters == null) return;
  var positional = 0;
  var named = 0;
  for (final param in parameters.parameters) {
    if (isNamedField(param)) continue;
    if (param.isNamed) {
      named++;
    } else {
      positional++;
    }
  }
  (gate.rule as PqtParameterGateRule).reportParameterCounts(
    gate,
    shape,
    positional,
    named,
  );
}
