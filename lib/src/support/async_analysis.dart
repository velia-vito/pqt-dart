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
/// wrapped in `unawaited(...)`).
bool isFireAndForgetFutureCall(Expression expr) {
  if (!isFutureTypedExpression(expr)) return false;
  final parent = expr.parent;
  if (parent is ExpressionStatement && parent.expression == expr) {
    return !_isExplicitlyUnawaitedCall(expr);
  }
  return false;
}

/// Whether [expr] is a call to `dart:async`'s `unawaited(...)`.
bool _isExplicitlyUnawaitedCall(Expression expr) {
  if (expr is! MethodInvocation) return false;
  final el = expr.methodName.element;
  return el?.name == 'unawaited' && el?.library?.uri.toString() == 'dart:async';
}

/// Returns statements appearing after [expr]'s enclosing
/// [ExpressionStatement] in the same [Block], or empty otherwise.
List<Statement> followingStatements(Expression expr) {
  final stmt = expr.parent;
  if (stmt is! ExpressionStatement) return const <Statement>[];
  final block = stmt.parent;
  if (block is! Block) return const <Statement>[];
  final idx = block.statements.indexOf(stmt);
  if (idx < 0 || idx + 1 >= block.statements.length) {
    return const <Statement>[];
  }
  return block.statements.sublist(idx + 1);
}

/// Collects resolved state/target elements (local variables, parameters,
/// fields, property accessors, and method-call receivers) touched by [node].
Set<Element> referencedStateElements(AstNode node) {
  final out = <Element>{};
  void walk(AstNode current) {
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

/// Whether any statement in [following] touches an element already referenced
/// by the unawaited [call] (receiver, arguments, fields, or locals),
/// indicating code can execute before [call] returns its result/effects.
bool hasDependentStatementAfter(Expression call, List<Statement> following) {
  if (following.isEmpty) return false;
  final targets = referencedStateElements(call);
  if (targets.isEmpty) return false;
  for (final stmt in following) {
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
  void walk(AstNode node) {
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
