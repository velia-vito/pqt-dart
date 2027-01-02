import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/platform_types.dart';
import 'function_gate.dart';

/// Reports functions whose call-argument nesting depth exceeds the
/// configured limit (`call_nesting.limit`, default 4).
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

  /// Creates the rule with an optional injected configuration.
  CallNestingRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'call_nesting',
         code,
         description: 'Call-argument nesting depth.',
         config: config,
         check: _checkCallNesting,
       );
}

/// Reports function bodies whose call nesting depth exceeds the limit.
void _checkCallNesting(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) => checkBodyMetric(gate, shape, _measureCallNesting);

/// Measures the maximum call-argument nesting depth of [body].
int _measureCallNesting(
  /// The function body to measure.
  AstNode body,
) => _visitDepth(body, 0, 0);

/// Recursively computes the maximum call-argument nesting depth under [node].
int _visitDepth(
  /// The node being visited.
  AstNode node,

  /// Nesting level of the argument lists enclosing [node].
  int argDepth,

  /// Deepest call-argument nesting seen so far.
  int maxDepth,
) {
  if (_isNestedFunctionBoundary(node)) return maxDepth;
  if (node is Expression && _isCallLike(node)) {
    return _visitCall(node, argDepth, maxDepth);
  }
  return _visitChildren(node, argDepth, maxDepth);
}

/// Scores a call-like [node], incrementing depth only inside its argument list,
/// and not at all for a piece of a widget tree.
int _visitCall(
  /// The call-like expression.
  Expression node,

  /// Nesting level enclosing the call itself.
  int argDepth,

  /// Deepest call-argument nesting seen so far.
  int maxDepth,
) {
  final depth = isWidgetTreePiece(node) ? argDepth : argDepth + 1;
  var best = depth > maxDepth ? depth : maxDepth;
  for (final child in node.childEntities.whereType<AstNode>()) {
    if (child is ArgumentList) {
      for (final argument in child.arguments) {
        best = _visitDepth(argument.argumentExpression, depth, best);
      }
    } else {
      best = _visitDepth(child, argDepth, best);
    }
  }
  return best;
}

/// Visits every AST child of [node] at the current [argDepth].
int _visitChildren(
  /// The node whose children are visited.
  AstNode node,

  /// Current argument-list nesting depth.
  int argDepth,

  /// Deepest call-argument nesting seen so far.
  int maxDepth,
) {
  var best = maxDepth;
  for (final child in node.childEntities.whereType<AstNode>()) {
    best = _visitDepth(child, argDepth, best);
  }
  return best;
}

/// Whether [node] starts a nested named function measured separately.
bool _isNestedFunctionBoundary(
  /// Candidate AST node.
  AstNode node,
) =>
    node is FunctionDeclaration ||
    node is MethodDeclaration ||
    node is ConstructorDeclaration ||
    node is FunctionDeclarationStatement;

/// Whether [node] is a call-like expression whose arguments nest calls.
bool _isCallLike(
  /// The node to classify.
  AstNode node,
) =>
    node is MethodInvocation ||
    node is FunctionExpressionInvocation ||
    node is InstanceCreationExpression ||
    node is DotShorthandInvocation ||
    node is DotShorthandConstructorInvocation;
