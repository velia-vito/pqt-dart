import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:analyzer/source/source_range.dart';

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

  @override
  void registerNodeProcessors(
    /// The analyzer visitor registry.
    RuleVisitorRegistry registry,

    /// The analysis context.
    RuleContext context,
  ) {
    final limit = openGateLimit(context);
    if (limit == null) return;
    final state = (rule: this, limit: limit, context: context);
    final visitor = PqtFunctionVisitor(state, measuresEveryExpression);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addPrimaryConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits the four function-like node kinds and hands each to its gate.
class PqtFunctionVisitor extends SimpleAstVisitor<void> {
  /// The shared run state and measurement callback.
  final FunctionGate _gate;

  /// Whether nested function expressions are measured individually.
  final bool _everyExpression;

  /// Creates the visitor for one analysis run.
  PqtFunctionVisitor(
    /// The shared run state and measurement callback.
    this._gate,

    /// Whether nested function expressions are measured individually.
    this._everyExpression,
  );

  @override
  void visitFunctionDeclaration(
    /// The visited declaration.
    FunctionDeclaration node,
  ) {
    _gate.rule.check(
      _gate,
      FunctionShape(
        node,
        body: node.functionExpression.body,
        parameters: node.functionExpression.parameters,
        nameToken: node.name,
      ),
    );
  }

  @override
  void visitMethodDeclaration(
    /// The visited method.
    MethodDeclaration node,
  ) {
    final body = node.body;
    _gate.rule.check(
      _gate,
      FunctionShape(
        node,
        body: body,
        parameters: node.parameters,
        nameToken: node.name,
      ),
    );
  }

  @override
  void visitConstructorDeclaration(
    /// The visited constructor.
    ConstructorDeclaration node,
  ) {
    _gate.rule.check(
      _gate,
      FunctionShape(
        node,
        body: node.body,
        parameters: node.parameters,
        sourceRange: node.errorRange,
      ),
    );
  }

  @override
  void visitPrimaryConstructorDeclaration(
    /// The visited primary constructor.
    PrimaryConstructorDeclaration node,
  ) {
    _gate.rule.check(
      _gate,
      FunctionShape(
        node,
        body: node.body,
        parameters: node.formalParameters,
        sourceRange: node.errorRange,
      ),
    );
  }

  @override
  void visitFunctionExpression(
    /// The visited function expression.
    FunctionExpression node,
  ) {
    if (node.parent is FunctionDeclaration) return;
    if (!_everyExpression && !isStandaloneFunctionExpression(node)) return;
    _gate.rule.check(
      _gate,
      FunctionShape(node, body: node.body, parameters: node.parameters),
    );
  }
}

/// Resolves the line map of the unit currently being analyzed.
LineInfo _lineInfoFor(
  /// The active gate state.
  FunctionGate gate,
) =>
    (gate.context.currentUnit?.unit ?? gate.context.definingUnit.unit).lineInfo;

/// Reports [value] against the gate limit using the standard entity name
/// and anchor priority.
void reportFunctionMetric(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,

  /// The measured value already formatted for the message.
  Object value,
) {
  final name = functionEntityName(shape.owner, _lineInfoFor(gate));
  final arguments = <Object>[name, value, gate.limit];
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
