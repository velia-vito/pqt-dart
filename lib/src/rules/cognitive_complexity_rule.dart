import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions whose SonarSource-style cognitive complexity exceeds
/// the configured limit (`cognitive.limit`, default 15).
class CognitiveComplexityRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cognitive_complexity',
    '{0} has a cognitive complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its control flow.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  CognitiveComplexityRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'cognitive',
         code,
         description: 'Cognitive complexity per function.',
         config: config,
         check: _checkCognitive,
       );
}

/// Reports function bodies whose cognitive complexity exceeds the limit.
void _checkCognitive(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final body = shape.body;
  if (body == null) return;
  final owner = shape.owner;
  final selfElement = owner is Declaration
      ? owner.declaredFragment?.element
      : null;
  final state = _ScoreState(selfElement);
  _scoreNode(state, body, 0);
  reportFunctionWhenOver(gate, shape, state.score);
}

/// Mutable score accumulator for one cognitive-complexity walk.
class _ScoreState {
  /// Element of the measured function, used for recursion detection.
  final Element? selfElement;

  /// Accumulated cognitive complexity score.
  int score = 0;

  /// Whether a self-recursive reference has already been counted.
  bool _countedRecursion = false;

  /// Creates a fresh accumulator bound to [selfElement].
  _ScoreState(
    /// Element of the measured function, or null for anonymous closures.
    this.selfElement,
  );

  /// Counts a self-recursive reference at most once.
  void noteReference(
    /// Resolved element referenced by an identifier.
    Element? element,
  ) {
    if (!_countedRecursion && selfElement != null && element == selfElement) {
      score += 1;
      _countedRecursion = true;
    }
  }
}

/// Adds the cognitive complexity increments for [node] at [depth].
void _scoreNode(
  /// Score accumulator.
  _ScoreState state,

  /// The node to score.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  if (_isNamedFunctionBoundary(node)) return;
  if (_tryScoreBranch(state, node, depth)) return;
  if (_tryScoreLoopOrSwitch(state, node, depth)) return;
  _scoreLeafOrChildren(state, node, depth);
}

/// Whether [node] is a nested named function measured independently.
bool _isNamedFunctionBoundary(
  /// Candidate AST node.
  AstNode node,
) =>
    node is FunctionDeclaration ||
    node is MethodDeclaration ||
    node is ConstructorDeclaration;

/// Handles `if`, `catch`, and ternary nodes; returns whether [node] matched.
bool _tryScoreBranch(
  /// Score accumulator.
  _ScoreState state,

  /// Candidate AST node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  switch (node) {
    case IfStatement():
      _scoreIfBranch(state, _ifStatementShape(node), depth, isChained: false);
      return true;
    case IfElement():
      _scoreIfBranch(state, _ifElementShape(node), depth, isChained: false);
      return true;
    case CatchClause():
      state.score += 1 + depth;
      _scoreNode(state, node.body, depth + 1);
      return true;
    case ConditionalExpression():
      state.score += 1 + depth;
      _scoreNode(state, node.condition, depth);
      _scoreNode(state, node.thenExpression, depth + 1);
      _scoreNode(state, node.elseExpression, depth + 1);
      return true;
    default:
      return false;
  }
}

/// Handles loop, switch, and guard nodes; returns whether [node] matched.
bool _tryScoreLoopOrSwitch(
  /// Score accumulator.
  _ScoreState state,

  /// Candidate AST node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  switch (node) {
    case ForStatement():
    case WhileStatement():
    case DoStatement():
      _scoreLoop(state, node, depth, isBody: _isStatement);
      return true;
    case ForElement():
      _scoreLoop(state, node, depth, isBody: _isCollectionElement);
      return true;
    case SwitchStatement():
      _scoreSwitch(state, node.expression, node.members, depth);
      return true;
    case SwitchExpression():
      _scoreSwitch(state, node.expression, node.cases, depth);
      return true;
    case CaseClause():
      _scoreGuard(state, node.guardedPattern.whenClause, node, depth);
      return true;
    case SwitchPatternCase():
      _scoreGuard(state, node.guardedPattern.whenClause, node, depth);
      return true;
    default:
      return false;
  }
}

/// Handles closures, jumps, logical runs, recursion, and fallback traversal.
void _scoreLeafOrChildren(
  /// Score accumulator.
  _ScoreState state,

  /// Candidate AST node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  switch (node) {
    case FunctionExpression():
      _scoreNode(state, node.body, depth + 1);
    case BreakStatement():
      if (node.label != null) state.score += 1;
    case ContinueStatement():
      if (node.label != null) state.score += 1;
    case BinaryExpression():
      _scoreBinaryOperator(state, node, depth);
    case Identifier():
      state.noteReference(node.element);
    default:
      _scoreChildren(state, node, depth);
  }
}

/// Predicate matching loop-body children.
typedef _BodyPredicate = bool Function(
  /// Candidate child AST node.
  AstNode node,
);

/// Extracted parts of an `if` statement or collection `if` element.
typedef _IfShape = ({
  Expression condition,
  CaseClause? caseClause,
  AstNode thenNode,
  AstNode? elseNode,
  bool isElseIf,
});

/// Wraps an [IfStatement] in an [_IfShape].
_IfShape _ifStatementShape(
  /// The `if` statement to unwrap.
  IfStatement node,
) => (
  condition: node.expression,
  caseClause: node.caseClause,
  thenNode: node.thenStatement,
  elseNode: node.elseStatement,
  isElseIf: node.elseStatement is IfStatement,
);

/// Wraps an [IfElement] in an [_IfShape].
_IfShape _ifElementShape(
  /// The collection `if` element to unwrap.
  IfElement node,
) => (
  condition: node.expression,
  caseClause: node.caseClause,
  thenNode: node.thenElement,
  elseNode: node.elseElement,
  isElseIf: node.elseElement is IfElement,
);

/// Scores an `if` statement or element and its chained `else` branch.
void _scoreIfBranch(
  /// Score accumulator.
  _ScoreState state,

  /// Unwrapped parts of the `if` node.
  _IfShape shape,

  /// Current nesting depth.
  int depth, {

  /// Whether this node is an `else if` continuation.
  required bool isChained,
}) {
  state.score += isChained ? 1 : 1 + depth;
  _scoreNode(state, shape.condition, depth);
  final caseClause = shape.caseClause;
  if (caseClause != null) _scoreNode(state, caseClause, depth);
  _scoreNode(state, shape.thenNode, depth + 1);
  final elseNode = shape.elseNode;
  if (elseNode is IfStatement) {
    _scoreIfBranch(state, _ifStatementShape(elseNode), depth, isChained: true);
  } else if (elseNode is IfElement) {
    _scoreIfBranch(state, _ifElementShape(elseNode), depth, isChained: true);
  } else if (elseNode != null) {
    // Plain `else` adds a flat +1 per SonarSource Cognitive Complexity.
    state.score += 1;
    _scoreNode(state, elseNode, depth + 1);
  }
}

/// Scores a loop node, pushing its body children one level deeper.
void _scoreLoop(
  /// Score accumulator.
  _ScoreState state,

  /// Loop AST node.
  AstNode node,

  /// Current nesting depth.
  int depth, {

  /// Predicate identifying loop body children.
  required _BodyPredicate isBody,
}) {
  state.score += 1 + depth;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _scoreNode(state, child, isBody(child) ? depth + 1 : depth);
  }
}

/// Scores a switch statement or expression and its arms.
void _scoreSwitch(
  /// Score accumulator.
  _ScoreState state,

  /// Switched expression.
  Expression expression,

  /// Switch members or expression cases.
  Iterable<AstNode> arms,

  /// Current nesting depth.
  int depth,
) {
  state.score += 1 + depth;
  _scoreNode(state, expression, depth);
  for (final arm in arms) {
    _scoreNode(state, arm, depth + 1);
  }
}

/// Scores a pattern guard if present, then the node's children.
void _scoreGuard(
  /// Score accumulator.
  _ScoreState state,

  /// Optional `when` clause on the pattern.
  WhenClause? whenClause,

  /// Owning case node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  if (whenClause != null) state.score += 1 + depth;
  _scoreChildren(state, node, depth);
}

/// Counts each maximal run of identical logical operators once.
void _scoreBinaryOperator(
  /// Score accumulator.
  _ScoreState state,

  /// Binary expression node.
  BinaryExpression node,

  /// Current nesting depth.
  int depth,
) {
  final type = node.operator.type;
  if (type == TokenType.AMPERSAND_AMPERSAND || type == TokenType.BAR_BAR) {
    final left = node.leftOperand;
    final continuesRun = left is BinaryExpression && left.operator.type == type;
    if (!continuesRun) state.score += 1;
  }
  _scoreChildren(state, node, depth);
}

/// Scores every AST child of [node] at [depth].
void _scoreChildren(
  /// Score accumulator.
  _ScoreState state,

  /// Parent node.
  AstNode node,

  /// Current nesting depth.
  int depth,
) {
  for (final child in node.childEntities.whereType<AstNode>()) {
    _scoreNode(state, child, depth);
  }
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
