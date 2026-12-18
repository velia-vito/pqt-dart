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
/// N counts every token occurrence (comments and synthetic tokens
/// excluded, nested named declarations excluded).
///
/// n counts distinct operand lexemes + distinct operator lexemes, where:
///
/// * OPERANDS are identifiers, literals (int, double, hexadecimal,
///   string) and the `true`/`false`/`null` keywords.
/// * OPERATORS are TRUE operators only — the explicit set in
///   [_operatorTypes]: arithmetic, relational, equality, logical,
///   bitwise, shift, assignment and compound-assignment operators, `!`,
///   `++`/`--`, `?`, `??`/`??=`, `?.`, `is`/`as`, `[]=` (adjudicated as
///   an assignment operator), cascade `..`/`?..` and spread `...`/`...?`.
/// * EVERYTHING ELSE counts toward N only — neither operand nor operator:
///   punctuation/delimiters (`(`, `)`, `[`, `]`, `{`, `}`, `,`, `;`, `:`,
///   `.`, `@`, `#`, backtick, backslash), `=>`, `[]` indexing,
///   string-interpolation markers, and non-operator keywords (`final`,
///   `var`, `return`, `this`, `super`, `if`, ...). This keeps the
///   unskippable syntax bloat out of n.
///
/// V is 0 when n = 0.
double halsteadVolume(AstNode declaration) {
  // Nested named declarations keep their tokens out of this stream.
  final excluded = _nestedDeclarationRanges(declaration);

  var length = 0; // N: total token occurrences.
  final operandLexemes = <String>{};
  final operatorLexemes = <String>{};

  for (final token in _codeTokenStream(declaration, excluded)) {
    length += 1;
    if (_isOperand(token)) {
      operandLexemes.add(token.lexeme);
    } else if (_isOperator(token)) {
      operatorLexemes.add(token.lexeme);
    }
    // Neither operand nor operator (punctuation/delimiter or
    // non-operator keyword): counts toward N only.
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

  for (final token in _codeTokenStream(declaration, excluded)) {
    // Synthetic tokens have no source position, and zero-length tokens
    // have no end-1 position to resolve; getLocation below would throw
    // or misattribute the line for either.
    if (token.offset < 0 || token.length == 0) continue;
    final startLine = lineInfo.getLocation(token.offset).lineNumber;
    final endLine = lineInfo.getLocation(token.end - 1).lineNumber;
    for (var line = startLine; line <= endLine; line++) {
      lines.add(line);
    }
  }
  return lines.length;
}

/// Yields every CODE token of [declaration] in source order: from the
/// declaration's first code token up to (not including) its `end`,
/// skipping synthetic tokens, comment tokens and tokens inside [excluded].
///
/// The single walk shared by [halsteadVolume] and [codeLineCount] so the
/// two metrics can never drift apart in which tokens they see.
Iterable<Token> _codeTokenStream(
  /// The declaration whose token stream is enumerated.
  AstNode declaration,

  /// Source ranges whose tokens are skipped (nested named declarations).
  List<SourceRange> excluded,
) sync* {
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
    if (isInsideAnyRange(token, excluded)) continue;
    yield token;
  }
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

/// Returns whether [token] falls inside one of [ranges].
///
/// Shared range-membership test: used by this file's token walks and by
/// fingerprint.dart's directive filtering. The dependency direction is
/// deliberately fingerprint -> function_metrics (this file imports nothing
/// from fingerprint), which keeps the support layer acyclic.
bool isInsideAnyRange(
  /// The token whose position is tested.
  Token token,

  /// The source ranges to test against.
  List<SourceRange> ranges,
) {
  for (final range in ranges) {
    if (token.offset >= range.offset && token.offset < range.end) {
      return true;
    }
  }
  return false;
}

/// Operands: identifiers, literals, and the true/false/null keywords.
/// Everything else is an operator, N-only punctuation, or a non-operator
/// keyword (see [_isOperator] and [halsteadVolume]). Mirrors
/// [_operatorTypes]: one explicit set, membership lookup, no operator
/// chain.
const Set<TokenType> _operandTypes = <TokenType>{
  // Identifiers and literals.
  TokenType.IDENTIFIER,
  TokenType.INT,
  TokenType.INT_WITH_SEPARATORS,
  TokenType.DOUBLE,
  TokenType.DOUBLE_WITH_SEPARATORS,
  TokenType.HEXADECIMAL,
  TokenType.HEXADECIMAL_WITH_SEPARATORS,
  TokenType.STRING,
  // The true/false/null keywords (Keyword extends TokenType).
  Keyword.TRUE,
  Keyword.FALSE,
  Keyword.NULL,
};

/// Whether [token] counts as an OPERAND for halstead volume: membership
/// in the explicit [_operandTypes] set, nothing else.
bool _isOperand(
  /// The token classified as operand or operator.
  Token token,
) => _operandTypes.contains(token.type);

/// The token types counted as OPERATORS for halstead volume: true
/// operators only (the exact definition lives in [halsteadVolume]).
/// Punctuation/delimiters (`(`, `)`, `[`, `]`, `{`, `}`, `,`, `;`, `:`,
/// `.`, `@`, `#`), `=>`, `[]` indexing, string-interpolation markers and
/// non-operator keywords are deliberately absent — they count toward N
/// only. `[]=` (INDEX_EQ) IS included: it is an assignment operator.
const Set<TokenType> _operatorTypes = <TokenType>{
  // Arithmetic and their compound assignments.
  TokenType.PLUS,
  TokenType.PLUS_EQ,
  TokenType.MINUS,
  TokenType.MINUS_EQ,
  TokenType.STAR,
  TokenType.STAR_EQ,
  TokenType.SLASH,
  TokenType.SLASH_EQ,
  TokenType.PERCENT,
  TokenType.PERCENT_EQ,
  TokenType.TILDE_SLASH,
  TokenType.TILDE_SLASH_EQ,
  // Relational and equality.
  TokenType.GT,
  TokenType.GT_EQ,
  TokenType.LT,
  TokenType.LT_EQ,
  TokenType.EQ_EQ,
  TokenType.EQ_EQ_EQ,
  TokenType.BANG_EQ,
  TokenType.BANG_EQ_EQ,
  // Logical, bitwise and shift (TILDE is bitwise complement).
  TokenType.AMPERSAND,
  TokenType.AMPERSAND_EQ,
  TokenType.AMPERSAND_AMPERSAND,
  TokenType.AMPERSAND_AMPERSAND_EQ,
  TokenType.BAR,
  TokenType.BAR_EQ,
  TokenType.BAR_BAR,
  TokenType.BAR_BAR_EQ,
  TokenType.CARET,
  TokenType.CARET_EQ,
  TokenType.TILDE,
  TokenType.LT_LT,
  TokenType.LT_LT_EQ,
  TokenType.GT_GT,
  TokenType.GT_GT_EQ,
  TokenType.GT_GT_GT,
  TokenType.GT_GT_GT_EQ,
  // Assignment.
  TokenType.EQ,
  TokenType.INDEX_EQ,
  // Prefix/postfix and conditional/null-aware operators.
  TokenType.BANG,
  TokenType.PLUS_PLUS,
  TokenType.MINUS_MINUS,
  TokenType.QUESTION,
  TokenType.QUESTION_PERIOD,
  TokenType.QUESTION_QUESTION,
  TokenType.QUESTION_QUESTION_EQ,
  // Type-test keywords (Keyword extends TokenType).
  Keyword.IS,
  Keyword.AS,
  // Cascade and spread.
  TokenType.PERIOD_PERIOD,
  TokenType.QUESTION_PERIOD_PERIOD,
  TokenType.PERIOD_PERIOD_PERIOD,
  TokenType.PERIOD_PERIOD_PERIOD_QUESTION,
};

/// Whether [token] counts as an OPERATOR for halstead volume: membership
/// in the explicit [_operatorTypes] set, nothing else.
bool _isOperator(
  /// The token tested for operator membership.
  Token token,
) => _operatorTypes.contains(token.type);

/// Counts McCabe cyclomatic complexity over one body's subtree.
///
/// The counter only holds the running score; the walk lives in the
/// top-level [_scoreDecisions] family (top-level functions are never
/// coupling-measured, so the decision families stay out of the counter's
/// coupling).
class _CyclomaticCounter {
  /// Running complexity score; starts at the mandatory +1.
  int _score = 1;

  /// Runs the walk over [body] and returns the final score.
  int run(
    /// The AST body whose complexity is measured.
    AstNode body,
  ) {
    _scoreDecisions(body, this);
    return _score;
  }

  /// Adds [delta] to the running score for one decision site found.
  void add(
    /// The number of decisions contributed by one increment site.
    int delta,
  ) {
    _score += delta;
  }
}

/// Adds one decision per increment site in [node]'s subtree and recurses
/// into the node's children. Four decision families are scored per node:
/// flow decisions, switch arms, logical operators and labeled jumps.
void _scoreDecisions(
  /// The AST node whose descendants are walked.
  AstNode node,

  /// The counter accumulating the running score.
  _CyclomaticCounter counter,
) {
  // Nested named functions are measured independently; their bodies never
  // contribute to the enclosing function's score.
  if (node is FunctionDeclaration ||
      node is MethodDeclaration ||
      node is ConstructorDeclaration) {
    return;
  }

  _scoreFlowDecision(node, counter);
  _scoreSwitchDecision(node, counter);
  _scoreLogicalOperator(node, counter);
  _scoreLabeledJump(node, counter);

  for (final child in node.childEntities.whereType<AstNode>()) {
    _scoreDecisions(child, counter);
  }
}

/// Scores the flow-decision family of [node]: +1 per `if` (every
/// `else if` is its own `if`), per loop kind (statement `for`/`while`/`do`
/// AND collection `for` — a collection-for is a loop, per
/// `pqt_await_in_loop`), per collection `if` element, per `catch` clause
/// and per ternary.
void _scoreFlowDecision(
  /// The AST node tested against the flow-decision family.
  AstNode node,

  /// The counter accumulating the running score.
  _CyclomaticCounter counter,
) {
  switch (node) {
    case IfStatement() ||
        IfElement() ||
        ForStatement() ||
        ForElement() ||
        WhileStatement() ||
        DoStatement() ||
        CatchClause() ||
        ConditionalExpression():
      counter.add(1);
  }
}

/// Scores the switch family of [node]: one per `case` label and one per
/// switch-expression arm; `default` and the bare default arm add nothing.
void _scoreSwitchDecision(
  /// The AST node tested against the switch family.
  AstNode node,

  /// The counter accumulating the running score.
  _CyclomaticCounter counter,
) {
  switch (node) {
    case SwitchStatement():
      // One per `case` label (fall-through labels are separate members);
      // `default` adds nothing. Keyword tokens' `type` is the `Keyword`
      // constant itself (Keyword extends TokenType).
      for (final member in node.members) {
        if (member.keyword.type == Keyword.CASE) counter.add(1);
      }
    case SwitchExpression():
      // One per arm; a bare wildcard without a guard is the default arm.
      for (final switchCase in node.cases) {
        final guarded = switchCase.guardedPattern;
        final isDefault =
            guarded.pattern is WildcardPattern && guarded.whenClause == null;
        if (!isDefault) counter.add(1);
      }
  }
}

/// Scores the logical-operator family of [node]: every `&&` / `||`
/// occurrence (not run-based) and `??`. `??=` is an assignment expression
/// and does not. In the V1 view the canonical LogicalAnd/LogicalOr/IfNull
/// nodes arrive as BinaryExpression projections, so all three operators
/// surface as token types.
void _scoreLogicalOperator(
  /// The AST node tested against the logical-operator family.
  AstNode node,

  /// The counter accumulating the running score.
  _CyclomaticCounter counter,
) {
  if (node is! BinaryExpression) return;
  final type = node.operator.type;
  if (type == TokenType.AMPERSAND_AMPERSAND ||
      type == TokenType.BAR_BAR ||
      type == TokenType.QUESTION_QUESTION) {
    counter.add(1);
  }
}

/// Scores the labeled-jump family of [node].
///
/// PLAN.md:133-134 DECISION: count labeled break/continue +1
/// (align with cognitive), document.
void _scoreLabeledJump(
  /// The AST node tested against the labeled-jump family.
  AstNode node,

  /// The counter accumulating the running score.
  _CyclomaticCounter counter,
) {
  switch (node) {
    case BreakStatement():
      if (node.label != null) counter.add(1);
    case ContinueStatement():
      if (node.label != null) counter.add(1);
  }
}
