import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose control-flow nesting depth exceeds the configured
/// limit (`nesting.limit`, default 4).
class NestingRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_nesting',
    '{0} has a control-flow nesting depth of {1}, exceeding the limit of {2}.',
    correctionMessage: 'Extract the deeply nested code into its own function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  NestingRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'nesting',
         code,
         description: 'Control-flow block nesting depth per function.',
         config: config,
         check: _checkNesting,
       );
}

/// Reports function bodies whose nesting depth exceeds the limit.
void _checkNesting(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) => checkBodyMetric(gate, shape, _measureNesting);

/// Measures the maximum control-flow nesting depth of [body].
int _measureNesting(
  /// The function body to measure.
  AstNode body,
) => _depthWithin(body, 0);

/// Returns the deepest control-flow body reachable within [node].
int _depthWithin(
  /// The node whose descendants are searched.
  AstNode node,

  /// Nesting depth assigned to [node]'s own contents.
  int depth,
) {
  if (_isNamedFunctionBoundary(node)) return depth;
  return _branchDepth(node, depth) ??
      _loopOrSwitchDepth(node, depth) ??
      _childrenDepth(node, depth);
}

/// Whether [node] is a nested named function measured independently.
bool _isNamedFunctionBoundary(
  /// Candidate AST node.
  AstNode node,
) =>
    node is FunctionDeclaration ||
    node is MethodDeclaration ||
    node is ConstructorDeclaration;

/// Predicate matching loop-body children.
typedef _BodyPredicate = bool Function(
  /// Candidate child AST node.
  AstNode node,
);

/// Computes depth for `if` and ternary nodes, or null if [node] is neither.
int? _branchDepth(
  /// Candidate AST node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) => switch (node) {
  IfStatement() => _ifDepth(
    node.expression,
    node.caseClause,
    node.thenStatement,
    node.elseStatement,
    depth,
  ),
  IfElement() => _ifDepth(
    node.expression,
    node.caseClause,
    node.thenElement,
    node.elseElement,
    depth,
  ),
  ConditionalExpression() => _deeper(
    _depthWithin(node.condition, depth),
    _deeper(
      _depthWithin(node.thenExpression, depth + 1),
      _depthWithin(node.elseExpression, depth + 1),
    ),
  ),
  _ => null,
};

/// Computes depth for loop, switch, and guard nodes, or null otherwise.
int? _loopOrSwitchDepth(
  /// Candidate AST node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) => switch (node) {
  ForStatement() ||
  WhileStatement() ||
  DoStatement() => _loopDepth(node, depth, isBody: _isStatement),
  ForElement() => _loopDepth(node, depth, isBody: _isCollectionElement),
  SwitchStatement() => _switchDepth(node.expression, node.members, depth),
  SwitchExpression() => _switchDepth(node.expression, node.cases, depth),
  CaseClause() => _guardedDepth(node, node.guardedPattern.whenClause, depth),
  SwitchPatternCase() => _guardedDepth(
    node,
    node.guardedPattern.whenClause,
    depth,
  ),
  _ => null,
};

/// Shared depth computation for statement and collection `if` nodes.
int _ifDepth(
  /// Condition expression evaluated at [depth].
  Expression condition,

  /// Optional pattern clause evaluated at [depth].
  CaseClause? caseClause,

  /// Body executed when the condition matches.
  AstNode thenNode,

  /// Optional `else` body or chained `else if`.
  AstNode? elseNode,

  /// Current nesting depth.
  int depth,
) {
  var max = _depthWithin(condition, depth);
  if (caseClause != null) {
    max = _deeper(max, _depthWithin(caseClause, depth));
  }
  max = _deeper(max, _depthWithin(thenNode, depth + 1));
  if (elseNode != null) {
    final isElseIf = elseNode is IfStatement || elseNode is IfElement;
    max = _deeper(max, _depthWithin(elseNode, isElseIf ? depth : depth + 1));
  }
  return max;
}

/// Depth computation for statement and collection loops.
int _loopDepth(
  /// Loop node.
  AstNode node,

  /// Current nesting depth.
  int depth, {

  /// Predicate identifying loop body children.
  required _BodyPredicate isBody,
}) {
  var max = depth;
  for (final child in node.childEntities.whereType<AstNode>()) {
    max = _deeper(max, _depthWithin(child, isBody(child) ? depth + 1 : depth));
  }
  return max;
}

/// Depth computation for switch statements and expressions.
int _switchDepth(
  /// Switched expression.
  Expression expression,

  /// Switch members or expression cases.
  Iterable<AstNode> arms,

  /// Current nesting depth.
  int depth,
) {
  var max = _depthWithin(expression, depth);
  for (final arm in arms) {
    max = _deeper(max, _depthWithin(arm, depth + 1));
  }
  return max;
}

/// Depth computation for pattern cases with an optional `when` guard.
int _guardedDepth(
  /// Case node.
  AstNode node,

  /// Optional guard clause.
  WhenClause? whenClause,

  /// Current nesting depth.
  int depth,
) {
  var max = depth;
  if (whenClause != null) {
    max = _deeper(max, _depthWithin(whenClause.expression, depth));
  }
  return _deeper(max, _childrenDepth(node, depth));
}

/// Maximum depth across all AST children of [node] at [depth].
int _childrenDepth(
  /// Parent node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  var max = depth;
  for (final child in node.childEntities.whereType<AstNode>()) {
    max = _deeper(max, _depthWithin(child, depth));
  }
  return max;
}

/// Whether [node] is a statement.
bool _isStatement(
  /// Candidate AST node.
  AstNode node,
) => node is Statement;

/// Whether [node] is a collection element.
bool _isCollectionElement(
  /// Candidate AST node.
  AstNode node,
) => node is CollectionElement;

/// Returns the greater of [a] and [b].
int _deeper(
  /// First candidate depth.
  int a,

  /// Second candidate depth.
  int b,
) => a > b ? a : b;
