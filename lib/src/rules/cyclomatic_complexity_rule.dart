import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import 'function_gate.dart';

/// Reports functions whose cyclomatic complexity (McCabe: 1 + the number
/// of decisions) exceeds the configured limit
/// (`cyclomatic_complexity.limit`, default 10).
///
/// Increment model (Dart-tools convention):
///
/// * +1 per `if` (every `else if` is its own `if`), per loop kind (`for`,
///   `for-in`, `while`, `do-while`), per `case` label (fall-through labels
///   are separate members and count individually), per `catch` clause, per
///   ternary, per `&&`/`||` occurrence (NOT run-based like cognitive
///   complexity), and per `??`.
/// * Plain `else`, `default`, `finally`, and `??=` add nothing.
/// * Switch-expression arms count like `case` labels; a bare wildcard
///   (`_ =>` without a guard) is the default arm and adds nothing.
///
/// Closures (function expressions) count toward the enclosing named
/// function; nested *named* functions are measured independently and do not
/// contribute to the enclosing function's score.
///
/// Standalone function expressions — the outermost closure not lexically
/// inside a named function declaration — are measured on their own; the
/// diagnostic points at the whole expression.
///
/// The increment model lives in `lib/src/support/function_metrics.dart`
/// (shared with the maintainability index — single source of truth).
class CyclomaticComplexityRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_cyclomatic_complexity',
    '{0} has a cyclomatic complexity of {1}, exceeding the limit of {2}.',
    correctionMessage:
        'Split the function into smaller ones, or flatten its decisions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  CyclomaticComplexityRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'cyclomatic_complexity',
         code,
         description: 'Cyclomatic complexity per function.',
         config: config,
         check: _checkCyclomatic,
       );
}

/// Reports function bodies whose cyclomatic complexity exceeds the limit.
void _checkCyclomatic(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) => checkBodyMetric(gate, shape, cyclomaticComplexity);
