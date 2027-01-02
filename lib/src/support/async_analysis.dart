import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';

import 'ast_tree.dart';

/// Whether [body] is marked `async` or `async*`.
bool isAsyncBody(AstNode? body) => body is FunctionBody && body.isAsynchronous;

/// Whether [expression] is a `Future` or `FutureOr`.
bool isFutureTyped(Expression expression) {
  final type = expression.staticType;
  return type != null && (type.isDartAsyncFuture || type.isDartAsyncFutureOr);
}

/// Whether something in [statement] awaits [future]: by itself, in a list for
/// `Future.wait` or `Future.any`, in a record with `.wait`, or through a method
/// of it such as `.timeout(limit)`.
bool awaits(Statement statement, LocalVariableElement future) =>
    statement.contains(
      (node) => node is AwaitExpression && _waitsFor(node.expression, future),
    );

/// Whether awaiting [awaited] waits for [future].
bool _waitsFor(
  /// What is awaited.
  Expression awaited,

  /// The variable that holds the future.
  LocalVariableElement future,
) {
  switch (awaited) {
    case SimpleIdentifier(:final element):
      return element == future;
    case ParenthesizedExpression(:final expression):
      return _waitsFor(expression, future);
    case PropertyAccess(
      target: RecordLiteral(:final fields),
      :final propertyName,
    ):
      return propertyName.name == 'wait' &&
          fields.any((field) => _waitsFor(field.fieldExpression, future));
    case MethodInvocation(:final realTarget, :final argumentList):
      if (_isCombinator(awaited)) {
        return argumentList.arguments
            .map((argument) => argument.argumentExpression)
            .whereType<ListLiteral>()
            .expand((list) => list.elements)
            .any((item) => item is Expression && _waitsFor(item, future));
      }
      return realTarget != null &&
          isFutureTyped(realTarget) &&
          _waitsFor(realTarget, future);
    default:
      return false;
  }
}

/// Whether [call] is `Future.wait` or `Future.any`.
bool _isCombinator(
  /// The call to test.
  MethodInvocation call,
) {
  final element = call.methodName.element;
  return const {'wait', 'any'}.contains(element?.name) &&
      element?.library?.uri.toString() == 'dart:async';
}

/// The statements behind [statement] in its block.
List<Statement> statementsAfter(Statement statement) {
  final block = statement.parent;
  return block is Block
      ? block.statements.sublist(block.statements.indexOf(statement) + 1)
      : const [];
}

/// Whether one of the [following] statements gets in the way of [call], which
/// runs on without being awaited: it touches a variable, parameter or field
/// that the call mentions.
///
/// If [future] holds the result, this is up to where it is awaited, and
/// starting other futures is fine. If it is awaited at all, they run beside
/// each other on purpose, and only changing something is in the way.
bool isDisturbed(
  Expression call,
  List<Statement> following, {
  LocalVariableElement? future,
}) {
  final used = _mentionedIn(call);
  final end = future == null
      ? -1
      : following.indexWhere((statement) => awaits(statement, future));
  return following
      .take(end < 0 ? following.length : end)
      .where((statement) => future == null || !_startsOthers(statement, future))
      .expand(end < 0 ? _mentionedIn : _changedIn)
      .any(used.contains);
}

/// Whether [statement] only declares futures that do not need [future].
bool _startsOthers(
  /// The statement to test.
  Statement statement,

  /// The variable that holds the future.
  LocalVariableElement future,
) =>
    statement is VariableDeclarationStatement &&
    statement.variables.variables.every((variable) {
      final value = variable.initializer;
      return value != null &&
          isFutureTyped(value) &&
          !_mentionedIn(value).contains(future);
    });

/// The variables, parameters and fields that [root] mentions. `a.id` stands for
/// `a` and for the `id` of `a`, which is another one than that of `b`.
Set<Object> _mentionedIn(
  /// The node to search.
  AstNode root,
) {
  final found = <Object>{};

  /// Adds a member, and what it belongs to.
  void note(
    /// What stands before the dot, if it is a name.
    Element? receiver,

    /// What stands behind it.
    Element? member,
  ) {
    if (_isState(receiver)) found.add(receiver!);
    if (_isState(member)) {
      found.add(receiver == null ? member! : (receiver, member!));
    }
  }

  root.walk((node) {
    switch (node) {
      case PrefixedIdentifier(:final prefix, :final identifier):
        note(prefix.element, identifier.element);
      case PropertyAccess(:final target, :final propertyName):
        note(
          target is SimpleIdentifier ? target.element : null,
          propertyName.element,
        );
      case SimpleIdentifier(:final element, :final parent)
          when parent is! PropertyAccess || parent.propertyName != node:
        if (_isState(element)) found.add(element!);
    }
  }, isEdge: (node) => node is PrefixedIdentifier);
  return found;
}

/// Whether [element] is something that code can read and change.
bool _isState(
  /// The element of a name.
  Element? element,
) => element is VariableElement || element is PropertyAccessorElement;

/// What [root] assigns to, or calls a method on.
Set<Object> _changedIn(
  /// The node to search.
  AstNode root,
) {
  final found = <Object>{};

  /// Adds what [target] names.
  void change(
    /// What is changed.
    Expression? target,
  ) {
    switch (target) {
      case SimpleIdentifier(:final element?) when _isState(element):
        found.add(element);
      case PrefixedIdentifier(
        prefix: SimpleIdentifier(element: final receiver?),
        identifier: SimpleIdentifier(element: final member?),
      ):
        found.add((receiver, member));
      case PropertyAccess(propertyName: SimpleIdentifier(:final element?)):
        found.add(element);
    }
  }

  root.walk((node) {
    if (node is MethodInvocation) change(node.realTarget);
    if (node is! AssignmentExpression) return;
    final target = node.leftHandSide;
    change(target);
    // Changing a part of an object changes the object.
    change(switch (target) {
      PrefixedIdentifier(:final prefix) => prefix,
      PropertyAccess(:final realTarget) ||
      IndexExpression(:final realTarget) => realTarget,
      _ => null,
    });
  });
  return found;
}
