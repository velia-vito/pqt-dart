import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose formal-parameter count exceeds the configured
/// limits (`argument_count.limit`, default 5; optional `positional_limit`
/// and `named_limit` split checks by parameter kind).
///
/// When neither `positional_limit` nor `named_limit` is set, total
/// parameters (positional + named) are compared against `limit`. When
/// either override is set, positional and named parameters are checked
/// independently against their respective limits.
///
/// Getters and setters never report. `@override` members are exempt.
/// Primary constructors (Dart 3.13+) and every function expression are
/// measured on their own parameters.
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

  /// Positional-limit override captured for the active analysis run.
  int? _positionalLimit;

  /// Named-limit override captured for the active analysis run.
  int? _namedLimit;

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

/// Reports parameter lists exceeding total or positional/named limits.
void _checkArgumentCount(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  if (hasOverrideAnnotation(shape.owner)) return;
  final parameters = shape.parameters;
  if (parameters == null) return;
  final rule = gate.rule as ArgumentCountRule;
  final posLimit = rule._positionalLimit;
  final namedLimit = rule._namedLimit;
  if (posLimit == null && namedLimit == null) {
    final count = parameters.parameters.length;
    if (count > gate.limit) reportFunctionMetric(gate, shape, count);
    return;
  }
  _checkSplitParameterLimits(
    gate,
    shape,
    parameters.parameters,
    posLimit: posLimit,
    namedLimit: namedLimit,
  );
}

/// Checks positional and named counts independently against configured caps.
void _checkSplitParameterLimits(
  FunctionGate gate,
  FunctionShape shape,
  NodeList<FormalParameter> params, {
  int? posLimit,
  int? namedLimit,
}) {
  var positional = 0;
  var named = 0;
  for (final param in params) {
    if (param.isNamed) {
      named++;
    } else {
      positional++;
    }
  }
  if (posLimit != null && positional > posLimit) {
    _reportSplitLimit(gate, shape, '$positional positional', posLimit);
  } else if (namedLimit != null && named > namedLimit) {
    _reportSplitLimit(gate, shape, '$named named', namedLimit);
  }
}

/// Reports a positional- or named-parameter violation with its own [limit].
void _reportSplitLimit(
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
