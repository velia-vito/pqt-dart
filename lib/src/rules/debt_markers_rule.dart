import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';

/// Reports files with more debt markers than the limit (`debt_markers`, default
/// 10). A comment with at least one of TODO, FIXME, HACK and XXX counts once. Only
/// whole words in capitals do, and never those in strings.
class DebtMarkersRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_debt_markers',
    '{0} has {1} debt-marker comments (TODO/FIXME/HACK/XXX), '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Resolve the debt markers or track them in the issue tracker '
        'instead of the source.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  DebtMarkersRule([PqtConfig? config])
    : super(
        'debt_markers',
        code,
        description: 'Debt markers per file.',
        config: config,
        check: (gate, unit) => checkComments(gate, unit, _marker.hasMatch),
      );
}

/// Finds a debt marker in a comment.
final RegExp _marker = RegExp(r'\b(TODO|FIXME|HACK|XXX)\b');
