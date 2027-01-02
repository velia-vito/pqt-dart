import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/loop_order.dart';
import 'function_gate.dart';

/// Reports functions with more `await` expressions inside loops than the
/// configured limit (`await_in_loop.limit`, default 0 — fire on any
/// occurrence).
///
/// Counting semantics:
///
/// * An `await` counts when the ancestor chain from the await up to the
///   measured function hits a LOOP before any function boundary, and the
///   steps of that loop might be independent. Loops are for/for-in/while/
///   do-while statements and collection-for (`ForElement`).
/// * A loop whose steps have to run in order is no finding, because
///   `Future.wait` could not replace it (see [isOrderBoundLoop]).
/// * Test files are not measured.
/// * A `for await` loop's implicit await is the loop's `awaitKeyword`
///   TOKEN — no [AwaitExpression] node exists for it. The loop node
///   itself is collected as ONE occurrence and counts when it sits
///   inside another loop: its implicit await runs per iteration of the
///   outer loop (T8-B1 await-for fix; spec T8-B1: `await for` inside a
///   loop counts).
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
/// Reporting is per occurrence (T8-B1 anchor fix): when a scope's
/// in-loop count exceeds the limit, EVERY in-loop occurrence carries a
/// diagnostic anchored at the occurrence itself — the [AwaitExpression],
/// or the loop node for a `for await` header — each reporting the
/// scope's total count and the limit.
///
/// There is no standard await-in-loop lint; the correction suggests
/// `Future.wait` for the sequential-await smell.
class AwaitInLoopRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_await_in_loop',
    '{0} has {1} awaits inside loops, exceeding the limit of {2}.',
    correctionMessage:
        'Awaits inside a loop run one after another; consider Future.wait '
        'to run them concurrently, in batches if there can be many.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  AwaitInLoopRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'await_in_loop',
         code,
         description: 'Awaits inside loops per function.',
         config: config,
         check: _checkAwaitInLoop,
       );

  /// Tests are left out: they run their steps in order on purpose, and
  /// nobody waits for them to be faster.
  @override
  bool get skipsTests => true;
}

/// Reports functions whose in-loop awaits exceed the limit.
void _checkAwaitInLoop(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final scope = shape.owner;
  final ownFunction = scope is FunctionDeclaration
      ? scope.functionExpression
      : null;
  final found = <AstNode>[];
  for (final child in scope.childEntities.whereType<AstNode>()) {
    _collectAwaitNodes(child, found);
  }
  final occurrences = <AstNode>[
    for (final node in found)
      if (_isInFreeLoop(node, scope, ownFunction)) node,
  ];
  reportFunctionOccurrences(gate, shape, occurrences);
}

/// Collects each await occurrence in [node]'s subtree into [out], skipping
/// nested local functions.
void _collectAwaitNodes(
  /// The subtree node currently being walked.
  AstNode node,

  /// Accumulator of await occurrences.
  List<AstNode> out,
) {
  if (node is AwaitExpression) out.add(node);
  if (node is ForStatement && node.awaitKeyword != null) {
    out.add(node);
  } else if (node is ForElement && node.awaitKeyword != null) {
    out.add(node);
  }
  if (node is FunctionDeclaration) return;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _collectAwaitNodes(child, out);
  }
}

/// Whether the innermost loop around [awaitNode], within the measured
/// [scope], might run its steps at the same time.
bool _isInFreeLoop(
  /// The await expression or await-for loop being classified.
  AstNode awaitNode,

  /// The declaration whose body is measured.
  AstNode scope,

  /// The scope's own FunctionExpression wrapper, not a boundary.
  AstNode? ownFunctionExpression,
) {
  AstNode child = awaitNode;
  for (
    AstNode? current = awaitNode.parent;
    current != null && current != scope;
    child = current, current = current.parent
  ) {
    if (_isLoop(current)) {
      if (_isOncePerLoopHeader(current, child, awaitNode)) continue;
      return !isOrderBoundLoop(current);
    }
    if (_isFunctionBoundary(current) && current != ownFunctionExpression) {
      return false;
    }
  }
  return false;
}

/// Whether [awaitNode] sits in a loop header part that executes only once
/// before iteration begins (`for (final x in await load())` iterable or a
/// C-style `for`'s initializer).
bool _isOncePerLoopHeader(
  /// Enclosing `for` statement or collection `for` element.
  AstNode loop,

  /// Direct child of [loop] leading down to [awaitNode].
  AstNode child,

  /// The `await` expression being classified.
  AstNode awaitNode,
) {
  ForLoopParts? parts;
  if (loop is ForStatement) {
    parts = loop.forLoopParts;
  } else if (loop is ForElement) {
    parts = loop.forLoopParts;
  }
  if (parts == null || child != parts) return false;
  if (parts is ForEachParts) {
    return _isDescendantOrSelf(awaitNode, parts.iterable);
  }
  if (parts is ForPartsWithDeclarations) {
    return _isDescendantOrSelf(awaitNode, parts.variables);
  }
  if (parts is ForPartsWithExpression) {
    final init = parts.initialization;
    return init != null && _isDescendantOrSelf(awaitNode, init);
  }
  return false;
}

/// Whether [node] is [ancestor] itself or contained inside it.
bool _isDescendantOrSelf(
  /// Starting AST node.
  AstNode node,

  /// Candidate ancestor node.
  AstNode ancestor,
) {
  for (AstNode? current = node; current != null; current = current.parent) {
    if (current == ancestor) return true;
  }
  return false;
}

/// Whether [node] is a loop form counted by the gate.
bool _isLoop(
  /// The node to classify.
  AstNode node,
) =>
    node is ForStatement ||
    node is ForElement ||
    node is WhileStatement ||
    node is DoStatement;

/// Whether [node] is a function boundary that stops await attribution.
bool _isFunctionBoundary(
  /// The node to classify.
  AstNode node,
) =>
    node is FunctionDeclaration ||
    node is MethodDeclaration ||
    node is ConstructorDeclaration ||
    node is FunctionExpression;
