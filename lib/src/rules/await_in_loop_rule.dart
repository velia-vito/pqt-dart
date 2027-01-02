import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/loop_order.dart';
import 'function_gate.dart';

/// Reports functions with more awaits in loops than the limit
/// (`await_in_loop`, default 0), if the steps of the loop might be independent
/// (see [isOrderBoundLoop]). The innermost loop decides, and a closure in a
/// loop is no part of it: it runs when it is called. `await for` counts as an
/// await of the loop around it. Tests are not measured: they run their steps in
/// order on purpose, and nobody waits for them to be faster.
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

  /// Creates the rule. Without [config], the settings of the package apply.
  AwaitInLoopRule([PqtConfig? config])
    : super(
        'await_in_loop',
        code,
        description: 'Awaits inside loops per function.',
        config: config,
        check: (gate, shape) => reportEach(
          gate,
          shape,
          nodesIn(shape, (node) => _awaits(node) && _isInFreeLoop(node)),
        ),
        skipsTests: true,
      );
}

/// Whether [node] waits for something. `await for` has no expression for it.
bool _awaits(
  /// The node to test.
  AstNode node,
) => switch (node) {
  AwaitExpression() => true,
  ForStatement(:final awaitKeyword) ||
  ForElement(:final awaitKeyword) => awaitKeyword != null,
  _ => false,
};

/// Whether the innermost loop around [node] might run its steps at the same
/// time. What a loop evaluates only once, at its start, is not in it.
bool _isInFreeLoop(
  /// Something that waits.
  AstNode node,
) {
  for (final around in node.ancestors) {
    if (isFunction(around)) return false;
    if (isLoop(around) && !_isAtStart(node, around)) {
      return !isOrderBoundLoop(around);
    }
  }
  return false;
}

/// Whether [node] is in the part of [loop] that runs once: what a `for-in` goes
/// through, or the first part of `for (;;)`.
bool _isAtStart(
  /// The node to test.
  AstNode node,

  /// A loop around it.
  AstNode loop,
) {
  final start = switch (loop) {
    ForStatement(:final forLoopParts) ||
    ForElement(:final forLoopParts) => switch (forLoopParts) {
      ForEachParts(:final iterable) => iterable,
      ForPartsWithDeclarations(:final variables) => variables,
      ForPartsWithExpression(:final initialization) => initialization,
      _ => null,
    },
    _ => null,
  };
  return start != null && (node == start || node.ancestors.contains(start));
}
