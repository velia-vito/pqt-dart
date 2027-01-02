import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:analyzer/source/source_range.dart';

import '../pqt_config_access.dart';
import '../support/rule_scaffold.dart';
import 'function_scope.dart';

/// Measurement callback for one function-family gate.
typedef FunctionGateCheck = void Function(
  FunctionGate gate,
  FunctionShape shape,
);

/// Measurement function scoring a single function body.
typedef BodyMetric = int Function(AstNode body);

/// The function-like node and its relevant parts offered to a gate.
class FunctionShape {
  /// The declaration or expression being measured.
  final AstNode owner;

  /// The body when the node has one.
  final AstNode? body;

  /// The formal parameter list when the node has one.
  final FormalParameterList? parameters;

  /// The declared name token when the node has one.
  final Token? nameToken;

  /// An explicit reporting range taking precedence over [nameToken].
  final SourceRange? sourceRange;

  /// Captures the measured parts of [owner].
  FunctionShape(
    /// The declaration or expression being measured.
    this.owner, {

    /// The body when the node has one.
    this.body,

    /// The formal parameter list when the node has one.
    this.parameters,

    /// The declared name token when the node has one.
    this.nameToken,

    /// An explicit reporting range taking precedence over [nameToken].
    this.sourceRange,
  });
}

/// Shared state for one function-gate analysis run.
typedef FunctionGate = ({PqtFunctionRule rule, int limit, RuleContext context});

/// Base for gates measured per function-like declaration.
///
/// Owns the enable/scope check, the four analyzer registrations and the
/// standard anchor preference (explicit range, real name token, whole node).
class PqtFunctionRule extends PqtLimitGateRule {
  /// The concrete measurement callback.
  final FunctionGateCheck check;

  /// Binds this rule to [gate], its diagnostic [code], [description] and
  /// measurement callback [check].
  PqtFunctionRule(
    super.gate,
    super.code, {
    required super.description,
    super.config,

    /// The concrete measurement callback.
    required this.check,
  });

  /// Whether every non-wrapper function expression is measured, including
  /// closures nested inside named functions. Defaults to outermost only.
  bool get measuresEveryExpression => false;

  /// Whether test files are left out (see [isTestFile]), for gates whose
  /// reason does not hold there. Defaults to measuring them.
  bool get skipsTests => false;

  @override
  void registerNodeProcessors(
    /// The analyzer visitor registry.
    RuleVisitorRegistry registry,

    /// The analysis context.
    RuleContext context,
  ) {
    final limit = openGateLimit(context);
    if (limit == null || skipsTests && isTestFile(context)) return;
    final state = (rule: this, limit: limit, context: context);
    final everyExpression = measuresEveryExpression;
    registry.addCompilationUnit(
      this,
      PqtUnitCallbackVisitor(
        (
          /// The visited compilation unit.
          CompilationUnit unit,
        ) => walkAstNodes(
          unit,
          (
            /// Current AST node being dispatched.
            AstNode node,
          ) => _visitFunctionNode(node, state, everyExpression),
        ),
      ),
    );
  }
}

/// Dispatches function-like AST nodes to [gate]'s measurement callback.
void _visitFunctionNode(
  /// Candidate AST node.
  AstNode node,

  /// Active gate state.
  FunctionGate gate,

  /// Whether nested function expressions are measured individually.
  bool everyExpression,
) {
  final shape = _shapeForNode(node, everyExpression);
  if (shape != null) gate.rule.check(gate, shape);
}

/// Extracts a [FunctionShape] for function-like [node], or `null` otherwise.
FunctionShape? _shapeForNode(
  /// Candidate AST node.
  AstNode node,

  /// Whether nested function expressions are measured individually.
  bool everyExpression,
) {
  if (node is FunctionDeclaration) {
    final fn = node.functionExpression;
    return FunctionShape(
      node,
      body: fn.body,
      parameters: fn.parameters,
      nameToken: node.name,
    );
  }
  if (node is MethodDeclaration) {
    return FunctionShape(
      node,
      body: node.body,
      parameters: node.parameters,
      nameToken: node.name,
    );
  }
  if (node is ConstructorDeclaration) {
    return _rangeShape(node, node.body, node.parameters, node.errorRange);
  }
  if (node is PrimaryConstructorDeclaration) {
    return _rangeShape(node, node.body, node.formalParameters, node.errorRange);
  }
  if (node is FunctionExpression &&
      node.parent is! FunctionDeclaration &&
      (everyExpression || isStandaloneFunctionExpression(node))) {
    return FunctionShape(node, body: node.body, parameters: node.parameters);
  }
  return null;
}

/// Builds a [FunctionShape] anchored at an explicit [sourceRange].
FunctionShape _rangeShape(
  /// Owning constructor node.
  AstNode owner,

  /// Constructor body when present.
  AstNode? body,

  /// Constructor formal parameter list.
  FormalParameterList parameters,

  /// Explicit reporting range for the constructor.
  SourceRange sourceRange,
) => FunctionShape(
  owner,
  body: body,
  parameters: parameters,
  sourceRange: sourceRange,
);

/// Resolves the line map of the unit currently being analyzed.
LineInfo _lineInfoFor(
  /// The active gate state.
  FunctionGate gate,
) =>
    (gate.context.currentUnit?.unit ?? gate.context.definingUnit.unit).lineInfo;

/// Shared base for parameter-counting gates supporting optional
/// `positional_limit` and `named_limit` overrides.
class PqtParameterGateRule extends PqtFunctionRule {
  /// Optional positional-parameter limit for the active analysis run.
  int? _positionalLimit;

  /// Optional named-parameter limit for the active analysis run.
  int? _namedLimit;

  /// Binds this rule to its gate key, code, description, and check callback.
  PqtParameterGateRule(
    /// The config gate key.
    super.gate,

    /// The diagnostic code reported by this rule.
    super.code, {

    /// The diagnostic description.
    required super.description,

    /// Optional injected test config.
    super.config,

    /// The concrete measurement callback.
    required super.check,
  });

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

  /// Evaluates `(positional, named)` counts against split overrides when set,
  /// or their sum against `gate.limit` otherwise.
  void reportParameterCounts(
    /// The active gate state.
    FunctionGate gate,

    /// The measured function shape.
    FunctionShape shape,

    /// Positional parameter count.
    int positional,

    /// Named parameter count.
    int named,
  ) {
    final posLimit = _positionalLimit;
    final namedLimit = _namedLimit;
    if (posLimit == null && namedLimit == null) {
      final total = positional + named;
      if (total > gate.limit) reportFunctionMetric(gate, shape, total);
      return;
    }
    if (posLimit != null && positional > posLimit) {
      _reportWithLimit(gate, shape, '$positional positional', posLimit);
    } else if (namedLimit != null && named > namedLimit) {
      _reportWithLimit(gate, shape, '$named named', namedLimit);
    }
  }
}

/// Reports [value] against an explicit [limit] using standard anchor rules.
void _reportWithLimit(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// Formatted measured value.
  Object value,

  /// Explicit limit reported in the diagnostic message.
  int limit,
) {
  final name = functionEntityName(shape.owner, _lineInfoFor(gate));
  final arguments = <Object>[name, value, limit];
  final sourceRange = shape.sourceRange;
  final nameToken = shape.nameToken;
  if (sourceRange != null) {
    gate.rule.reportAtSourceRange(sourceRange, arguments: arguments);
  } else if (nameToken != null && !nameToken.isSynthetic) {
    gate.rule.reportAtToken(nameToken, arguments: arguments);
  } else {
    gate.rule.reportAtNode(shape.owner, arguments: arguments);
  }
}

/// Reports [value] against the gate limit using the standard entity name
/// and anchor priority.
void reportFunctionMetric(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// The measured value already formatted for the message.
  Object value,
) => _reportWithLimit(gate, shape, value, gate.limit);

/// Reports [value] when it exceeds the gate limit.
void reportFunctionWhenOver(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// The measured integer value.
  int value,
) {
  if (value > gate.limit) reportFunctionMetric(gate, shape, value);
}

/// Measures a function body with [measure] and reports when it exceeds
/// the gate limit.
void checkBodyMetric(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// Scores the function body.
  BodyMetric measure,
) {
  final body = shape.body;
  if (body == null) return;
  reportFunctionWhenOver(gate, shape, measure(body));
}

/// Reports every item in [occurrences] when their count exceeds the gate
/// limit, anchoring each diagnostic at the occurrence itself.
void reportFunctionOccurrences(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// The occurrences found in the measured scope.
  List<AstNode> occurrences,
) {
  final count = occurrences.length;
  if (count <= gate.limit) return;
  final name = functionEntityName(shape.owner, _lineInfoFor(gate));
  for (final node in occurrences) {
    gate.rule.reportAtNode(node, arguments: [name, count, gate.limit]);
  }
}

/// Whether [parameter] is a named parameter that only fills a field
/// (`this.x`, `super.x`, a declaring parameter of a primary constructor, or
/// `: _x = x` for a private field).
///
/// A data type or a widget has as many of them as it has fields, and each is
/// named where it is given, so neither their number nor a `bool` among them
/// makes the call hard to read.
bool isNamedField(
  /// The formal parameter to classify.
  FormalParameter parameter,
) {
  if (!parameter.isNamed) return false;
  final element = parameter.declaredFragment?.element;
  return element is FieldFormalParameterElement ||
      element is SuperFormalParameterElement ||
      _isStoredByInitializer(parameter, element);
}

/// Whether an initializer of the constructor around [parameter] stores it in a
/// field as it is.
bool _isStoredByInitializer(
  /// The formal parameter to classify.
  FormalParameter parameter,

  /// Its element.
  FormalParameterElement? element,
) {
  final owner = parameter.thisOrAncestorOfType<ConstructorDeclaration>();
  if (owner == null || element == null) return false;
  for (final initializer in owner.initializers) {
    if (initializer is! ConstructorFieldInitializer) continue;
    final value = initializer.expression;
    if (value is SimpleIdentifier && value.element == element) return true;
  }
  return false;
}

/// Whether the parameters of [owner] are dictated from elsewhere: by the
/// supertype of an `@override`, or by the fields that `copyWith` copies.
bool hasImposedParameters(
  /// The declaration to test.
  AstNode owner,
) =>
    hasOverrideAnnotation(owner) ||
    owner is MethodDeclaration && owner.name.lexeme == 'copyWith';

/// Whether [node] carries an `@override` annotation.
bool hasOverrideAnnotation(
  /// The declaration to test.
  AstNode node,
) {
  if (node is! AnnotatedNode) return false;
  for (final annotation in node.metadata) {
    if (annotation.name.name == 'override') return true;
  }
  return false;
}
