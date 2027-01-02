import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';

/// Whether [body] is marked `async` or `async*`.
bool isAsyncBody(AstNode? body) => body is FunctionBody && body.isAsynchronous;

/// Cheap `dart:io` metadata calls explicitly favored over async versions
/// by the official `avoid_slow_async_io` lint.
const Set<String> _fastSyncMetadataCalls = <String>{
  'existsSync',
  'statSync',
  'typeSync',
  'isDirectorySync',
  'isFileSync',
  'isLinkSync',
  'lastModifiedSync',
  'lastAccessedSync',
  'lengthSync',
};

/// Whether [node] is a heavy blocking synchronous `dart:io` call (`*Sync`
/// data/mutation method or `sleep`), matched via resolved element library
/// URI. Cheap metadata calls recommended by `avoid_slow_async_io` are exempt.
bool isSyncIoCall(AstNode node) {
  if (node is! MethodInvocation) return false;
  final element = node.methodName.element;
  if (element == null) return false;
  final uri = element.library?.uri.toString();
  if (uri != 'dart:io') return false;
  final name = element.name;
  if (name == null || _fastSyncMetadataCalls.contains(name)) return false;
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

/// Whether [expr] references [variable] (directly, inside a `Future.wait`
/// / `Future.any` argument list, or inside a Dart 3 record `.wait`).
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
  if (expr is MethodInvocation) {
    if (_isFutureCombinator(expr)) {
      return _combinatorReferencesVariable(expr, variable);
    }
    // `await future.timeout(limit)` waits for the future as well.
    final target = expr.realTarget;
    return target != null &&
        isFutureTypedExpression(target) &&
        _expressionReferencesVariable(target, variable);
  }
  if (expr is PropertyAccess && expr.propertyName.name == 'wait') {
    return _recordWaitReferencesVariable(expr.target, variable);
  }
  return false;
}

/// Whether a record `.wait` target (`(a, b).wait`) includes [variable].
bool _recordWaitReferencesVariable(
  /// Target expression before `.wait`.
  Expression? target,

  /// Local `Future` variable element to match.
  LocalVariableElement variable,
) {
  if (target is! RecordLiteral) return false;
  for (final field in target.fields) {
    if (_expressionReferencesVariable(field.fieldExpression, variable)) {
      return true;
    }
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

/// Collects receiver-qualified state keys touched by [node] so `a.id` and
/// `b.id` do not falsely collide as the same state.
Set<Object> referencedStateKeys(AstNode node) {
  final out = <Object>{};

  /// Recursively records state keys inside [current].
  void walk(
    /// Current AST node being inspected.
    AstNode current,
  ) {
    if (current is PrefixedIdentifier) {
      _recordQualifiedKey(
        current.prefix.element,
        current.identifier.element,
        out,
      );
      return;
    }
    if (current is PropertyAccess) {
      final target = current.target;
      final receiver = target is SimpleIdentifier ? target.element : null;
      _recordQualifiedKey(receiver, current.propertyName.element, out);
      if (target != null) walk(target);
      return;
    }
    if (current is SimpleIdentifier) {
      final el = current.element;
      if (_isStateElement(el)) out.add(el!);
    }
    for (final child in current.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(node);
  return out;
}

/// Records a receiver-qualified `(receiver, member)` key when applicable.
void _recordQualifiedKey(
  /// Resolved receiver element, or null when complex.
  Element? receiver,

  /// Resolved member element.
  Element? member,

  /// Output key set.
  Set<Object> out,
) {
  if (receiver != null && _isStateElement(receiver)) out.add(receiver);
  if (member != null && _isStateElement(member)) {
    out.add(receiver == null ? member : (receiver, member));
  }
}

/// Whether [el] represents mutable or readable program state.
bool _isStateElement(
  /// Candidate resolved element.
  Element? el,
) =>
    el is LocalVariableElement ||
    el is FormalParameterElement ||
    el is FieldElement ||
    el is PropertyAccessorElement ||
    el is TopLevelVariableElement;

/// Whether [stmt] is launching a parallel `Future` variable (`final p =
/// api.getPosts(id);`) rather than synchronously consuming an earlier result.
bool _isParallelFutureLaunch(
  /// Following statement under inspection.
  Statement stmt,

  /// Earlier assigned `Future` variable being waited on, or null.
  LocalVariableElement? awaitedVar,
) {
  if (awaitedVar == null || stmt is! VariableDeclarationStatement) return false;
  for (final decl in stmt.variables.variables) {
    final init = decl.initializer;
    if (init == null || !isFutureTypedExpression(init)) return false;
    if (referencedStateKeys(init).contains(awaitedVar)) return false;
  }
  return true;
}

/// Collects the state keys that [node] may change: what it assigns to, and
/// the objects it calls methods on.
Set<Object> _changedStateKeys(
  /// The statement to search.
  AstNode node,
) {
  final out = <Object>{};

  /// Records what [target] names as changed.
  void change(
    /// The assigned expression, or the object a method is called on.
    Expression? target,
  ) {
    switch (target) {
      case SimpleIdentifier(:final element):
        if (_isStateElement(element)) out.add(element!);
      case PrefixedIdentifier(:final prefix, :final identifier):
        final (receiver, member) = (prefix.element, identifier.element);
        if (receiver != null && member != null) out.add((receiver, member));
      case PropertyAccess(:final propertyName):
        final member = propertyName.element;
        if (member != null) out.add(member);
    }
  }

  /// Recursively records the changes inside [current].
  void walk(
    /// Current AST node being inspected.
    AstNode current,
  ) {
    if (current is MethodInvocation) change(current.realTarget);
    if (current is AssignmentExpression) {
      final target = current.leftHandSide;
      change(target);
      // Changing a part of an object changes the object.
      if (target is PrefixedIdentifier) change(target.prefix);
      if (target is PropertyAccess) change(target.realTarget);
      if (target is IndexExpression) change(target.realTarget);
    }
    for (final child in current.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(node);
  return out;
}

/// Whether a statement of [following] awaits [variable].
bool _isAwaitedIn(
  /// Statements after the one that declares the variable.
  List<Statement> following,

  /// The local `Future` variable, if there is one.
  LocalVariableElement? variable,
) =>
    variable != null &&
    following.any(
      (
        /// One of the statements.
        Statement stmt,
      ) => awaitsVariable(stmt, variable),
    );

/// Whether any statement in [following] (before [awaitedVar] is awaited,
/// if supplied) touches state referenced by [call].
///
/// A `Future` that is kept in [awaitedVar] and awaited further down runs
/// alongside the code in between on purpose. That code may then read the same
/// state, but not change it.
bool hasDependentStatementAfter(
  Expression call,
  List<Statement> following, {
  LocalVariableElement? awaitedVar,
}) {
  if (following.isEmpty) return false;
  final targets = referencedStateKeys(call);
  if (targets.isEmpty) return false;
  final isAlongside = _isAwaitedIn(following, awaitedVar);
  for (final stmt in following) {
    if (awaitedVar != null && awaitsVariable(stmt, awaitedVar)) {
      return false;
    }
    if (_isParallelFutureLaunch(stmt, awaitedVar)) continue;
    final touched = isAlongside
        ? _changedStateKeys(stmt)
        : referencedStateKeys(stmt);
    for (final key in touched) {
      if (targets.contains(key)) return true;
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
