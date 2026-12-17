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
import '../support/function_metrics.dart';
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
///
/// The increment model lives in `lib/src/support/function_metrics.dart`
/// (shared with the maintainability index — single source of truth).
class CyclomaticComplexityRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cyclomatic_complexity',
    '{0} has a cyclomatic complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its decisions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The explicit rule configuration, or null to consult `pqt_dart.yaml`.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CyclomaticComplexityRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    this._config,
  ]) : super(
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
    if (!config.isEnabled('cyclomatic_complexity') ||
        !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('cyclomatic_complexity')!;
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
  final CyclomaticComplexityRule rule;

  /// The maximum allowed cyclomatic complexity.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting [rule], the [limit] to score against, and the
  /// analysis context for one measurement pass.
  _Visitor(
    /// The rule that reports the diagnostics.
    this.rule,

    /// The maximum allowed cyclomatic complexity.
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
    final score = cyclomaticComplexity(body);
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
