import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/platform_types.dart';
import 'function_gate.dart';

/// Reports functions whose calls nest deeper in each other's arguments than the
/// limit (`call_nesting`, default 4): `f(g(h(x)))` has depth 3, and a chain like
/// `a.b().c()` has depth 1.
///
/// The pieces of a widget tree add no level: Flutter describes what is on the
/// screen by nesting them. Calls inside of the tree nest as anywhere else.
class CallNestingRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_call_nesting',
    '{0} has a call nesting depth of {1}, exceeding the limit of {2}.',
    correctionMessage: 'Flatten the call chain into intermediate variables.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  CallNestingRule([PqtConfig? config])
    : super(
        'call_nesting',
        code,
        description: 'Call-argument nesting depth.',
        config: config,
        check: bodyCheck(_depthIn),
      );
}

/// Returns the depth of the calls in [node], which is itself in the arguments of
/// [around] calls.
int _depthIn(
  /// The node to measure.
  AstNode node, [

  /// How many calls it is an argument of.
  int around = 0,
]) {
  final isLevel = _isCall(node) && !isWidgetTreePiece(node as Expression);
  final own = isLevel ? around + 1 : around;
  var deepest = own;
  for (final child in node.childNodes) {
    if (isNamedFunction(child)) continue;
    final depth = _depthIn(child, child is ArgumentList ? own : around);
    if (depth > deepest) deepest = depth;
  }
  return deepest;
}

/// Whether [node] is a call or creates an object.
bool _isCall(
  /// The node to test.
  AstNode node,
) =>
    node is InvocationExpression ||
    node is InstanceCreationExpression ||
    node is DotShorthandConstructorInvocation;
