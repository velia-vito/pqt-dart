import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'function_gate.dart';

/// Reports functions with more `bool` parameters than the limit
/// (`flag_arguments`, default 1). The resolved type decides, so `bool?` and other
/// names for it count, and `List<bool>` does not; see [parameterCheck] for the
/// parameters that do not count.
class FlagArgumentsRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_flag_arguments',
    '{0} has {1} boolean parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Pass fewer boolean flags; consider an enum or separate '
        'functions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  FlagArgumentsRule([PqtConfig? config])
    : super(
        'flag_arguments',
        code,
        description: 'Boolean parameters (positional and named) per function.',
        config: config,
        check: parameterCheck(_isFlag),
      );
}

/// Whether [parameter] is a `bool`.
bool _isFlag(
  /// The parameter to test.
  FormalParameter parameter,
) => parameter.declaredFragment?.element.type.isDartCoreBool ?? false;
