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

/// Reports files whose debt-marker count exceeds the configured limit
/// (`debt_markers.limit`, default 10).
///
/// Counting semantics:
///
/// * A marker is one of the four uppercase tokens TODO, FIXME, HACK or
///   XXX, matched case-sensitively at word boundaries -- the same
///   convention the analyzer's own built-in TodoFinder uses (it reports
///   each TODO/FIXME/HACK/UNDONE comment as an info; this gate adds XXX
///   and counts per FILE instead of per occurrence). Lowercase or
///   mixed-case prose ("todo", "hackathon", "TODOS") never counts.
/// * Each COMMENT containing at least one marker counts ONCE, even when
///   it holds several markers. Comments are `//`, `///` (doc comments)
///   and `/* */` (including block comments spanning lines); markers
///   inside string literals are string content and never count.
/// * Leading and trailing comments both count (trailing comments attach
///   to the EOF token).
///
/// The diagnostic is reported once per file, at the first code token
/// (sloc convention). A comments-only file (no code tokens) reports at
/// the first comment instead -- the count must never be skipped just
/// because there is no code to anchor at (S7-7).
class DebtMarkersRule extends AnalysisRule {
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

  /// The optional config override passed to the constructor; when
  /// `null`, the project's `pqt_dart.yaml` is consulted instead.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  DebtMarkersRule([
    /// The optional config override, or `null` to consult the project's
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(name: 'pqt_debt_markers', description: 'Debt markers per file.');

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('debt_markers') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('debt_markers')!;
    registry.addCompilationUnit(this, _Visitor(this, limit, context));
  }
}

/// Walks the unit's token chain and counts the debt markers (TODO,
/// FIXME, HACK, XXX) in its comments, reporting the unit when the
/// count exceeds the limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the debt-marker violation.
  final DebtMarkersRule rule;

  /// The maximum number of debt-marker comments allowed per file.
  final int limit;

  /// The analysis context used to name the analyzed file in the
  /// diagnostic.
  final RuleContext context;

  /// Binds the owning rule and the limit this visitor checks against.
  _Visitor(
    /// The rule that reports the violation when the limit is exceeded.
    this.rule,

    /// The maximum number of debt-marker comments allowed per file.
    this.limit,

    /// The analysis context used to name the analyzed file.
    this.context,
  );

  /// Reports the unit at its first code token (or at the first comment
  /// when the file has no code) when the number of debt-marker comments
  /// exceeds the limit.
  @override
  void visitCompilationUnit(
    /// The visited compilation unit whose comments are scanned.
    CompilationUnit node,
  ) {
    var markers = 0;
    Token? anchor;
    Token? firstComment;
    for (Token? token = node.beginToken; token != null; token = token.next) {
      // Comments hang off the token they precede; the chain walks via
      // `.next` until a non-comment token (or null). Trailing comments
      // attach to EOF -- in a comments-only file ALL comments attach
      // there. (Probe-verified, NOTES.md.)
      Token? comment = token.precedingComments;
      while (comment is CommentToken) {
        firstComment ??= comment;
        if (DebtMarkersRule._marker.hasMatch(comment.lexeme)) markers++;
        comment = comment.next;
      }
      if (token.type == TokenType.EOF) break;
      // Comments are not part of the main token chain; the guard keeps
      // the walk exact even if that ever changes, and skips synthetic
      // tokens (no source position).
      if (token is CommentToken) continue;
      if (token.offset < 0) continue;
      anchor ??= token;
    }
    // A comments-only file has no code token: the first comment anchors
    // the report instead. markers > limit > 0 implies at least one
    // comment exists, so the fallback is never null when firing.
    final reportAt = anchor ?? firstComment;
    if (markers > limit && reportAt != null) {
      rule.reportAtToken(
        reportAt,
        arguments: [_fileNameFor(context), markers, limit],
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
