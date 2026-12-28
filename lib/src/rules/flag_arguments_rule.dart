import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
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
/// types do not. `@override` members are exempt. Primary constructors
/// (Dart 3.13+) are measured like ordinary constructors.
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

  /// Positional-limit override captured for the active analysis run.
  int? _positionalLimit;

  /// Named-limit override captured for the active analysis run.
  int? _namedLimit;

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

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = openGateConfig(context, gate);
    _positionalLimit = config?.positionalLimit(gate);
    _namedLimit = config?.namedLimit(gate);
    super.registerNodeProcessors(registry, context);
  }
}

/// Reports functions whose boolean-parameter count exceeds configured limits.
void _checkFlagArguments(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final parameters = shape.parameters;
  if (parameters == null) return;
  if (hasOverrideAnnotation(shape.owner)) return;
  final rule = gate.rule as FlagArgumentsRule;
  final posLimit = rule._positionalLimit;
  final namedLimit = rule._namedLimit;
  final (positional, named) = _countBoolParameters(parameters);
  if (posLimit == null && namedLimit == null) {
    final total = positional + named;
    if (total > gate.limit) reportFunctionMetric(gate, shape, total);
    return;
  }
  if (posLimit != null && positional > posLimit) {
    _reportFlagLimit(gate, shape, '$positional positional', posLimit);
  } else if (namedLimit != null && named > namedLimit) {
    _reportFlagLimit(gate, shape, '$named named', namedLimit);
  }
}

/// Reports a positional- or named-flag violation with its own [limit].
void _reportFlagLimit(
  FunctionGate gate,
  FunctionShape shape,
  String value,
  int limit,
) {
  final name = shape.nameToken?.lexeme ?? 'function';
  final range = shape.sourceRange;
  final token = shape.nameToken;
  final args = <Object>[name, value, limit];
  if (range != null) {
    gate.rule.reportAtSourceRange(range, arguments: args);
  } else if (token != null && !token.isSynthetic) {
    gate.rule.reportAtToken(token, arguments: args);
  } else {
    gate.rule.reportAtNode(shape.owner, arguments: args);
  }
}

/// Counts `(positional, named)` boolean-typed parameters of [parameters].
(int, int) _countBoolParameters(
  /// The parameter list to scan.
  FormalParameterList parameters,
) {
  var positional = 0;
  var named = 0;
  for (final parameter in parameters.parameters) {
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
