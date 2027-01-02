import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';

/// Reports files with more `// ignore:` and `// ignore_for_file:` comments than the
/// limit (`ignore_budget`, default 3). Unless `pqt_only` is off, only those for a
/// rule of this package count.
class IgnoreBudgetRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_ignore_budget',
    '{0} has {1} inline ignore directives, exceeding the limit of {2}.',
    correctionMessage:
        'Fix the underlying warnings or adjust the rule config instead of '
        'accumulating inline suppressions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  IgnoreBudgetRule([PqtConfig? config])
    : super(
        'ignore_budget',
        code,
        description: 'Inline ignore directive budget per file.',
        config: config,
        check: _checkDirectives,
      );
}

/// Finds a directive in a comment, with the rules that it is for.
final RegExp _directive = RegExp(r'^//\s*ignore(?:_for_file)?\s*:(.*)$');

/// Finds a rule of this package.
final RegExp _pqtCode = RegExp(r'\bpqt_(?:dart/)?[a-z_]+\b');

/// Reports [unit] when it has too many directives.
void _checkDirectives(
  /// The open gate.
  Gate gate,

  /// The file to measure.
  CompilationUnit unit,
) => checkComments(gate, unit, (comment) {
  final rules = _directive.firstMatch(comment.trim())?.group(1);
  return rules != null &&
      (!gate.config.ignoreBudgetPqtOnly || _pqtCode.hasMatch(rules));
});
