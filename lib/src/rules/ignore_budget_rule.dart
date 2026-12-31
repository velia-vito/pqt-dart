import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';

/// Reports files whose inline `// ignore:` / `// ignore_for_file:`
/// directive count exceeds the configured limit (`ignore_budget.limit`,
/// default 0; `pqt_only` defaults to `true`, counting only directives
/// targeting `pqt_dart/` or `pqt_*` codes).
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

  /// Regex matching an analyzer ignore directive line comment.
  static final RegExp _ignoreDirective = RegExp(
    r'^//\s*ignore(?:_for_file)?\s*:(.*)$',
  );

  /// Regex matching a pqt_dart diagnostic code inside an ignore list.
  static final RegExp _pqtCode = RegExp(r'\bpqt_(?:dart/)?[a-z_]+\b');

  /// Creates the rule with an optional injected configuration.
  IgnoreBudgetRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(code, 'Inline ignore directive budget per file.', config);

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = openGateConfig(context, 'ignore_budget');
    if (config == null) return;
    registry.addCompilationUnit(
      this,
      _Visitor(
        this,
        config.limit('ignore_budget')!,
        context,
        config.ignoreBudgetPqtOnly,
      ),
    );
  }
}

/// Counts `// ignore:` and `// ignore_for_file:` comments per unit.
class _Visitor extends PqtUnitVisitor {
  /// Whether to count only suppressions targeting `pqt_dart` codes.
  final bool _pqtOnly;

  /// Binds rule, limit, context, and [_pqtOnly].
  _Visitor(
    /// The reporting rule.
    super.rule,

    /// Maximum allowed ignore directives per file.
    super.limit,

    /// Analysis context locating the analyzed file.
    super.context,

    /// Whether to count only suppressions targeting `pqt_dart` codes.
    this._pqtOnly,
  );

  /// Scans [node] and reports when counted ignore directives exceed [limit].
  @override
  void visitCompilationUnit(
    /// The visited compilation unit whose comments are scanned.
    CompilationUnit node,
  ) => scanUnitComments(this, node, _countsAsIgnore);

  /// Whether [lexeme] is a counted ignore directive comment.
  bool _countsAsIgnore(
    /// Raw lexeme of the comment token.
    String lexeme,
  ) {
    if (lexeme.startsWith('///')) return false;
    final match = IgnoreBudgetRule._ignoreDirective.firstMatch(lexeme.trim());
    if (match == null) return false;
    if (!_pqtOnly) return true;
    return IgnoreBudgetRule._pqtCode.hasMatch(match.group(1) ?? '');
  }
}
