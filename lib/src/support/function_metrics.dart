import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/source_range.dart';

/// Shared per-function metric computations for the pqt_dart gates.
///
/// Single source of truth: `pqt_halstead_volume`, `pqt_cyclomatic_complexity`
/// and `pqt_maintainability_index` must agree on these numbers, so the
/// tokenization and increment models live here instead of being copied into
/// each rule.
///
/// Scoping conventions (frozen across the function family):
///
/// * A declaration's stream starts at its first CODE token
///   ([AnnotatedNode.firstTokenAfterCommentAndMetadata]) — on analyzer
///   14.7.0 a documented declaration's [AstNode.beginToken] IS its
///   doc-comment token (whose `next` is null).
/// * Tokens of nested *named* declarations are excluded — those
///   declarations are measured on their own. Closure tokens fold into the
///   enclosing function.

/// Halstead volume `V = N * log2(n)` of [declaration]'s token stream.
///
/// N counts every token occurrence (comments and synthetic tokens excluded,
/// nested named declarations excluded); n counts distinct operand lexemes +
/// distinct operator lexemes. Operands are identifiers, literals (int,
/// double, hexadecimal, string) and the `true`/`false`/`null` keywords;
/// every other token is an operator. V is 0 when n = 0.
double halsteadVolume(AstNode declaration) {
  // Nested named declarations keep their tokens out of this stream.
  final excluded = _nestedDeclarationRanges(declaration);

  var length = 0; // N: total token occurrences.
  final operandLexemes = <String>{};
  final operatorLexemes = <String>{};

  // Start at the first code token: for documented declarations the
  // beginToken is the doc comment, whose `next` is null.
  Token? token;
  if (declaration is AnnotatedNode) {
    token = declaration.firstTokenAfterCommentAndMetadata;
  } else {
    token = declaration.beginToken;
  }
  for (; token != null && token.offset < declaration.end; token = token.next) {
    if (token.isSynthetic || token is CommentToken) continue;
    if (_isInside(token, excluded)) continue;
    length += 1;
    if (_isOperand(token)) {
      operandLexemes.add(token.lexeme);
    } else {
      operatorLexemes.add(token.lexeme);
    }
  }

  // n: distinct operand lexemes + distinct operator lexemes.
  final distinct = operandLexemes.length + operatorLexemes.length;
  if (distinct == 0) return 0;
  // V = N * log2(n).
  return length * (math.log(distinct) / math.ln2);
}

/// McCabe cyclomatic complexity (1 + decisions) of one [body].
///
/// Increment model (Dart-tools convention): +1 per `if` (every `else if` is
/// its own `if`), per loop kind (statement `for`/`while`/`do` AND collection
/// `for` — a collection-for is a loop, per `pqt_await_in_loop`), per
/// collection `if` element, per `case` label, per `catch` clause, per
/// ternary, per `&&`/`||` occurrence (NOT run-based), per `??`, and per
/// switch-expression arm (a bare wildcard without a guard is the default
/// arm and adds nothing). Plain `else`, `default`, `finally` and `??=` add
/// nothing. Nested named declarations do not contribute; closures do.
int cyclomaticComplexity(AstNode body) => _CyclomaticCounter().run(body);

/// Lines of code in [declaration]'s span: the number of distinct lines
/// occupied by CODE tokens ([unit] supplies the line map).
///
/// Counting semantics match `pqt_sloc`: blank lines and comment-only lines
/// are excluded by construction (comments never join the token chain), a
/// `//` inside a string is string content, and a token spanning several
/// lines contributes every line it covers. Nested named declarations are
/// excluded like in [halsteadVolume].
int codeLineCount(AstNode declaration, CompilationUnit unit) {
  final lineInfo = unit.lineInfo;
  final excluded = _nestedDeclarationRanges(declaration);
  final lines = <int>{};

  Token? token;
  if (declaration is AnnotatedNode) {
    token = declaration.firstTokenAfterCommentAndMetadata;
  } else {
    token = declaration.beginToken;
  }
  for (; token != null && token.offset < declaration.end; token = token.next) {
    if (token.isSynthetic || token is CommentToken) continue;
    // Synthetic tokens have no source position; getLocation would throw.
    if (token.offset < 0) continue;
    if (_isInside(token, excluded)) continue;
    final startLine = lineInfo.getLocation(token.offset).lineNumber;
    final endLine = lineInfo.getLocation(token.end - 1).lineNumber;
    for (var line = startLine; line <= endLine; line++) {
      lines.add(line);
    }
  }
  return lines.length;
}

/// Records the source ranges of every nested named declaration inside
/// [node] (without descending into them — their whole subtree is out).
List<SourceRange> _nestedDeclarationRanges(
  /// The AST node whose nested named declarations are collected.
  AstNode node,
) {
  final out = <SourceRange>[];

  /// Recursively collects nested named declarations into [out],
  /// descending only into non-declaration children.
  void collect(
    /// The node whose subtree is currently being walked.
    AstNode current,
  ) {
    for (final child in current.childEntities.whereType<AstNode>()) {
      if (child is FunctionDeclaration ||
          child is MethodDeclaration ||
          child is ConstructorDeclaration ||
          child is FunctionDeclarationStatement) {
        out.add(SourceRange(child.offset, child.length));
      } else {
        collect(child);
      }
    }
  }

  collect(node);
  return out;
}

/// Returns whether [token] falls inside one of the excluded ranges.
bool _isInside(
  /// The token whose position is tested.
  Token token,

  /// The nested-declaration ranges to test against.
  List<SourceRange> excluded,
) {
  for (final range in excluded) {
    if (token.offset >= range.offset && token.offset < range.end) {
      return true;
    }
  }
  return false;
}

/// Operands: identifiers, literals, and the true/false/null keywords.
/// Everything else is an operator.
bool _isOperand(
  /// The token classified as operand or operator.
  Token token,
) {
  final type = token.type;
  return type == TokenType.IDENTIFIER ||
      type == TokenType.INT ||
      type == TokenType.INT_WITH_SEPARATORS ||
      type == TokenType.DOUBLE ||
      type == TokenType.DOUBLE_WITH_SEPARATORS ||
      type == TokenType.HEXADECIMAL ||
      type == TokenType.HEXADECIMAL_WITH_SEPARATORS ||
      type == TokenType.STRING ||
      type == Keyword.TRUE ||
      type == Keyword.FALSE ||
      type == Keyword.NULL;
}

/// Counts McCabe cyclomatic complexity over one body's subtree.
class _CyclomaticCounter {
  /// Running complexity score; starts at the mandatory +1.
  int _score = 1;

  /// Runs the walk over [body] and returns the final score.
  int run(
    /// The AST body whose complexity is measured.
    AstNode body,
  ) {
    _visit(body);
    return _score;
  }

  /// Adds a decision per increment site found in [node]'s subtree and
  /// recurses into the node's children.
  void _visit(
    /// The AST node whose descendants are walked.
    AstNode node,
  ) {
    // Nested named functions are measured independently; their bodies never
    // contribute to the enclosing function's score.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration) {
      return;
    }

    switch (node) {
      case IfStatement() ||
          IfElement() ||
          ForStatement() ||
          ForElement() ||
          WhileStatement() ||
          DoStatement() ||
          CatchClause() ||
          ConditionalExpression():
        _score += 1;
      case SwitchStatement():
        // One per `case` label (fall-through labels are separate members);
        // `default` adds nothing. Keyword tokens' `type` is the `Keyword`
        // constant itself (Keyword extends TokenType).
        for (final member in node.members) {
          if (member.keyword.type == Keyword.CASE) _score += 1;
        }
      case SwitchExpression():
        // One per arm; a bare wildcard without a guard is the default arm.
        for (final switchCase in node.cases) {
          final guarded = switchCase.guardedPattern;
          final isDefault =
              guarded.pattern is WildcardPattern && guarded.whenClause == null;
          if (!isDefault) _score += 1;
        }
      case BinaryExpression():
        // Every && / || occurrence counts (not run-based), and so does ??;
        // ??= is an assignment expression and does not. In the V1 view the
        // canonical LogicalAnd/LogicalOr/IfNull nodes arrive as
        // BinaryExpression projections, so all three operators surface
        // here as token types.
        final type = node.operator.type;
        if (type == TokenType.AMPERSAND_AMPERSAND ||
            type == TokenType.BAR_BAR ||
            type == TokenType.QUESTION_QUESTION) {
          _score += 1;
        }
      case BreakStatement():
        // PLAN.md:133-134 DECISION: count labeled break/continue +1
        // (align with cognitive), document.
        if (node.label != null) _score += 1;
      case ContinueStatement():
        if (node.label != null) _score += 1;
    }

    for (final child in node.childEntities.whereType<AstNode>()) {
      _visit(child);
    }
  }
}
