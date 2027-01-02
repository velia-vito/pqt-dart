import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/async_analysis.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports functions with more futures that nobody waits for than the limit
/// (`unawaited_dependency`, default 0): every one in synchronous code that is
/// neither returned, kept nor wrapped in `unawaited(...)`, and in an `async`
/// function one that later statements get in the way of, see [isDisturbed].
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

  /// Creates the rule. Without [config], the settings of the package apply.
  UnawaitedDependencyRule([PqtConfig? config])
    : super(
        'unawaited_dependency',
        code,
        description: 'Unawaited Future calls in sync or dependent code.',
        config: config,
        check: _checkFutures,
        measuresClosures: true,
      );
}

/// Reports the futures in [shape] that nobody waits for. A closure for a named
/// parameter, such as `onPressed`, is left out: nobody could wait for it.
void _checkFutures(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) {
  final (:owner, :body, parameters: _, name: _) = shape;
  if (body == null) return;
  if (owner is FunctionExpression && owner.parent is NamedArgument) return;
  final isAsync = isAsyncBody(body);
  reportEach(
    gate,
    shape,
    body.nodesWhere(
      (node) =>
          (node is MethodInvocation || node is FunctionExpressionInvocation) &&
          _isHazard(node as Expression, isAsync: isAsync),
      isEdge: isFunction,
    ),
  );
}

/// Whether [call] returns a future that should have been awaited.
bool _isHazard(
  /// The call to test.
  Expression call, {

  /// Whether the function around it could await it.
  required bool isAsync,
}) {
  if (!isFutureTyped(call)) return false;
  switch (withParentheses(call).parent) {
    case final ExpressionStatement statement:
      return !isAsync || isDisturbed(call, statementsAfter(statement));
    case VariableDeclaration(
          :final declaredFragment,
          parent: VariableDeclarationList(
            parent: final VariableDeclarationStatement statement,
          ),
        )
        when isAsync:
      final future = declaredFragment?.element;
      return future is LocalVariableElement &&
          isDisturbed(call, statementsAfter(statement), future: future);
    default:
      return false;
  }
}
