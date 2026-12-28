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

  @override
  bool get measuresEveryExpression => true;
}

/// Checks [shape]'s body for async-in-sync and dependent unawaited calls.
void _checkUnawaitedDependency(
  /// Active gate state.
  FunctionGate gate,

  /// Measured function shape.
  FunctionShape shape,
) {
  final body = shape.body;
  if (body == null) return;
  if (_isNamedVoidCallback(shape.owner)) return;
  final isAsync = isAsyncBody(body);
  final occurrences = collectNodesInBody(
    body,
    shape.owner,
    (
      /// Candidate AST node in the function body.
      AstNode node,
    ) =>
        (node is MethodInvocation || node is FunctionExpressionInvocation) &&
        _isHazard(node as Expression, isAsync: isAsync),
  );
  reportFunctionOccurrences(gate, shape, occurrences);
}

/// Whether [owner] is a closure passed directly as a named callback argument
/// (e.g. Flutter's `onPressed: () { Navigator.push(...); }`).
bool _isNamedVoidCallback(
  /// Function-like AST node being checked.
  AstNode owner,
) => owner is FunctionExpression && owner.parent is NamedArgument;

/// Whether [expr] is an unawaited async call with an ordering hazard.
bool _isHazard(
  /// Candidate invocation expression.
  Expression expr, {

  /// Whether the enclosing function body is async.
  required bool isAsync,
}) {
  if (isFireAndForgetFutureCall(expr)) {
    if (!isAsync) return true;
    return hasDependentStatementAfter(expr, followingStatements(expr));
  }
  if (!isAsync || !isFutureTypedExpression(expr)) return false;
  final assigned = assignedFutureVariable(expr);
  if (assigned == null) return false;
  final (variable, stmt) = assigned;
  return hasDependentStatementAfter(
    expr,
    statementsAfter(stmt),
    awaitedVar: variable,
  );
}
