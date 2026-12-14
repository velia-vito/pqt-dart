import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

/// Reports functions whose cyclomatic complexity (McCabe: 1 + the number
/// of decisions) exceeds the configured limit
/// (`cyclomatic_complexity.limit`, default 10).
///
/// Increment model (Dart-tools convention):
///
/// * +1 per `if` (every `else if` is its own `if`), per loop kind (`for`,
///   `for-in`, `while`, `do-while`), per `case` label (fall-through labels
///   are separate members and count individually), per `catch` clause, per
///   ternary, per `&&`/`||` occurrence (NOT run-based like cognitive
///   complexity), and per `??`.
/// * Plain `else`, `default`, `finally`, and `??=` add nothing.
/// * Switch-expression arms count like `case` labels; a bare wildcard
///   (`_ =>` without a guard) is the default arm and adds nothing.
///
/// Closures (function expressions) count toward the enclosing named
/// function; nested *named* functions are measured independently and do not
/// contribute to the enclosing function's score.
///
/// Standalone function expressions — the outermost closure not lexically
/// inside a named function declaration — are measured on their own; the
/// diagnostic points at the whole expression.
class CyclomaticComplexityRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cyclomatic_complexity',
    'Cyclomatic complexity {0} exceeds the limit of {1}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its decisions.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CyclomaticComplexityRule([this._config])
    : super(
        name: 'pqt_cyclomatic_complexity',
        description: 'Cyclomatic complexity per function.',
      );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('cyclomatic_complexity')) return;
    final limit = config.limit('cyclomatic_complexity')!;
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final CyclomaticComplexityRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _measure(node, node.body, nameToken: node.name);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` marks the constructor's name for both named and unnamed
    // forms, so the diagnostic always points at the declaration's name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  void _measure(
    AstNode node,
    AstNode? body, {
    Token? nameToken,
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final score = _Counter().run(body);
    if (score > limit) {
      if (sourceRange != null) {
        rule.reportAtSourceRange(sourceRange, arguments: [score, limit]);
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(nameToken, arguments: [score, limit]);
      } else {
        rule.reportAtNode(node, arguments: [score, limit]);
      }
    }
  }
}

/// Computes McCabe cyclomatic complexity (1 + decisions) of one body.
class _Counter {
  int _score = 1;

  int run(AstNode body) {
    _visit(body);
    return _score;
  }

  void _visit(AstNode node) {
    // Nested named functions are measured independently; their bodies never
    // contribute to the enclosing function's score.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration) {
      return;
    }

    switch (node) {
      case IfStatement() ||
          ForStatement() ||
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
    }

    for (final child in node.childEntities.whereType<AstNode>()) {
      _visit(child);
    }
  }
}
