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
/// Phase 2: "validation errors surface as diagnostics"): one WARNING per
/// analyzed file of the affected package, at the first code token — or at
/// offset 0 for a file without code. A missing config file is normal and
/// stays quiet.
///
/// This is infrastructure, not a quality gate: it is always enabled and
/// reads no gate configuration — the config it reports on is exactly what
/// may be broken. Deduplication is structural: a single dedicated rule
/// reports once per file, so the error never fans out across the gate
/// rules.
class ConfigErrorRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_config_error',
    'Invalid pqt_dart.yaml; default settings are in effect: {0}',
    correctionMessage: 'Fix the config file, or delete it to use the defaults.',
    severity: DiagnosticSeverity.WARNING,
  );

  final ConfigStore? _store;

  /// Creates the rule.
  ///
  /// The optional positional config store exists for tests; production
  /// uses the process-wide [sharedConfigStore].
  ConfigErrorRule([this._store])
    : super(
        name: 'pqt_config_error',
        description: 'Unusable pqt_dart.yaml surfaced as a diagnostic.',
      );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Visitor(this, context, _store));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final ConfigErrorRule rule;
  final RuleContext _context;
  final ConfigStore? _store;

  _Visitor(this.rule, this._context, this._store);

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final message = pqtConfigResultFor(_context, store: _store).errorMessage;
    if (message == null) return;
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
