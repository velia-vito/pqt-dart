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

/// Reports functions with more `await` expressions inside loops than the
/// configured limit (`await_in_loop.limit`, default 0 — fire on any
/// occurrence).
///
/// Counting semantics (probe-verified, NOTES.md):
///
/// * An `await` counts when the ancestor chain from the await up to the
///   measured function hits a LOOP before any function boundary. Loops
///   are for/for-in/while/do-while statements and collection-for
///   (`ForElement`). The check is lexical: an `await` in a for-initializer
///   or loop condition counts like one in the body.
/// * A nested closure or local function is a BOUNDARY: its awaits run
///   when it runs, not per iteration of the enclosing loop, so they are
///   never attributed to the enclosing function.
/// * Local functions are declarations and measure on their own; the
///   enclosing function's walk skips their subtrees (no double
///   counting). Closures nested inside named declarations fold away:
///   their awaits are neither attributed outward nor measured
///   separately.
/// * A constructor can never fire: a constructor body cannot be async,
///   and any `await` inside one sits behind a closure boundary.
///
/// A FunctionDeclaration's own FunctionExpression wrapper (AST quirk:
/// FunctionDeclaration > FunctionExpression > body) is not a boundary;
/// every other function-like node is. MethodDeclaration and
/// ConstructorDeclaration carry their body directly (no wrapper).
///
/// There is no standard await-in-loop lint; the correction suggests
/// `Future.wait` for the sequential-await smell.
class AwaitInLoopRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_await_in_loop',
    'Function has {0} awaits inside loops, exceeding the limit of {1}.',
    correctionMessage:
        'Awaits inside a loop run one after another; consider Future.wait '
        'to run them concurrently.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The project config to read limits from, or null to consult
  /// `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  AwaitInLoopRule([
    /// The config to read the limit from, or null for `pqt_dart.yaml`.
    this._config,
  ]) : super(
         name: 'pqt_await_in_loop',
         description: 'Awaits inside loops per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('await_in_loop') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('await_in_loop')!;
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final AwaitInLoopRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) => _measure(
    node,
    ownFunctionExpression: node.functionExpression,
    nameToken: node.name,
  );

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _measure(node, nameToken: node.name);

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      // A constructor body cannot be async; registered for family
      // consistency (the measurement is provably always 0).
      _measure(node, sourceRange: node.errorRange);

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure inside a named declaration folds into that declaration;
    // only the outermost standalone closure gets its own measurement.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  void _measure(
    AstNode scope, {
    AstNode? ownFunctionExpression,
    Token? nameToken,
    SourceRange? sourceRange,
  }) {
    var count = 0;
    for (final child in scope.childEntities.whereType<AstNode>()) {
      _collect(child, scope, ownFunctionExpression, (awaitNode) {
        if (_isInsideLoop(awaitNode, scope, ownFunctionExpression)) count++;
      });
    }
    if (count <= limit) return;
    if (sourceRange != null) {
      rule.reportAtSourceRange(sourceRange, arguments: [count, limit]);
    } else if (nameToken != null && !nameToken.isSynthetic) {
      rule.reportAtToken(nameToken, arguments: [count, limit]);
    } else {
      rule.reportAtNode(scope, arguments: [count, limit]);
    }
  }

  void _collect(
    AstNode node,
    AstNode scope,
    AstNode? ownFunctionExpression,
    void Function(AwaitExpression) onAwait,
  ) {
    if (node is AwaitExpression) {
      onAwait(node);
    }
    // A nested local function measures on its own: its awaits belong to
    // it, never to this measurement (no double counting).
    if (node is FunctionDeclaration) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collect(child, scope, ownFunctionExpression, onAwait);
    }
  }

  static bool _isInsideLoop(
    AstNode awaitNode,
    AstNode scope,
    AstNode? ownFunctionExpression,
  ) {
    for (
      AstNode? current = awaitNode.parent;
      current != null && current != scope;
      current = current.parent
    ) {
      if (_isLoop(current)) return true;
      // The declaration's OWN FunctionExpression wrapper is not a
      // boundary (AST quirk: FunctionDeclaration > FunctionExpression).
      if (_isFunctionBoundary(current) && current != ownFunctionExpression) {
        return false;
      }
    }
    return false;
  }

  static bool _isLoop(AstNode node) =>
      node is ForStatement ||
      node is ForElement ||
      node is WhileStatement ||
      node is DoStatement;

  static bool _isFunctionBoundary(AstNode node) =>
      node is FunctionDeclaration ||
      node is MethodDeclaration ||
      node is ConstructorDeclaration ||
      node is FunctionExpression;
}
