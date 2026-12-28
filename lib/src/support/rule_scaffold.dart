import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

import '../config.dart';
import '../pqt_config_access.dart';

/// Shared base for the package's gate rules: the optional injected
/// config, the diagnostic code, the enable/scope check and the per-file
/// visitor plumbing all live here in one copy.
///
/// Subclasses pass their diagnostic code and description to the
/// constructor, and call [openGateConfig] from their
/// [AnalysisRule.registerNodeProcessors] override; a `null` return
/// means the gate is disabled or the file is out of scope -- the rule
/// stays quiet for this run.
abstract class PqtGateRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  final LintCode _code;

  /// The optional config override injected by tests; null in
  /// production.
  final PqtConfig? _injectedConfig;

  /// Creates the rule with its diagnostic [code] and human-readable
  /// [description].
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time.
  PqtGateRule(
    /// The diagnostic code reported by this rule.
    LintCode code,

    /// The rule's human-readable description.
    String description,

    /// The optional config override injected by tests; null in
    /// production.
    PqtConfig? config,
  ) : _code = code,
      _injectedConfig = config,
      super(name: code.lowerCaseName, description: description);

  @override
  DiagnosticCode get diagnosticCode => _code;

  /// Returns the config governing the [gate], or `null` when the gate
  /// is disabled or the file is out of scope -- the caller stays quiet.
  PqtConfig? openGateConfig(
    /// The analysis context locating the file being analyzed.
    RuleContext context,

    /// The gate name to check in the config.
    String gate,
  ) {
    final config = _injectedConfig ?? pqtConfigFor(context);
    if (!config.isEnabled(gate) || !fileInScope(context, config)) {
      return null;
    }
    return config;
  }
}

/// Shared base for gate rules governed by one integer limit.
abstract class PqtLimitGateRule extends PqtGateRule {
  /// The config gate key, without the `pqt_` prefix.
  final String gate;

  /// Binds this rule to [gate], its diagnostic [code], and [description].
  PqtLimitGateRule(
    /// The config gate key.
    this.gate,

    /// The diagnostic code reported by this rule.
    LintCode code, {

    /// The diagnostic description.
    required String description,

    /// Optional injected test config.
    PqtConfig? config,
  }) : super(code, description, config);

  /// Returns the configured integer limit for [gate], or `null` when the
  /// gate is disabled or the file is out of scope.
  int? openGateLimit(
    /// The analysis context locating the file being analyzed.
    RuleContext context,
  ) => openGateConfig(context, gate)?.limit(gate);
}

/// Shared per-file visitor plumbing for the gate rules: one copy of
/// the rule/limit/context triple.
abstract class PqtUnitVisitor extends SimpleAstVisitor<void> {
  /// The rule that reports the violation when the limit is exceeded.
  final AnalysisRule rule;

  /// The maximum value the gate allows for the measured quantity.
  final int limit;

  /// The analysis context used to name the analyzed file in the
  /// diagnostic.
  final RuleContext context;

  /// Binds the rule, the limit and the analysis context.
  PqtUnitVisitor(
    /// The rule that reports the violation when the limit is exceeded.
    this.rule,

    /// The maximum value the gate allows for the measured quantity.
    this.limit,

    /// The analysis context used to name the analyzed file in the
    /// diagnostic.
    this.context,
  );
}

/// Visits a [CompilationUnit] and forwards it to a callback.
class PqtUnitCallbackVisitor extends SimpleAstVisitor<void> {
  /// Callback invoked for each visited compilation unit.
  final void Function(
    /// The visited compilation unit.
    CompilationUnit unit,
  )
  _onUnit;

  /// Binds the visitor to [_onUnit].
  PqtUnitCallbackVisitor(
    /// Callback invoked for each visited compilation unit.
    this._onUnit,
  );

  @override
  void visitCompilationUnit(
    /// The visited compilation unit.
    CompilationUnit node,
  ) => _onUnit(node);
}

/// Visits [root] and every descendant [AstNode] in pre-order.
void walkAstNodes(
  /// Root node where traversal starts.
  AstNode root,

  /// Callback invoked for each visited node.
  void Function(
    /// The currently visited AST node.
    AstNode node,
  )
  visit,
) {
  visit(root);
  for (final child in root.childEntities.whereType<AstNode>()) {
    walkAstNodes(child, visit);
  }
}

/// Callback testing whether a comment token's lexeme counts toward a
/// file-level comment gate.
typedef CommentPredicate = bool Function(
  /// Raw lexeme of the comment token.
  String lexeme,
);

/// Walks every comment token in [unit] (including trailing comments on EOF),
/// counts those matching [matches], and reports at the first code token (or
/// the first matching comment in a comments-only file) when count exceeds
/// `visitor.limit`.
void scanUnitComments(
  /// The unit visitor supplying rule, limit, and context.
  PqtUnitVisitor visitor,

  /// The compilation unit whose comment tokens are scanned.
  CompilationUnit unit,

  /// Predicate identifying counted comments.
  CommentPredicate matches,
) {
  var count = 0;
  Token? anchor;
  Token? firstMatch;
  for (Token? token = unit.beginToken; token != null; token = token.next) {
    Token? comment = token.precedingComments;
    while (comment is CommentToken) {
      if (matches(comment.lexeme)) {
        firstMatch ??= comment;
        count++;
      }
      comment = comment.next;
    }
    if (token.type == TokenType.EOF) break;
    if (token is CommentToken || token.offset < 0) continue;
    anchor ??= token;
  }
  final reportAt = anchor ?? firstMatch;
  if (count > visitor.limit && reportAt != null) {
    visitor.rule.reportAtToken(
      reportAt,
      arguments: [fileNameFor(visitor.context), count, visitor.limit],
    );
  }
}

/// The message name for the file being analyzed: the visited unit's
/// basename (the path [fileInScope] scopes by), or `File` when no path
/// is available.
String fileNameFor(
  /// The analysis context locating the visited unit.
  RuleContext context,
) {
  final path = context.currentUnit?.file.path ?? context.definingUnit.file.path;
  return path.isEmpty ? 'File' : p.basename(path);
}

/// The unit's first real code token, or `null` when the unit has no
/// code.
///
/// Guards mirror the fingerprint walk in plain terms: comments hang
/// off the token they precede rather than the main chain, and the
/// guard keeps the walk exact even if that ever changes; synthetic
/// tokens (negative offset, e.g. error-tolerant recovery) are skipped
/// too.
Token? firstCodeToken(CompilationUnit unit) {
  for (Token? token = unit.beginToken; token != null; token = token.next) {
    if (token.type == TokenType.EOF) break;
    if (token is CommentToken) continue;
    if (token.offset < 0) continue;
    return token;
  }
  return null;
}
