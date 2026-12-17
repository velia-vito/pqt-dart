import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config_store.dart';
import '../pqt_config_access.dart';

/// Reports an unusable `pqt_dart.yaml` as a diagnostic.
///
/// The plugin cannot print, so config validation errors surface here (PLAN
/// Phase 2: "validation errors surface as diagnostics"): exactly ONE
/// WARNING per analysis run, at the first code token of the first file the
/// run reaches — or at offset 0 for a file without code. A missing config
/// file is normal and stays quiet.
///
/// This is infrastructure, not a quality gate: it is always enabled and
/// reads no gate configuration — the config it reports on is exactly what
/// may be broken. Deduplication is structural twice over: a single
/// dedicated rule keeps the error from fanning out across the gate rules,
/// and a rule-level latch (T8-B3: the per-file behaviour spammed every
/// unit of a run) keeps it from repeating per file — the FIRST unit of a
/// run to reach the error claims the run's report slot; every other unit
/// stays quiet. A re-analysis of the claiming unit re-reports: the driver
/// may resolve one unit more than once per run, and a same-unit
/// suppression would drop the warning entirely. The latch lives on the
/// rule instance, whose lifetime is one analysis run.
class ConfigErrorRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_config_error',
    'Invalid pqt_dart.yaml; default settings are in effect: {0}',
    correctionMessage: 'Fix the config file, or delete it to use the defaults.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Optional config store override; `null` falls back to the
  /// process-wide store when reporting.
  final ConfigStore? _store;

  /// The unit path that holds this run's report slot (T8-B3 latch),
  /// or `null` while no unit has reported.
  String? _reportedUnit;

  /// Creates the rule.
  ///
  /// The optional positional config store exists for tests; production
  /// uses the process-wide [sharedConfigStore].
  ConfigErrorRule([
    /// The injected config store override, or null to fall back to the
    /// process-wide store when reporting (tests only).
    this._store,
  ]) : super(
         name: 'pqt_config_error',
         description: 'Unusable pqt_dart.yaml surfaced as a diagnostic.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Claims this run's report slot for [unitPath] (T8-B3 latch).
  ///
  /// The first unit to carry the error claims the slot and reports;
  /// every OTHER unit of the run is then suppressed -- that is the
  /// once-per-run behaviour. A re-analysis of the CLAIMING unit
  /// re-claims and re-reports: the analysis driver may resolve one
  /// unit more than once per run (probe evidence, T8-B3), and a
  /// same-unit suppression would drop the warning entirely.
  bool _claimReportSlot(
    /// The path of the unit claiming this run's report slot.
    String unitPath,
  ) {
    if (_reportedUnit != null && _reportedUnit != unitPath) return false;
    _reportedUnit = unitPath;
    return true;
  }

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Visitor(this, context, _store));
  }
}

/// Visits one compilation unit and reports the package's config error,
/// if any, at the first code token — but only while this unit holds the
/// run's report slot (T8-B3 latch: the first unit carrying the error
/// wins; other units stay quiet; a re-analysis of the claiming unit
/// re-reports).
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final ConfigErrorRule rule;

  /// The analysis context used to consult the config.
  final RuleContext _context;

  /// The injected config store override, or null to fall back to the
  /// process-wide store when reporting (tests only).
  final ConfigStore? _store;

  /// Creates the visitor for one file's analysis.
  _Visitor(
    /// The rule instance whose diagnostics are reported.
    this.rule,

    /// The analysis context used to consult the config.
    this._context,

    /// The injected config store override, or null to fall back to the
    /// process-wide store when reporting (tests only).
    this._store,
  );

  /// Gates this file: if the config carries an error AND this unit holds
  /// (or may claim) the run's report slot, reports at the first code
  /// token (offset 0 for a file without code). Otherwise stays quiet —
  /// either the config is healthy, or another unit of this run already
  /// claimed the slot (T8-B3).
  @override
  void visitCompilationUnit(
    /// The file being analyzed.
    CompilationUnit node,
  ) {
    final message = pqtConfigResultFor(_context, store: _store).errorMessage;
    if (message == null) return;
    // Once per run (T8-B3): the first unit carrying the error claims
    // the report slot; every other unit stays quiet, while a re-analysis
    // of the claiming unit re-reports. The anchor stays the reporting
    // unit's first code token.
    if (!rule._claimReportSlot(_context.definingUnit.file.path)) return;
    // Report at the first code token; a file without code reports at 0.
    Token? anchor;
    for (Token? token = node.beginToken; token != null; token = token.next) {
      if (token.type == TokenType.EOF) break;
      // Comments are not part of the main token chain; the guards keep
      // the walk exact even if that ever changes, and skip synthetic
      // tokens (no source position).
      if (token is CommentToken) continue;
      if (token.offset < 0) continue;
      anchor = token;
      break;
    }
    if (anchor != null) {
      rule.reportAtToken(anchor, arguments: [message]);
    } else {
      rule.reportAtSourceRange(SourceRange(0, 0), arguments: [message]);
    }
  }
}
