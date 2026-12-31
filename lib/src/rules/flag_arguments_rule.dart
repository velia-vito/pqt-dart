import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose boolean-parameter count exceeds the configured
/// limits (`flag_arguments.limit`, default 1; optional `positional_limit`
/// and `named_limit` split checks by parameter kind).
///
/// Counting is resolution-based (`isDartCoreBool`): nullable `bool?`,
/// typedef'd booleans, and field formals count; containers and function
/// types do not. `@override` members and `copyWith` are exempt, and named
/// parameters that only fill a field do not count (see [isNamedField]).
/// Primary constructors (Dart 3.13+) are measured like ordinary constructors.
class FlagArgumentsRule extends PqtParameterGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_flag_arguments',
    '{0} has {1} boolean parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Pass fewer boolean flags; consider an enum or separate '
        'functions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  FlagArgumentsRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'flag_arguments',
         code,
         description: 'Boolean parameters (positional and named) per function.',
         config: config,
         check: _checkFlagArguments,
       );
}

/// Counts boolean positional and named parameters and reports when over limit.
void _checkFlagArguments(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final parameters = shape.parameters;
  if (parameters == null || hasImposedParameters(shape.owner)) return;
  final (positional, named) = _countBoolParameters(parameters);
  (gate.rule as PqtParameterGateRule).reportParameterCounts(
    gate,
    shape,
    positional,
    named,
  );
}

/// Counts `(positional, named)` boolean-typed parameters of [parameters].
(int, int) _countBoolParameters(
  /// The parameter list to scan.
  FormalParameterList parameters,
) {
  var positional = 0;
  var named = 0;
  for (final parameter in parameters.parameters) {
    if (isNamedField(parameter)) continue;
    final type = parameter.declaredFragment?.element.type;
    if (type != null && type.isDartCoreBool) {
      if (parameter.isNamed) {
        named++;
      } else {
        positional++;
      }
    }
  }
  return (positional, named);
}
