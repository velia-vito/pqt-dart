import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import 'function_gate.dart';

/// Reports functions with more `catch` clauses that swallow the exception than
/// the limit (`swallowed_errors`, default 0). A clause swallows it when it is
/// empty, or when it neither uses the exception that it names nor throws.
///
/// An empty one is accepted with a comment that says why, if it is for one
/// certain exception (`on NotFound`, not `on Exception` or `on Object`): that is
/// a decision, not an oversight. It may also catch everything when the `try`
/// awaits a browser's promise (`await promise.toDart`): a browser refuses with a
/// JavaScript value, which has no Dart type to name.
///
/// `catch (_)` is no exception: this name is the clearest way to swallow. A
/// `throw` in a closure counts if the closure is called right there or given to
/// a call; one that is called through a variable is not seen.
class SwallowedErrorsRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_swallowed_errors',
    '{0} has {1} catch clauses that swallow the exception, exceeding '
        'the limit of {2}.',
    correctionMessage:
        'Use, log or rethrow the caught exception instead of swallowing it.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  SwallowedErrorsRule([PqtConfig? config])
    : super(
        'swallowed_errors',
        code,
        description: 'Catch clauses that swallow the exception per function.',
        config: config,
        check: (gate, shape) => reportEach(
          gate,
          shape,
          nodesIn(shape, (node) => node is CatchClause && _isSwallowed(node)),
        ),
      );
}

/// Whether [clause] swallows its exception.
bool _isSwallowed(
  /// The clause to test.
  CatchClause clause,
) {
  final body = clause.body;
  if (body.statements.isEmpty) {
    final isExplained = body.rightBracket.precedingComments != null;
    return !isExplained ||
        !_namesCertainException(clause) && !_awaitsPromise(clause.parent);
  }
  final exception = clause.exceptionParameter?.declaredFragment?.element;
  return exception != null &&
      !_throws(body) &&
      !body.contains((node) => node is Identifier && node.element == exception);
}

/// Types that stand for any failure rather than a certain one.
const Set<String> _anyFailure = <String>{'Object', 'Exception', 'Error'};

/// Whether [clause] is for one exception rather than for any failure.
bool _namesCertainException(
  /// The clause to test.
  CatchClause clause,
) {
  final element = clause.exceptionType?.type?.element;
  return element is InterfaceElement &&
      !(element.library.isDartCore && _anyFailure.contains(element.name));
}

/// Whether the body of [statement] awaits `promise.toDart`.
bool _awaitsPromise(
  /// The `try` around a clause.
  AstNode? statement,
) =>
    statement is TryStatement &&
    statement.body.nodesWhere((node) {
      final name = switch (node) {
        AwaitExpression(expression: PropertyAccess(:final propertyName)) =>
          propertyName,
        AwaitExpression(expression: PrefixedIdentifier(:final identifier)) =>
          identifier,
        _ => null,
      };
      return name?.name == 'toDart' &&
          name?.element?.library?.uri.toString() == 'dart:js_interop';
    }, isEdge: isFunction).isNotEmpty;

/// Whether [node] throws, by itself or in a closure that is called there.
bool _throws(
  /// The node to search.
  AstNode node,
) {
  if (node is ThrowExpression || node is RethrowExpression) return true;
  if (node is FunctionExpression && !_isCalled(node)) return false;
  return node.childNodes.any(_throws);
}

/// Whether [closure] is called right away or is an argument of a call.
bool _isCalled(
  /// The closure to test.
  FunctionExpression closure,
) {
  final callee = withParentheses(closure);
  final parent = closure.parent;
  return switch (callee.parent) {
        InvocationExpression(:final function) => function == callee,
        _ => false,
      } ||
      parent is NamedArgument ||
      parent is ArgumentList &&
          (parent.parent is InvocationExpression ||
              parent.parent is InstanceCreationExpression);
}
