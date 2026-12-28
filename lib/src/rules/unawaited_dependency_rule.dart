import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/async_analysis.dart';
import 'function_gate.dart';

/// Reports unawaited `Future`-returning calls that create ordering hazards
/// (`unawaited_dependency.limit`, default 0 — fire on any occurrence):
///
/// * **Async-in-sync:** calling a `Future`-returning function in a
///   synchronous function without returning, assigning, chaining, or
///   wrapping in `dart:async`'s `unawaited(...)`.
/// * **Dependent code after unawaited call:** inside an `async` function,
///   firing a `Future`-returning call without `await` when subsequent
///   statements in the same block reference the same receiver, variable,
///   parameter, or field before the `Future` can return.
///
/// Static analysis caveat: aliasing across objects and cross-function
/// state mutation cannot be proven in general. Intentional fire-and-forget
/// calls should be wrapped in `unawaited(...)` from `dart:async`.
class UnawaitedDependencyRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_unawaited_dependency',
    '{0} has {1} unawaited async calls with ordering hazards, '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Await the Future before dependent code runs, return it, or wrap '
        'intentional fire-and-forget calls in unawaited(...).',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  UnawaitedDependencyRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'unawaited_dependency',
         code,
         description: 'Unawaited Future calls in sync or dependent code.',
         config: config,
         check: _checkUnawaitedDependency,
       );
}

/// Checks [shape]'s body for async-in-sync and dependent unawaited calls.
void _checkUnawaitedDependency(FunctionGate gate, FunctionShape shape) {
  final body = shape.body;
  if (body == null) return;
  final isAsync = isAsyncBody(body);
  final ownFn = shape.owner is FunctionDeclaration
      ? (shape.owner as FunctionDeclaration).functionExpression
      : null;
  final occurrences = <AstNode>[];
  walkSameFunctionScope(body, ownFn, (node) {
    if (node is! MethodInvocation && node is! FunctionExpressionInvocation) {
      return;
    }
    final expr = node as Expression;
    if (!isFireAndForgetFutureCall(expr)) return;
    if (!isAsync) {
      occurrences.add(expr);
      return;
    }
    final following = followingStatements(expr);
    if (hasDependentStatementAfter(expr, following)) {
      occurrences.add(expr);
    }
  });
  reportFunctionOccurrences(gate, shape, occurrences);
}
