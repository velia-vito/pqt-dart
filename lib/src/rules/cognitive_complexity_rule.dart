import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports functions with a higher cognitive complexity than the limit
/// (`cognitive`, default 15), counted like SonarSource does:
///
/// * Each break in the flow costs 1, plus 1 for every level it is nested in: `if`,
///   loops, `switch`, `catch`, ternaries and `when` guards. Branches, loop bodies,
///   arms, `catch` bodies and closures are a level.
/// * `else` and `else if`, jumps to a label, a function that calls itself and each
///   run of the same logical operator cost 1, however deep they are.
///
/// `??` costs nothing. Local functions are measured on their own.
class CognitiveComplexityRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cognitive_complexity',
    '{0} has a cognitive complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its control flow.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  CognitiveComplexityRule([PqtConfig? config])
    : super(
        'cognitive',
        code,
        description: 'Cognitive complexity per function.',
        config: config,
        check: _checkScore,
      );
}

/// Reports [shape] when its score is over the limit.
void _checkScore(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) {
  final (:owner, :body, parameters: _, name: _) = shape;
  if (body == null) return;
  final self = owner is Declaration ? owner.declaredFragment?.element : null;
  final isRecursive = self != null && _mentions(body, self);
  final score = _scoreOf(body, 0) + (isRecursive ? 1 : 0);
  if (score > gate.limit) reportFunction(gate, shape, score);
}

/// Whether [node] uses [function] outside of local functions.
bool _mentions(
  /// The node to search.
  AstNode node,

  /// The function that [node] belongs to.
  Element function,
) => switch (node) {
  Identifier(:final element) => element == function,
  _ => node.childNodes.any(
    (child) => !isNamedFunction(child) && _mentions(child, function),
  ),
};

/// Returns what [node] and everything below it cost.
int _scoreOf(
  /// The node to measure.
  AstNode node,

  /// How many levels are around it.
  int depth,
) {
  var score = _costOf(node, depth);
  for (final child in node.childNodes) {
    if (isNamedFunction(child) || child is FormalParameterList) continue;
    final isDeeper =
        isBranch(node, child) ||
        node is CatchClause ||
        node is FunctionExpression;
    score += _scoreOf(child, isDeeper ? depth + 1 : depth);
  }
  return score;
}

/// Returns what [node] alone costs.
int _costOf(
  /// The node to measure.
  AstNode node,

  /// How many levels are around it.
  int depth,
) => switch (node) {
  IfStatement(:final elseStatement) => _costOfIf(node, elseStatement, depth),
  IfElement(:final elseElement) => _costOfIf(node, elseElement, depth),
  CatchClause() ||
  ConditionalExpression() ||
  SwitchStatement() ||
  SwitchExpression() => 1 + depth,
  CaseClause(:final guardedPattern) ||
  SwitchPatternCase(
    :final guardedPattern,
  ) => guardedPattern.whenClause == null ? 0 : 1 + depth,
  BinaryExpression() => _startsLogicalRun(node) ? 1 : 0,
  _ when isLoop(node) => 1 + depth,
  _ => isLabeledJump(node) ? 1 : 0,
};

/// Returns what the `if` of [node] costs, together with a plain `else`.
int _costOfIf(
  /// The statement or element.
  AstNode node,

  /// What is behind the `else`, if there is one.
  AstNode? branch,

  /// How many levels are around it.
  int depth,
) =>
    (isElseIf(node) ? 1 : 1 + depth) +
    (branch == null || isElseIf(branch) ? 0 : 1);

/// Whether [node] is the first of a run of the same `&&` or `||`.
bool _startsLogicalRun(
  /// The expression to test.
  BinaryExpression node,
) {
  final type = node.operator.type;
  if (type != TokenType.AMPERSAND_AMPERSAND && type != TokenType.BAR_BAR) {
    return false;
  }
  final left = node.leftOperand;
  return left is! BinaryExpression || left.operator.type != type;
}
