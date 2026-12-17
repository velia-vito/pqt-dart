import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

/// Reports functions whose SonarSource-style cognitive complexity exceeds
/// the configured limit (`cognitive.limit`, default 15).
///
/// Increment model (adapted from the SonarSource cognitive complexity
/// whitepaper):
///
/// * +1 plus the current nesting depth for each control-flow break: `if`,
///   loops (`for`, `while`, `do-while`), `switch`, `catch`, and the ternary
///   operator.
/// * +1 flat for each `else if` in a chain (a plain `else` adds nothing).
/// * +1 flat for labeled `break`/`continue` jumps.
/// * +1 flat for recursion (the function referencing itself, counted once).
/// * +1 flat per maximal run of identical binary logical operators
///   (`a && b && c` counts once).
///
/// Closures (function expressions) count toward the enclosing named
/// function; nested *named* functions are measured independently and do not
/// contribute to the enclosing function's score.
///
/// Standalone function expressions — the outermost closure not lexically
/// inside a named function declaration — are measured on their own; the
/// diagnostic points at the whole expression. Recursion inside a standalone
/// closure earns no bonus: there is no declared element to compare against.
class CognitiveComplexityRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cognitive_complexity',
    '{0} has a cognitive complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its control flow.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The explicit rule configuration, or null to consult `pqt_dart.yaml`.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is positional
  /// so the private field can use an initializing formal (named parameters may
  /// not start with `_`).
  CognitiveComplexityRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_cognitive_complexity',
         description: 'Cognitive complexity per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('cognitive') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('cognitive')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Scores every function-like node it visits against the complexity limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the diagnostics.
  final CognitiveComplexityRule rule;

  /// The maximum allowed cognitive complexity.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting [rule], the [limit] to score against, and the
  /// analysis context for one measurement pass.
  _Visitor(
    /// The rule that reports the diagnostics.
    this.rule,

    /// The maximum allowed cognitive complexity.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Scores a [FunctionDeclaration] against the complexity limit.
  @override
  void visitFunctionDeclaration(
    /// The declaration to measure.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  /// Scores a [MethodDeclaration] against the complexity limit.
  @override
  void visitMethodDeclaration(
    /// The declaration to measure.
    MethodDeclaration node,
  ) {
    _measure(node, node.body, nameToken: node.name);
  }

  /// Scores a [ConstructorDeclaration] against the complexity limit.
  @override
  void visitConstructorDeclaration(
    /// The declaration to measure.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  /// Scores a standalone [FunctionExpression] against the complexity limit.
  @override
  void visitFunctionExpression(
    /// The expression to measure.
    FunctionExpression node,
  ) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  /// Measures the body of [node] and reports when its score exceeds [limit].
  ///
  /// The diagnostic is placed at [sourceRange] when given, otherwise at
  /// [nameToken] when a real name token is available, otherwise at [node]
  /// itself. A null [body] skips measuring.
  void _measure(
    /// The declaration whose body is being measured.
    AstNode node,

    /// The function body to score; null skips measuring.
    AstNode? body, {

    /// The token the function's name is reported at, when available.
    Token? nameToken,

    /// An explicit source range to report at, taking precedence over
    /// [nameToken].
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final selfElement = node is Declaration
        ? node.declaredFragment?.element
        : null;
    final scorer = _Scorer(selfElement);
    final score = scorer.run(body);
    if (score > limit) {
      final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
      final entityName = functionEntityName(node, unit.lineInfo);
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [entityName, score, limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(nameToken, arguments: [entityName, score, limit]);
      } else {
        rule.reportAtNode(node, arguments: [entityName, score, limit]);
      }
    }
  }
}

/// Computes the cognitive complexity of a single function body.
class _Scorer {
  /// The element of the function being measured, used to detect recursion.
  final Element? _selfElement;

  /// The accumulated cognitive complexity score.
  int _score = 0;

  /// Whether a self-recursive call has already been counted.
  bool _countedRecursion = false;

  /// Binds the scorer to the element of the function being measured.
  _Scorer(
    /// The element of the function being measured.
    this._selfElement,
  );

  /// Scores [body] and returns the total complexity.
  int run(
    /// The function body to score.
    AstNode body,
  ) {
    _visit(body, 0);
    return _score;
  }

  /// Adds the increments for [node] at the current nesting [depth].
  void _visit(
    /// The node to score.
    AstNode node,

    /// The current nesting depth, added to each increment.
    int depth,
  ) {
    // Nested named functions are measured independently; their bodies never
    // contribute to the enclosing function's score.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration) {
      return;
    }

    switch (node) {
      case IfStatement():
        _score += 1 + depth;
        _visit(node.expression, depth);
        _visit(node.thenStatement, depth + 1);
        _visitElseChain(node.elseStatement, depth);
      case ForStatement():
      case WhileStatement():
      case DoStatement():
        _score += 1 + depth;
        for (final child in node.childEntities.whereType<AstNode>()) {
          _visit(child, child is Statement ? depth + 1 : depth);
        }
      case SwitchStatement():
        _score += 1 + depth;
        _visit(node.expression, depth);
        for (final member in node.members) {
          _visit(member, depth + 1);
        }
      case SwitchExpression():
        _score += 1 + depth;
        _visit(node.expression, depth);
        for (final switchCase in node.cases) {
          _visit(switchCase, depth + 1);
        }
      case CatchClause():
        _score += 1 + depth;
        _visit(node.body, depth + 1);
      case ConditionalExpression():
        _score += 1 + depth;
        _visit(node.condition, depth);
        _visit(node.thenExpression, depth + 1);
        _visit(node.elseExpression, depth + 1);
      case BreakStatement():
        if (node.label != null) _score += 1;
      case ContinueStatement():
        if (node.label != null) _score += 1;
      case BinaryExpression():
        _visitBinaryOperator(node, depth);
      case Identifier():
        _visitIdentifier(node);
      default:
        _visitChildren(node, depth);
    }
  }

  /// Handles the `else` part of an [IfStatement] at the if's own [depth]:
  /// a chained `else if` adds a flat increment without nesting, while a
  /// plain `else` body sits one level deeper like the `if` body.
  void _visitElseChain(
    /// The `else` statement to handle, or null.
    AstNode? elseStatement,

    /// The if's own nesting depth.
    int depth,
  ) {
    if (elseStatement == null) return;
    if (elseStatement is IfStatement) {
      _score += 1;
      _visit(elseStatement.thenStatement, depth + 1);
      _visitElseChain(elseStatement.elseStatement, depth);
      return;
    }
    _visit(elseStatement, depth + 1);
  }

  /// Counts [node]'s logical-operator run at [depth] and scores its
  /// operands.
  void _visitBinaryOperator(
    /// The binary expression to score.
    BinaryExpression node,

    /// The current nesting depth.
    int depth,
  ) {
    final type = node.operator.type;
    if (type == TokenType.AMPERSAND_AMPERSAND || type == TokenType.BAR_BAR) {
      // Count each maximal run of identical logical operators once.
      final left = node.leftOperand;
      final continuesRun =
          left is BinaryExpression && left.operator.type == type;
      if (!continuesRun) _score += 1;
    }
    _visitChildren(node, depth);
  }

  /// Counts a self-recursive call through [node] at most once.
  void _visitIdentifier(
    /// The identifier to check for recursion.
    Identifier node,
  ) {
    if (!_countedRecursion &&
        _selfElement != null &&
        node.element == _selfElement) {
      _score += 1;
      _countedRecursion = true;
    }
  }

  /// Scores every child of [node] at the same [depth].
  void _visitChildren(
    /// The node whose children are scored.
    AstNode node,

    /// The nesting depth passed on to the children.
    int depth,
  ) {
    for (final child in node.childEntities.whereType<AstNode>()) {
      _visit(child, depth);
    }
  }
}
