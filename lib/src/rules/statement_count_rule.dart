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

/// Reports functions whose statement count exceeds the configured limit
/// (`statement_count.limit`, default 40).
///
/// Counting semantics:
///
/// * Every `Statement` node in the body counts once: variable declarations,
///   expression statements, `if`/loop/`switch`/`try` headers, `return`,
///   `break`, and so on.
/// * Containers and decoration do not count: brace blocks (`Block`
///   implements `Statement` in the AST hierarchy but is only a container),
///   labeled statements (the label adds nothing; the statement it labels
///   counts), case labels, catch clauses, and loop-header variable
///   declarations.
/// * Closures (function expressions) count toward the enclosing named
///   function. Nested *named* functions are excluded entirely — their
///   declaration wrapper is invisible to the enclosing count and their
///   bodies are measured on their own.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
class StatementCountRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_statement_count',
    '{0} has {1} statements, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The configuration this rule was constructed with, or `null` to
  /// consult `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  StatementCountRule([
    /// The configuration to enforce; defaults to the project config.
    this._config,
  ]) : super(
         name: 'pqt_statement_count',
         description: 'Statements per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('statement_count') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('statement_count')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visitor that measures statement counts and reports over-limit functions.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the diagnostics.
  final StatementCountRule rule;

  /// The maximum statement count allowed before reporting.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Creates the visitor.
  _Visitor(
    /// The rule used to report violations.
    this.rule,

    /// The maximum statement count allowed.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Reports function declarations whose bodies exceed the limit.
  @override
  void visitFunctionDeclaration(
    /// The function declaration being visited.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  /// Reports method declarations whose bodies exceed the limit.
  @override
  void visitMethodDeclaration(
    /// The method declaration being visited.
    MethodDeclaration node,
  ) {
    _measure(node, node.body, nameToken: node.name);
  }

  /// Reports constructor declarations whose bodies exceed the limit.
  @override
  void visitConstructorDeclaration(
    /// The constructor declaration being visited.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  /// Reports standalone function expressions whose bodies exceed the limit.
  @override
  void visitFunctionExpression(
    /// The function expression being visited.
    FunctionExpression node,
  ) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  /// Measures [body] and reports it when its count exceeds the limit.
  void _measure(
    /// The function's declaration or expression node.
    AstNode node,

    /// The body whose statements are counted, or `null` to skip.
    AstNode? body, {

    /// The function's name token, used as the diagnostic position.
    Token? nameToken,

    /// An explicit diagnostic range for the declaration site.
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final count = _Counter().run(body);
    if (count > limit) {
      final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
      final entityName = functionEntityName(node, unit.lineInfo);
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [entityName, count, limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(nameToken, arguments: [entityName, count, limit]);
      } else {
        rule.reportAtNode(node, arguments: [entityName, count, limit]);
      }
    }
  }
}

/// Counts the statements of one function body.
class _Counter {
  /// Running tally of statements counted so far.
  int _count = 0;

  /// Runs the count over [body] and returns the total.
  int run(
    /// The function body whose statements are counted.
    AstNode body,
  ) {
    _visit(body);
    return _count;
  }

  /// Walks [node]'s subtree, incrementing the tally per statement.
  void _visit(
    /// The node whose subtree is walked.
    AstNode node,
  ) {
    // Nested named functions are excluded entirely: the declaration
    // wrapper (a FunctionDeclarationStatement) is invisible to the
    // enclosing count and the nested body is measured on its own.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration ||
        node is FunctionDeclarationStatement) {
      return;
    }

    // Brace blocks are containers and labeled statements are decoration —
    // neither counts; their contents do.
    if (node is Statement && node is! Block && node is! LabeledStatement) {
      _count += 1;
    }

    for (final child in node.childEntities.whereType<AstNode>()) {
      _visit(child);
    }
  }
}
