import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import 'function_gate.dart';

/// Reports functions whose Halstead volume exceeds the configured limit
/// (`halstead_volume.limit`, default 1000).
///
/// Tokenization semantics:
///
/// * The token stream is the declaration's own span, from its first CODE
///   token ([AnnotatedNode.firstTokenAfterCommentAndMetadata]) through
///   [AstNode.end]. Doc comments and annotations are excluded — on
///   analyzer 14.7.0 a documented declaration's [AstNode.beginToken] IS
///   its doc-comment token (whose `next` is null; comments never join the
///   main chain), so starting there would measure nothing.
/// * Tokens of nested *named* functions are excluded — those declarations
///   are measured on their own. Closure tokens count toward the enclosing
///   function.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
/// * Operands are identifiers, literals (int, double, hexadecimal, string)
///   and the `true`/`false`/`null` keywords. Operators are TRUE operators
///   only — the explicit set in `function_metrics.dart`'s `_operatorTypes`
///   (arithmetic, relational, equality, logical, bitwise, shift,
///   assignment and compound-assignment operators, `!`, `++`/`--`, `?`,
///   `??`/`??=`, `?.`, `is`/`as`, `[]=`, cascade `..`/`?..` and spread
///   `...`/`...?`). Everything else — punctuation/delimiters, `=>`, `[]`
///   indexing, string-interpolation markers and non-operator keywords —
///   counts toward N only, keeping unskippable syntax out of n.
///   (T8-B3 doc refresh: this bullet previously claimed "every other
///   token is an operator"; the PINNED definition in
///   `function_metrics.dart`'s `halsteadVolume` doc governs. Adjudicated:
///   type names are identifiers, hence operand lexemes — in
///   `int f(int a) => a + b;` only `+` is an operator. Adjudicated and
///   DECLINED: counting `?.` as anything other than the scanner's single
///   QUESTION_PERIOD token — it stands as one operator lexeme, with no
///   special-casing.)
/// * N counts EVERY token occurrence of the stream (comments, synthetic
///   tokens and nested named declarations excluded); n is the number of
///   distinct operand lexemes plus distinct operator lexemes. The volume
///   is V = N * log2(n); V is 0 when n = 0. (T8-B3: the N clause
///   previously read "N1 + N2, total operator and operand occurrences".)
///
/// The computation lives in `lib/src/support/function_metrics.dart`
/// (shared with the maintainability index — single source of truth).
class HalsteadVolumeRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_halstead_volume',
    '{0} has Halstead volume {1}, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  HalsteadVolumeRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'halstead_volume',
         code,
         description: 'Halstead volume per function.',
         config: config,
         check: _checkHalstead,
       );
}

/// Reports function declarations whose Halstead volume exceeds the limit.
void _checkHalstead(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final volume = halsteadVolume(shape.owner);
  if (volume > gate.limit) {
    reportFunctionMetric(gate, shape, volume.toStringAsFixed(2));
  }
}
