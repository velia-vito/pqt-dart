import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import 'function_gate.dart';

/// Reports functions whose control flow nests deeper than the limit (`nesting`,
/// default 4). Branches, loop bodies and switch arms add a level, in statements as
/// in collections and ternaries; an `else if`, a closure, `try` and a plain block do
/// not. Conditions, headers and `when` guards stay on the level of the construct.
class NestingRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_nesting',
    '{0} has a control-flow nesting depth of {1}, exceeding the limit of {2}.',
    correctionMessage: 'Extract the deeply nested code into its own function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  NestingRule([PqtConfig? config])
    : super(
        'nesting',
        code,
        description: 'Control-flow block nesting depth per function.',
        config: config,
        check: bodyCheck(_depthIn),
      );
}

/// Returns the deepest level below [node], which is itself on [level].
int _depthIn(
  /// The node to measure.
  AstNode node, [

  /// How many constructs are around it.
  int level = 0,
]) {
  var deepest = level;
  for (final child in node.childNodes) {
    if (isNamedFunction(child)) continue;
    final depth = _depthIn(child, isBranch(node, child) ? level + 1 : level);
    if (depth > deepest) deepest = depth;
  }
  return deepest;
}
