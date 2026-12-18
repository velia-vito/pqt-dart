import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';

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
class SlocRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_sloc',
    '{0} has {1} lines of code, exceeding the limit of {2}.',
    correctionMessage: 'Split the file into smaller units.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional and forwards to the scaffold base class, which injects
  /// it as the rule's config override.
  SlocRule([
    /// The optional config override, or `null` to consult the project's
    /// `pqt_dart.yaml` at analysis time.
    PqtConfig? config,
  ]) : super('pqt_sloc', 'Lines of code per file.', config);

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = openGateConfig(context, 'sloc');
    if (config == null) return;
    registry.addCompilationUnit(
      this,
      _Visitor(this, config.limit('sloc')!, context),
    );
  }
}

/// Walks the unit's token chain and counts the lines touched by code
/// tokens, reporting the unit when the count exceeds the limit.
class _Visitor extends PqtUnitVisitor {
  /// Binds the owning rule, the limit and the context via the scaffold
  /// base class.
  _Visitor(
    /// The rule that reports the violation when the limit is exceeded.
    super.rule,

    /// The maximum number of code lines allowed per file.
    super.limit,

    /// The analysis context used to name the analyzed file in the
    /// diagnostic.
    super.context,
  );

  /// Reports the unit at its first code token when the number of lines
  /// touched by code tokens exceeds the limit.
  @override
  void visitCompilationUnit(
    /// The visited compilation unit whose lines of code are counted.
    CompilationUnit node,
  ) {
    final lineInfo = node.lineInfo;
    final codeLines = <int>{};
    Token? anchor;
    for (Token? token = node.beginToken; token != null; token = token.next) {
      if (token.type == TokenType.EOF) break;
      // Comments are not part of the main token chain; the guards keep
      // the walk exact even if that ever changes, and skip synthetic
      // tokens (no source position). Zero-length tokens are skipped too
      // (T8-B3 hardening): error-tolerant recovery puts them in the
      // chain — probe evidence: `part of;` yields a zero-length STRING,
      // an unterminated string a zero-length SEMICOLON, a lone `@` a
      // zero-length IDENTIFIER — and for one of those the `token.end - 1`
      // below points BACKWARDS (end == offset), leaving the line range
      // empty or misattributed.
      if (token is CommentToken) continue;
      if (token.offset < 0 || token.length == 0) continue;
      anchor ??= token;
      final startLine = lineInfo.getLocation(token.offset).lineNumber;
      final endLine = lineInfo.getLocation(token.end - 1).lineNumber;
      for (var line = startLine; line <= endLine; line++) {
        codeLines.add(line);
      }
    }
    if (codeLines.length > limit && anchor != null) {
      rule.reportAtToken(
        anchor,
        arguments: [fileNameFor(context), codeLines.length, limit],
      );
    }
  }
}
