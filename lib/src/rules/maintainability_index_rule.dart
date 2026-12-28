import 'dart:math' as math;

import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/function_metrics.dart';
import 'function_gate.dart';

/// Reports functions whose Maintainability Index falls below the
/// configured limit (`maintainability_index.limit`, default 40).
///
/// The index (community-normalized Coleman-style formula) combines the
/// three per-function measures pqt_dart already gates on:
///
/// ```
/// MI = (171 - 5.2*ln(V) - 0.23*G - 16.2*ln(S+1)) * 100 / 171
/// ```
///
/// * V — Halstead volume of the declaration (tokenization shared with
///   `pqt_halstead_volume`).
/// * G — cyclomatic complexity of the body (increments shared with
///   `pqt_cyclomatic_complexity`). Adjudicated (T8-B3): a `catch (_)`
///   wildcard clause is NOT special-cased in G — it adds its per-clause
///   increment like any other catch clause. Whether such a clause
///   SWALLOWS is pqt_swallowed_errors' separate question, recorded in
///   that rule's doc (a distinct adjudication, not a copy).
/// * S — lines of code in the declaration's span (`pqt_sloc` semantics:
///   lines occupied by code tokens; nested named declarations excluded
///   like V and G).
///
/// The result is clamped to 0..100. Community bands: >= 85 highly
/// maintainable, 65-85 moderate, < 65 low.
///
/// Unlike every other gate the direction is INVERTED: a high index is
/// good, so the gate fires when MI < limit.
///
/// Scoping matches the function family: named declarations and standalone
/// function expressions are measured. Bodyless forms (abstract methods,
/// semicolon-bodied constructors) measure from their header tokens — on
/// analyzer 14.7.0 they carry a non-null empty body, so G = 1 and S = 1
/// (family precedent: the halstead gate measures abstract methods too).
class MaintainabilityIndexRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_maintainability_index',
    '{0} has a maintainability index of {1}, below the limit of {2}.',
    correctionMessage: 'Split the function or reduce its size and complexity.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  MaintainabilityIndexRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'maintainability_index',
         code,
         description: 'Maintainability index per function.',
         config: config,
         check: _checkMaintainability,
       );
}

/// Reports functions whose maintainability index falls below the limit.
void _checkMaintainability(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final body = shape.body;
  if (body == null) return;
  final volume = halsteadVolume(shape.owner);
  if (volume <= 0) return;
  final unit = gate.context.currentUnit?.unit;
  if (unit == null) return;
  final complexity = cyclomaticComplexity(body);
  final sloc = codeLineCount(shape.owner, unit);
  final index = _maintainabilityIndex(volume, complexity, sloc);
  if (index < gate.limit) {
    reportFunctionMetric(gate, shape, index.toStringAsFixed(2));
  }
}

/// Coleman et al. original raw Maintainability Index intercept.
const double _miMaxRaw = 171;

/// Halstead volume weight in the Coleman Maintainability Index formula.
const double _miVolumeWeight = 5.2;

/// Cyclomatic complexity weight in the Coleman Maintainability Index formula.
const double _miComplexityWeight = 0.23;

/// Source-line weight in the Coleman Maintainability Index formula.
const double _miSlocWeight = 16.2;

/// Upper bound of the normalized Maintainability Index scale.
const double _miScaleMax = 100;

/// Lower bound of the normalized Maintainability Index scale.
const double _miScaleMin = 0;

/// The community-normalized Coleman-style index, clamped to 0..100.
double _maintainabilityIndex(
  /// Halstead volume of the measured body.
  double volume,

  /// Cyclomatic complexity of the measured body.
  int complexity,

  /// Lines of code in the declaration's span.
  int sloc,
) {
  final raw =
      _miMaxRaw -
      _miVolumeWeight * math.log(volume) -
      _miComplexityWeight * complexity -
      _miSlocWeight * math.log(sloc + 1);
  final normalized = raw * _miScaleMax / _miMaxRaw;
  if (normalized < _miScaleMin) return _miScaleMin;
  if (normalized > _miScaleMax) return _miScaleMax;
  return normalized;
}
