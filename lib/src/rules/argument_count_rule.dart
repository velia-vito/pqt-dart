import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose total formal-parameter count — required, optional
/// positional, and named — exceeds the configured limit
/// (`argument_count.limit`, default 5).
///
/// Getters and setters never report: a getter has no formal parameters and a
/// setter's single value parameter sits exactly at any limit ≥ 1. Nested
/// named functions are measured independently.
///
/// `@override` members are EXEMPT (T8-B3 adjudication): an override's
/// parameter list is dictated by the base-class signature, so gating it
/// would demand an API change the override cannot make on its own.
///
/// Parameter lists never fold into an enclosing function, so EVERY function
/// expression is gated on its own parameters, wherever it appears — unlike
/// the other function gates, no standalone-only restriction applies. The
/// diagnostic for one points at the whole expression.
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

  /// Creates the rule with an optional injected configuration.
  ArgumentCountRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'argument_count',
         code,
         description: 'Positional + named parameters per function.',
         config: config,
         check: _checkArgumentCount,
       );

  @override
  bool get measuresEveryExpression => true;
}

/// Reports parameter lists whose total count exceeds the limit.
void _checkArgumentCount(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  if (hasOverrideAnnotation(shape.owner)) return;
  final parameters = shape.parameters;
  if (parameters == null) return;
  final count = parameters.parameters.length;
  if (count <= gate.limit) return;
  reportFunctionMetric(gate, shape, count);
}
