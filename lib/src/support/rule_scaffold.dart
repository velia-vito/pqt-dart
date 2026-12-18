import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

import '../config.dart';
import '../pqt_config_access.dart';

/// Shared base for the package's gate rules: the optional injected
/// config, the enable/scope check and the per-file visitor plumbing all
/// live here in one copy.
///
/// Subclasses pass their diagnostic name and description to the
/// constructor, and call [openGateConfig] from their
/// [AnalysisRule.registerNodeProcessors] override; a `null` return
/// means the gate is disabled or the file is out of scope -- the rule
/// stays quiet for this run.
abstract class PqtGateRule extends AnalysisRule {
  /// The optional config override injected by tests; null in
  /// production.
  final PqtConfig? _injectedConfig;

  /// Creates the rule with its diagnostic [name] and human-readable
  /// [description].
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time.
  PqtGateRule(
    /// The rule's diagnostic name.
    String name,

    /// The rule's human-readable description.
    String description,

    /// The optional config override injected by tests; null in
    /// production.
    PqtConfig? config,
  ) : _injectedConfig = config,
      super(name: name, description: description);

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

/// Shared per-file visitor plumbing for the gate rules: one copy of
/// the rule/limit/context triple. Each rule's private `_Visitor`
/// extends this class and forwards its super-formals through.
abstract class PqtUnitVisitor extends SimpleAstVisitor<void> {
  /// The rule that reports the violation when the limit is exceeded.
  AnalysisRule rule;

  /// The maximum value the gate allows for the measured quantity.
  int limit;

  /// The analysis context used to name the analyzed file in the
  /// diagnostic.
  RuleContext context;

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

/// The message name for the file being analyzed: the visited unit's
/// basename (the path [fileInScope] scopes by), or `File` when no path
/// is available.
///
/// Absorbed the identical per-file `_fileNameFor` copies that each
/// gate rule used to carry.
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
