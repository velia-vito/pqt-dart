import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import 'class_gate.dart';

/// Reports class-like declarations whose code-line count exceeds the
/// configured limit (`class_sloc.limit`, default 300).
///
/// Counts distinct lines occupied by non-comment, non-synthetic code
/// tokens inside the declaration's span (reusing [codeLineCount] so line
/// semantics match `pqt_sloc`).
class ClassSlocRule extends PqtClassRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_class_sloc',
    '{0} has {1} lines of code, exceeding the limit of {2}.',
    correctionMessage:
        'Split the declaration into smaller, more focused types.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  ClassSlocRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'class_sloc',
         code,
         description: 'Lines of code per class-like declaration.',
         config: config,
         check: _checkClassSloc,
       );
}

/// Measures distinct code lines inside [node] and reports when over limit.
void _checkClassSloc(
  /// Active gate state.
  ClassGate gate,

  /// Class-like declaration being measured.
  AnnotatedNode node,
) {
  final unit = node.thisOrAncestorOfType<CompilationUnit>();
  if (unit == null) return;
  final lines = codeLineCount(node, unit);
  reportClassWhenOver(gate, node, classLikeElement(node), lines);
}
