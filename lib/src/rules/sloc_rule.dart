import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/function_metrics.dart';
import '../support/rule_scaffold.dart';

/// Reports files with more lines of code than the limit (`sloc`, default 1000).
/// Blank lines and lines with nothing but a comment do not count; each line of a
/// string over several lines does.
class SlocRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_sloc',
    '{0} has {1} lines of code, exceeding the limit of {2}.',
    correctionMessage: 'Split the file into smaller units.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  SlocRule([PqtConfig? config])
    : super(
        'sloc',
        code,
        description: 'Lines of code per file.',
        config: config,
        check: (gate, unit) =>
            reportFileWhenOver(gate, unit, countLines(unit.codeTokens, unit)),
      );
}
