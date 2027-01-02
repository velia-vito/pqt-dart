import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import 'async_analysis.dart';

/// Whether the steps of [loop] have to run one after another, so that
/// `Future.wait` cannot replace it:
///
/// * the next step is not known yet: `while`, `do` and `await for`;
/// * a step can end the loop (`break`, `return`) or produces the next value
///   of a generator (`yield`);
/// * a step uses what an earlier one left behind: something declared outside
///   the loop is changed in it, and read by an awaited call or a condition;
/// * every step puts its own value into the same variable, so that the last
///   one wins (`result = await send(part)`);
/// * a step awaits a call only for its effect, on an object that all steps
///   share (`await session.insert(line)`, also with `.timeout(limit)` or
///   `.toDart` behind it), or awaits `Future.delayed`.
///
/// Everything else might be independent. Effects hidden inside of a called
/// function are not seen.
bool isOrderBoundLoop(AstNode loop) {
  final (body, parts) = switch (loop) {
    ForStatement(awaitKeyword: null, :final body, :final forLoopParts) => (
      body as AstNode,
      forLoopParts,
    ),
    ForElement(awaitKeyword: null, :final body, :final forLoopParts) => (
      body as AstNode,
      forLoopParts,
    ),
    _ => (null, null),
  };
  if (body == null) return true;
  final steps = _Steps(loop);
  if (parts is ForParts) steps.readBy(parts.condition);
  // Closures are left out: they run when they are called.
  walkSameFunctionScope(body, null, (
    /// A node of the loop's body.
    AstNode node,
  ) {
    _noteLeaving(node, steps);
    _noteReading(node, steps);
    _noteChanging(node, steps);
  });
  return steps.isOrderBound;
}

/// What ties the steps of one loop to each other.
class _Steps {
  /// The loop that the steps belong to.
  final AstNode loop;

  /// Whether a single node already settled that the order matters.
  bool isSettled = false;

  /// Variables and fields from outside the loop that a step changes.
  final Set<Element> _changed = <Element>{};

  /// Variables and fields that awaited calls and conditions read.
  final Set<Element> _read = <Element>{};

  /// Creates an empty record for [loop].
  _Steps(
    /// The loop that the steps belong to.
    this.loop,
  );

  /// Whether the steps have to run in order.
  bool get isOrderBound => isSettled || _changed.any(_read.contains);

  /// Notes that a step depends on everything in [expression].
  void readBy(
    /// An awaited call or a condition, if there is one.
    Expression? expression,
  ) {
    if (expression != null) _read.addAll(_variablesIn(expression));
  }

  /// Notes a change of what [target] names, unless each step has its own.
  void change(
    /// The assigned expression, or the object a method is called on.
    Expression target,
  ) {
    final variables = _variablesIn(target);
    if (variables.every(isShared)) _changed.addAll(variables);
  }

  /// Whether [variable] is the same one in every step.
  bool isShared(
    /// A variable, parameter or field.
    Element variable,
  ) {
    if (variable is! LocalVariableElement &&
        variable is! FormalParameterElement) {
      return true;
    }
    final offset = variable.firstFragment.nameOffset;
    return offset == null || offset < loop.offset || offset >= loop.end;
  }
}

/// Settles the order when [node] ends the loop or hands out a value.
void _noteLeaving(
  /// The current node of the loop's body.
  AstNode node,

  /// The record to fill.
  _Steps steps,
) {
  if (node is YieldStatement ||
      node is ReturnStatement ||
      node is BreakStatement && node.target == steps.loop) {
    steps.isSettled = true;
  }
}

/// Records what [node] reads when it awaits something or is a condition.
void _noteReading(
  /// The current node of the loop's body.
  AstNode node,

  /// The record to fill.
  _Steps steps,
) => steps.readBy(switch (node) {
  AwaitExpression(:final expression) => expression,
  IfStatement(:final expression) => expression,
  IfElement(:final expression) => expression,
  ConditionalExpression(:final condition) => condition,
  _ => null,
});

/// Records what [node] changes, by assigning or by a call for its effect.
void _noteChanging(
  /// The current node of the loop's body.
  AstNode node,

  /// The record to fill.
  _Steps steps,
) {
  switch (node) {
    case AssignmentExpression(:final leftHandSide):
      steps.change(leftHandSide);
      if (_isOverwriting(node, steps)) steps.isSettled = true;
    case PrefixExpression(writeElement: != null, :final operand):
      steps.change(operand);
    case PostfixExpression(writeElement: != null, :final operand):
      steps.change(operand);
    case ExpressionStatement(:final expression):
      _noteEffect(expression, steps);
  }
}

/// Whether [assignment] replaces what the step before has put into the same
/// variable. A value that is built on the old one, or that is the same in every
/// step, does not depend on who comes last.
bool _isOverwriting(
  /// An assignment in the loop's body.
  AssignmentExpression assignment,

  /// The record of the loop around it.
  _Steps steps,
) {
  final target = assignment.leftHandSide;
  if (assignment.operator.type != TokenType.EQ) return false;
  if (target is IndexExpression) return false;
  final written = _variablesIn(target);
  final read = _variablesIn(assignment.rightHandSide);
  return written.every(steps.isShared) &&
      !written.any(read.contains) &&
      !read.every(steps.isShared);
}

/// Records the effect of [expression], whose value nobody uses.
void _noteEffect(
  /// The expression of a statement.
  Expression expression,

  /// The record to fill.
  _Steps steps,
) {
  switch (expression) {
    case AwaitExpression(:final expression):
      if (_isSharedEffect(expression, steps)) steps.isSettled = true;
    case MethodInvocation(:final realTarget?):
      steps.change(realTarget);
    case CascadeExpression(:final target):
      steps.change(target);
  }
}

/// Whether [call], awaited for nothing but its effect, acts on something
/// that all [steps] share.
bool _isSharedEffect(
  /// The awaited expression.
  Expression call,

  /// The record of the loop around it.
  _Steps steps,
) {
  if (call is InstanceCreationExpression) return _isDelay(call);
  // A promise of a browser, turned into a future.
  if (call is PropertyAccess) return _isSharedEffect(call.realTarget, steps);
  if (call is! MethodInvocation) return false;
  final target = call.realTarget;
  if (target == null) return _isOwnFunction(call.methodName.element);
  if (isFutureTypedExpression(target)) return _isSharedEffect(target, steps);
  if (target is ThisExpression) return true;
  final variables = _variablesIn(target);
  return variables.isNotEmpty && variables.every(steps.isShared);
}

/// Whether [function] is an instance method or a local function, which both
/// work on what is around them.
bool _isOwnFunction(
  /// The element of a call without a target.
  Element? function,
) =>
    function is LocalFunctionElement ||
    function is MethodElement && !function.isStatic;

/// Whether [creation] is `Future.delayed(...)`.
bool _isDelay(
  /// The awaited constructor call.
  InstanceCreationExpression creation,
) {
  final constructor = creation.constructorName;
  return constructor.name?.name == 'delayed' &&
      constructor.type.element?.library?.isDartAsync == true;
}

/// The variables, parameters and fields that [root] mentions.
///
/// The name on the left of an assignment has no element of its own, so the
/// one that the assignment writes stands in for it.
Set<Element> _variablesIn(
  /// The expression to search.
  Expression root,
) {
  final found = <Element>{};

  /// Adds the variables below [node].
  void walk(
    /// The current node.
    AstNode node,
  ) {
    if (node is SimpleIdentifier) {
      final element = node.element ?? _writtenBy(node);
      final variable = element is PropertyAccessorElement
          ? element.variable
          : element;
      if (variable is VariableElement) found.add(variable);
    }
    for (final child in node.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(root);
  return found;
}

/// The element that the assignment around [name] writes, when [name] is what
/// it assigns to.
Element? _writtenBy(
  /// A name without an element of its own.
  SimpleIdentifier name,
) {
  AstNode node = name;
  while (node.parent is PrefixedIdentifier || node.parent is PropertyAccess) {
    node = node.parent!;
  }
  final parent = node.parent;
  return parent is CompoundAssignmentExpression ? parent.writeElement : null;
}
