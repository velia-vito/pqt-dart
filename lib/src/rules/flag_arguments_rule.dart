import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose count of boolean-typed parameters (positional
/// AND named) exceeds the configured limit (`flag_arguments.limit`,
/// default 1).
///
/// Counting is resolution-based (family convention): a parameter counts
/// when its RESOLVED element type is core `bool`. The `isDartCoreBool`
/// semantics (probe-verified, NOTES.md):
///
/// * Nullable `bool?` COUNTS — a nullable boolean is still a flag.
/// * Typedef'd booleans (`typedef Flag = bool`) COUNT: the resolved type
///   is bool.
/// * Field formals (`C(this.enabled)`) count through the field's type.
/// * Container parameters (`List<bool>`, `Map<String, bool>`) and
///   function types (`bool Function()`) do NOT count: the parameter type
///   is not bool. Untyped parameters resolve to InvalidType and never
///   count.
///
/// Scope = the function family: top-level functions, methods (setters
/// included), constructors and standalone function expressions. Local
/// functions are declarations and measure on their own; closures nested
/// inside named declarations are never measured separately -- their
/// parameters do NOT count toward the enclosing declaration either
/// (locked by test_nested_closure_folds_away).
///
/// `@override` members are EXEMPT (T8-B3 adjudication): an override's
/// parameter list is dictated by the base-class signature, so gating
/// which bools it carries would demand an API change the override
/// cannot make on its own.

/// The standard lint `avoid_positional_boolean_parameters` covers
/// positional bools only; this gate adds named parameters and a count
/// limit (README notes the official lint).
///
/// Report location: family convention — the function/method name token,
/// the constructor's errorRange (starts at the class name), the whole
/// expression for standalone closures.
class FlagArgumentsRule extends PqtFunctionRule {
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
         description: 'Boolean parameters (positional + named) per function.',
         config: config,
         check: _checkFlagArguments,
       );
}

/// Reports functions whose boolean-parameter count exceeds the limit.
void _checkFlagArguments(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final parameters = shape.parameters;
  if (parameters == null) return;
  if (hasOverrideAnnotation(shape.owner)) return;
  final count = _countBoolParameters(parameters);
  if (count <= gate.limit) return;
  reportFunctionMetric(gate, shape, count);
}

/// Counts the boolean-typed parameters of [parameters] - the gate's
/// measured quantity.
int _countBoolParameters(
  /// The parameter list to scan.
  FormalParameterList parameters,
) {
  var count = 0;
  for (final parameter in parameters.parameters) {
    final type = parameter.declaredFragment?.element.type;
    if (type != null && type.isDartCoreBool) count++;
  }
  return count;
}
