import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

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
    '{0} has {1} lines of code, exceeding the limit of {2}.',
    correctionMessage: 'Split the file into smaller units.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The optional config override passed to the constructor; when
  /// `null`, the project's `pqt_dart.yaml` is consulted instead.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  SlocRule([
    /// The optional config override, or `null` to consult the project's
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(name: 'pqt_sloc', description: 'Lines of code per file.');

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
    registry.addCompilationUnit(this, _Visitor(this, limit, context));
  }
}

/// Walks the unit's token chain and counts the lines touched by code
/// tokens, reporting the unit when the count exceeds the limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the line-of-code violation.
  final SlocRule rule;

  /// The maximum number of code lines allowed per file.
  final int limit;

  /// The analysis context used to name the analyzed file in the
  /// diagnostic.
  final RuleContext context;

  /// Binds the owning rule and the limit this visitor checks against.
  _Visitor(
    /// The rule that reports the violation when the limit is exceeded.
    this.rule,

    /// The maximum number of code lines allowed per file.
    this.limit,

    /// The analysis context used to name the analyzed file.
    this.context,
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
        arguments: [_fileNameFor(context), codeLines.length, limit],
      );
    }
  }
}

/// The message name for the file being analyzed: the visited unit's
/// basename (the path [fileInScope] scopes by), or `File` when no path
/// is available.
String _fileNameFor(
  /// The analysis context locating the visited unit.
  RuleContext context,
) {
  final path = context.currentUnit?.file.path ?? context.definingUnit.file.path;
  return path.isEmpty ? 'File' : p.basename(path);
}
