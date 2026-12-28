import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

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
class StatementCountRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_statement_count',
    '{0} has {1} statements, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  StatementCountRule([
    /// The configuration to enforce; defaults to the project config.
    PqtConfig? config,
  ]) : super(
         'statement_count',
         code,
         description: 'Statements per function.',
         config: config,
         check: _checkStatementCount,
       );
}

/// Reports function bodies whose statement count exceeds the limit.
void _checkStatementCount(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) => checkBodyMetric(gate, shape, _StatementCounter().run);

/// Counts the statements of one function body.
class _StatementCounter {
  /// Walks [node]'s subtree and returns its statement count.
  int run(
    /// The function body whose statements are counted.
    AstNode node,
  ) {
    // Nested named functions are excluded entirely: the declaration
    // wrapper (a FunctionDeclarationStatement) is invisible to the
    // enclosing count and the nested body is measured on its own.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration ||
        node is FunctionDeclarationStatement) {
      return 0;
    }

    // Brace blocks are containers and labeled statements are decoration -
    // neither counts; their contents do.
    final own = node is Statement && node is! Block && node is! LabeledStatement
        ? 1
        : 0;
    var total = own;
    for (final child in node.childEntities.whereType<AstNode>()) {
      total += run(child);
    }
    return total;
  }
}
