import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';

/// Reports files whose debt-marker count exceeds the configured limit
/// (`debt_markers.limit`, default 10).
///
/// Counting semantics:
///
/// * A marker is one of the four uppercase tokens TODO, FIXME, HACK or
///   XXX, matched case-sensitively at word boundaries. Lowercase or
///   mixed-case prose ("todo", "hackathon", "TODOS") never counts.
/// * Each comment containing at least one marker counts once, even when
///   it holds several markers. Markers inside string literals never count.
/// * Leading and trailing comments both count.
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

  /// The four markers, matched case-sensitively at word boundaries.
  static final _marker = RegExp(r'\b(TODO|FIXME|HACK|XXX)\b');

  /// Creates the rule with an optional injected configuration.
  DebtMarkersRule([
    /// The optional config override, or `null` to consult the project's
    /// `pqt_dart.yaml` at analysis time.
    PqtConfig? config,
  ]) : super(code, 'Debt markers per file.', config);

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = openGateConfig(context, 'debt_markers');
    if (config == null) return;
    registry.addCompilationUnit(
      this,
      _Visitor(this, config.limit('debt_markers')!, context),
    );
  }
}

/// Walks the unit's comment chain counting debt-marker comments.
class _Visitor extends PqtUnitVisitor {
  /// Binds rule, limit, and context via the scaffold base class.
  _Visitor(
    /// The rule that reports the violation when the limit is exceeded.
    super.rule,

    /// The maximum number of debt-marker comments allowed per file.
    super.limit,

    /// The analysis context locating the analyzed file.
    super.context,
  );

  /// Reports the unit when matching debt-marker comments exceed [limit].
  @override
  void visitCompilationUnit(
    /// The visited compilation unit whose comments are scanned.
    CompilationUnit node,
  ) => scanUnitComments(this, node, DebtMarkersRule._marker.hasMatch);
}
