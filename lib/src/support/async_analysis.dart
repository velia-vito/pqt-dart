import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';

/// Whether [body] is marked `async` or `async*`.
bool isAsyncBody(AstNode? body) => body is FunctionBody && body.isAsynchronous;

/// Whether [node] is a blocking synchronous `dart:io` call (`*Sync` method
/// or `sleep`), matched via resolved element library URI.
bool isSyncIoCall(AstNode node) {
  if (node is! MethodInvocation) return false;
  final element = node.methodName.element;
  if (element == null) return false;
  final uri = element.library?.uri.toString();
  if (uri != 'dart:io') return false;
  final name = element.name;
  if (name == null) return false;
  return name == 'sleep' || name.endsWith('Sync');
}

/// Whether [expr] has a resolved `Future` or `FutureOr` static type.
bool isFutureTypedExpression(Expression expr) {
  final type = expr.staticType;
  if (type == null) return false;
  return type.isDartAsyncFuture || type.isDartAsyncFutureOr;
}

/// Whether [expr]'s resulting `Future` is explicitly discarded in a bare
/// [ExpressionStatement] (not awaited, returned, assigned, chained, or
/// wrapped in `unawaited(...)`). Unwraps surrounding parentheses.
bool isFireAndForgetFutureCall(Expression expr) {
  if (!isFutureTypedExpression(expr)) return false;
  AstNode cur = expr;
  while (cur.parent is ParenthesizedExpression) {
    cur = cur.parent!;
  }
  final parent = cur.parent;
  if (parent is ExpressionStatement && parent.expression == cur) {
    return !_isExplicitlyUnawaitedCall(expr);
  }
  return false;
}

/// If [expr] is the initializer of a local `VariableDeclarationStatement`
/// (`final f = expr;`), returns `(variableElement, statement)`; else `null`.
(LocalVariableElement, VariableDeclarationStatement)? assignedFutureVariable(
  Expression expr,
) {
  AstNode cur = expr;
  while (cur.parent is ParenthesizedExpression) {
    cur = cur.parent!;
  }
  final decl = cur.parent;
  if (decl is! VariableDeclaration || decl.initializer != cur) return null;
  final list = decl.parent;
  if (list is! VariableDeclarationList) return null;
  final stmt = list.parent;
  if (stmt is! VariableDeclarationStatement) return null;
  final el = decl.declaredFragment?.element;
  if (el is! LocalVariableElement) return null;
  return (el, stmt);
}

/// Whether [stmt] awaits [variable] directly (`await f`) or via
/// `Future.wait([..., f, ...])` / `Future.any([..., f, ...])`.
bool awaitsVariable(Statement stmt, LocalVariableElement variable) {
  var awaited = false;

  /// Recursively checks [node] for an `await` referencing [variable].
  void walk(
    /// Current AST node being inspected.
    AstNode node,
  ) {
    if (awaited) return;
    if (node is AwaitExpression &&
        _expressionReferencesVariable(node.expression, variable)) {
      awaited = true;
      return;
    }
    for (final child in node.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(stmt);
  return awaited;
}

/// Whether [expr] references [variable] (directly or inside a `Future.wait`
/// / `Future.any` argument list).
bool _expressionReferencesVariable(
  /// Expression being awaited.
  Expression expr,

  /// Local `Future` variable element to match.
  LocalVariableElement variable,
) {
  if (expr is SimpleIdentifier) return expr.element == variable;
  if (expr is ParenthesizedExpression) {
    return _expressionReferencesVariable(expr.expression, variable);
  }
  if (expr is MethodInvocation && _isFutureCombinator(expr)) {
    return _combinatorReferencesVariable(expr, variable);
  }
  return false;
}

/// Whether a `Future.wait`/`Future.any` call's list arguments include [variable].
bool _combinatorReferencesVariable(
  /// The `Future.wait` or `Future.any` invocation.
  MethodInvocation call,

  /// Local `Future` variable element to match.
  LocalVariableElement variable,
) {
  for (final arg in call.argumentList.arguments) {
    final argExpr = arg.argumentExpression;
    if (argExpr is! ListLiteral) continue;
    for (final el in argExpr.elements) {
      if (el is Expression && _expressionReferencesVariable(el, variable)) {
        return true;
      }
    }
  }
  return false;
}

/// Whether [call] is `Future.wait(...)` or `Future.any(...)`.
bool _isFutureCombinator(
  /// Candidate method invocation.
  MethodInvocation call,
) {
  final el = call.methodName.element;
  return el?.library?.uri.toString() == 'dart:async' &&
      (el?.name == 'wait' || el?.name == 'any');
}

/// Whether [expr] is a call to `dart:async`'s `unawaited(...)`.
bool _isExplicitlyUnawaitedCall(
  /// Candidate invocation expression.
  Expression expr,
) {
  if (expr is! MethodInvocation) return false;
  final el = expr.methodName.element;
  return el?.name == 'unawaited' && el?.library?.uri.toString() == 'dart:async';
}

/// Returns statements appearing after [stmt] in the same [Block], or empty.
List<Statement> statementsAfter(Statement stmt) {
  final block = stmt.parent;
  if (block is! Block) return const <Statement>[];
  final idx = block.statements.indexOf(stmt);
  if (idx < 0 || idx + 1 >= block.statements.length) {
    return const <Statement>[];
  }
  return block.statements.sublist(idx + 1);
}

/// Returns statements appearing after [expr]'s enclosing
/// [ExpressionStatement] in the same [Block], or empty otherwise.
List<Statement> followingStatements(Expression expr) {
  AstNode cur = expr;
  while (cur.parent is ParenthesizedExpression) {
    cur = cur.parent!;
  }
  final stmt = cur.parent;
  if (stmt is! ExpressionStatement) return const <Statement>[];
  return statementsAfter(stmt);
}

/// Collects resolved state/target elements (local variables, parameters,
/// fields, property accessors, and method-call receivers) touched by [node].
Set<Element> referencedStateElements(AstNode node) {
  final out = <Element>{};

  /// Recursively records state-element identifiers inside [current].
  void walk(
    /// Current AST node being inspected.
    AstNode current,
  ) {
    if (current is SimpleIdentifier) {
      final el = current.element;
      if (el is LocalVariableElement ||
          el is FormalParameterElement ||
          el is FieldElement ||
          el is PropertyAccessorElement ||
          el is TopLevelVariableElement) {
        out.add(el!);
      }
    }
    for (final child in current.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(node);
  return out;
}

/// Whether any statement in [following] (before [awaitedVar] is awaited,
/// if supplied) touches an element already referenced by [call].
bool hasDependentStatementAfter(
  Expression call,
  List<Statement> following, {
  LocalVariableElement? awaitedVar,
}) {
  if (following.isEmpty) return false;
  final targets = referencedStateElements(call);
  if (targets.isEmpty) return false;
  for (final stmt in following) {
    if (awaitedVar != null && awaitsVariable(stmt, awaitedVar)) {
      return false;
    }
    final touched = referencedStateElements(stmt);
    for (final el in touched) {
      if (targets.contains(el)) return true;
    }
  }
  return false;
}

/// Walks [root]'s subtree without crossing into nested function boundaries.
void walkSameFunctionScope(
  AstNode root,
  AstNode? ownFunctionExpression,
  void Function(AstNode node) visit,
) {
  /// Recursively visits [node] unless it starts a nested function.
  void walk(
    /// Current AST node being traversed.
    AstNode node,
  ) {
    visit(node);
    if (node != root &&
        node != ownFunctionExpression &&
        (node is FunctionDeclaration ||
            node is MethodDeclaration ||
            node is ConstructorDeclaration ||
            node is PrimaryConstructorDeclaration ||
            node is FunctionExpression)) {
      return;
    }
    for (final child in node.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(root);
}

/// Predicate selecting AST nodes to record inside a function body.
typedef AstNodePredicate = bool Function(
  /// Candidate AST node in the function body.
  AstNode node,
);

/// Walks [body] (stopping at nested function boundaries) and returns every
/// node matching [matches].
List<AstNode> collectNodesInBody(
  /// Function body to scan.
  AstNode body,

  /// Owning declaration or expression node.
  AstNode owner,

  /// Predicate identifying reported occurrences.
  AstNodePredicate matches,
) {
  final ownFn = owner is FunctionDeclaration ? owner.functionExpression : null;
  final occurrences = <AstNode>[];
  walkSameFunctionScope(body, ownFn, (
    /// Candidate AST node in the function body.
    AstNode node,
  ) {
    if (matches(node)) occurrences.add(node);
  });
  return occurrences;
}
