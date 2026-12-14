import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../pqt_config_access.dart';

/// Reports files whose lines-of-code count exceeds the configured limit
/// (`sloc.limit`, default 1000).
///
/// Counting semantics:
///
/// * A line counts when at least one CODE token occupies it. The count is
///   derived from the unit's main token chain, which never contains
///   comment tokens — blank lines and comment-only lines are therefore
///   excluded by construction.
/// * A `//` (or `///`) inside a string — including raw strings — is string
///   content, not a comment: the string token is in the chain and its
///   lines count.
/// * A token spanning several lines (multi-line strings) contributes
///   every line it covers.
///
/// The diagnostic is reported once per file, at the first code token.
class SlocRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_sloc',
    'File has {0} lines of code, exceeding the limit of {1}.',
    correctionMessage: 'Split the file into smaller units.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  SlocRule([this._config])
    : super(name: 'pqt_sloc', description: 'Lines of code per file.');

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('sloc') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('sloc')!;
    registry.addCompilationUnit(this, _Visitor(this, limit));
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final SlocRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final lineInfo = node.lineInfo;
    final codeLines = <int>{};
    Token? anchor;
    for (Token? token = node.beginToken; token != null; token = token.next) {
      if (token.type == TokenType.EOF) break;
      // Comments are not part of the main token chain; the guards keep
      // the walk exact even if that ever changes, and skip synthetic
      // tokens (no source position).
      if (token is CommentToken) continue;
      if (token.offset < 0) continue;
      anchor ??= token;
      final startLine = lineInfo.getLocation(token.offset).lineNumber;
      final endLine = lineInfo.getLocation(token.end - 1).lineNumber;
      for (var line = startLine; line <= endLine; line++) {
        codeLines.add(line);
      }
    }
    if (codeLines.length > limit && anchor != null) {
      rule.reportAtToken(anchor, arguments: [codeLines.length, limit]);
    }
  }
}
