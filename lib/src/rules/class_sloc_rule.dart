import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/function_metrics.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';

/// Reports class-like declarations with more lines of code than the limit
/// (`class_sloc`, default 300), counted like `pqt_sloc` with all members.
class ClassSlocRule extends PqtClassRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_class_sloc',
    '{0} has {1} lines of code, exceeding the limit of {2}.',
    correctionMessage:
        'Split the declaration into smaller, more focused types.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  ClassSlocRule([PqtConfig? config])
    : super(
        'class_sloc',
        code,
        description: 'Lines of code per class-like declaration.',
        config: config,
        check: _checkLines,
      );
}

/// Reports [node] when it has too many lines of code.
void _checkLines(
  /// The open gate.
  Gate gate,

  /// The declaration to measure.
  AnnotatedNode node,
) {
  final unit = node.thisOrAncestorOfType<CompilationUnit>();
  if (unit == null) return;
  reportClassWhenOver(gate, node, countLines(node.codeTokens, unit));
}
