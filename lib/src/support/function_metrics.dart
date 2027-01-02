import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import 'ast_tree.dart';

/// Halstead volume `V = N * log2(n)` of [declaration], without the functions
/// with a name in it.
///
/// N counts all operands and operators, n the different ones. Operands are
/// identifiers, type names included, literals, `true`, `false` and `null`;
/// operators are [_operators]. Everything else, such as brackets, commas, `=>`
/// and other keywords, counts for neither.
double halsteadVolume(AstNode declaration) {
  final operands = <String>[];
  final operators = <String>[];
  for (final token in _ownTokens(declaration)) {
    if (_operandTypes.contains(token.type)) {
      operands.add(token.lexeme);
    } else if (_operators.contains(token.type.lexeme)) {
      operators.add(token.lexeme);
    }
  }
  final different = operands.toSet().length + operators.toSet().length;
  if (different == 0) return 0;
  return (operands.length + operators.length) *
      (math.log(different) / math.ln2);
}

/// Lines of code of [declaration] in [unit], without the functions with a name
/// in it. See [countLines].
int codeLineCount(AstNode declaration, CompilationUnit unit) =>
    countLines(_ownTokens(declaration), unit);

/// The number of lines of [unit] with at least one of the [tokens] on them. A
/// token over several lines counts for each.
int countLines(Iterable<Token> tokens, CompilationUnit unit) {
  final lines = <int>{};
  for (final token in tokens) {
    final first = unit.lineInfo.getLocation(token.offset).lineNumber;
    final last = unit.lineInfo.getLocation(token.end - 1).lineNumber;
    for (var line = first; line <= last; line++) {
      lines.add(line);
    }
  }
  return lines.length;
}

/// The code tokens of [declaration] that are in no function with a name below
/// it.
Iterable<Token> _ownTokens(
  /// The declaration to measure.
  AstNode declaration,
) {
  /// Whether a node is measured on its own.
  bool isInner(
    /// A node of the declaration.
    AstNode node,
  ) => node != declaration && isNamedFunction(node);
  final inner = declaration.nodesWhere(isInner, isEdge: isInner);
  return declaration.codeTokens.where(
    (token) => !inner.any((node) => node.covers(token)),
  );
}

/// What counts as an operand.
const Set<TokenType> _operandTypes = <TokenType>{
  TokenType.IDENTIFIER,
  TokenType.INT,
  TokenType.INT_WITH_SEPARATORS,
  TokenType.DOUBLE,
  TokenType.DOUBLE_WITH_SEPARATORS,
  TokenType.HEXADECIMAL,
  TokenType.HEXADECIMAL_WITH_SEPARATORS,
  TokenType.STRING,
  Keyword.TRUE,
  Keyword.FALSE,
  Keyword.NULL,
};

/// What counts as an operator: arithmetic, comparisons, logic, bits, all kinds
/// of assignment, null-aware operators, type tests, cascades and spreads.
final Set<String> _operators =
    '+ += - -= * *= / /= % %= ~/ ~/= > >= < <= == === != !== & &= && &&= | |= '
            '|| ||= ^ ^= ~ << <<= >> >>= >>> >>>= = []= ! ++ -- ? ?. ?? ??= is '
            'as .. ?.. ... ...?'
        .split(' ')
        .toSet();

/// McCabe's cyclomatic complexity of [body]: 1, plus 1 for each decision.
///
/// That is each `if`, loop, `catch`, ternary, `case`, arm of a switch
/// expression, `&&`, `||`, `??` and jump to a label. `else`, `default`, a bare
/// `_` arm, `finally` and `??=` are none. A switch over an enum or a sealed type
/// is a single decision, plus one per guard: Dart asks for an arm per value, and
/// McCabe excepts such a selection of independent cases from the limit.
/// Closures count, and functions with a name are measured on their own.
int cyclomaticComplexity(AstNode body) {
  var score = 1;
  body.walk((node) => score += _decisionsOf(node), isEdge: isNamedFunction);
  return score;
}

/// How many decisions [node] makes by itself.
int _decisionsOf(
  /// The node to measure.
  AstNode node,
) => switch (node) {
  IfStatement() || IfElement() || CatchClause() || ConditionalExpression() => 1,
  SwitchStatement(:final expression, :final members) => _decisionsIn(
    expression,
    members.where((member) => member.keyword.type == Keyword.CASE),
    members.where(
      (member) =>
          member is SwitchPatternCase && _isGuarded(member.guardedPattern),
    ),
  ),
  SwitchExpression(:final expression, :final cases) => _decisionsIn(
    expression,
    cases.where(
      (arm) =>
          _isGuarded(arm.guardedPattern) ||
          arm.guardedPattern.pattern is! WildcardPattern,
    ),
    cases.where((arm) => _isGuarded(arm.guardedPattern)),
  ),
  BinaryExpression(:final operator) =>
    _shortCircuits.contains(operator.type) ? 1 : 0,
  _ => isLoop(node) || isLabeledJump(node) ? 1 : 0,
};

/// Operators that may leave out their right side.
const Set<TokenType> _shortCircuits = <TokenType>{
  TokenType.AMPERSAND_AMPERSAND,
  TokenType.BAR_BAR,
  TokenType.QUESTION_QUESTION,
};

/// How many decisions a switch over [value] makes.
int _decisionsIn(
  /// What the switch takes apart.
  Expression value,

  /// The arms, without the default one.
  Iterable<AstNode> arms,

  /// The arms with a `when`.
  Iterable<AstNode> guarded,
) {
  final element = value.staticType?.element;
  final isClosed =
      element is EnumElement || element is ClassElement && element.isSealed;
  return isClosed ? 1 + guarded.length : arms.length;
}

/// Whether [pattern] has a `when`.
bool _isGuarded(
  /// The pattern of an arm.
  GuardedPattern pattern,
) => pattern.whenClause != null;
