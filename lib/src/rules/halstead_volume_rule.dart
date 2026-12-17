import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import '../support/function_metrics.dart';
import 'function_scope.dart';

/// Reports functions whose Halstead volume exceeds the configured limit
/// (`halstead_volume.limit`, default 1000).
///
/// Tokenization semantics:
///
/// * The token stream is the declaration's own span, from its first CODE
///   token ([AnnotatedNode.firstTokenAfterCommentAndMetadata]) through
///   [AstNode.end]. Doc comments and annotations are excluded — on
///   analyzer 14.7.0 a documented declaration's [AstNode.beginToken] IS
///   its doc-comment token (whose `next` is null; comments never join the
///   main chain), so starting there would measure nothing.
/// * Tokens of nested *named* functions are excluded — those declarations
///   are measured on their own. Closure tokens count toward the enclosing
///   function.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
/// * Operands are identifiers, literals (int, double, hexadecimal, string)
///   and the `true`/`false`/`null` keywords; every other token is an
///   operator.
/// * With N = N1 + N2 (total operator and operand occurrences) and n =
///   distinct operator lexemes + distinct operand lexemes, the volume is
///   V = N * log2(n); V is 0 when n = 0.
///
/// The computation lives in `lib/src/support/function_metrics.dart`
/// (shared with the maintainability index — single source of truth).
class HalsteadVolumeRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_halstead_volume',
    '{0} has Halstead volume {1}, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The explicit rule configuration, or null to consult `pqt_dart.yaml`.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  HalsteadVolumeRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_halstead_volume',
         description: 'Halstead volume per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('halstead_volume') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('halstead_volume')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Scores every function-like node it visits against the volume limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the diagnostics.
  final HalsteadVolumeRule rule;

  /// The maximum allowed Halstead volume.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting [rule], the [limit] to score against, and the
  /// analysis context for one measurement pass.
  _Visitor(
    /// The rule that reports the diagnostics.
    this.rule,

    /// The maximum allowed Halstead volume.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Scores a [FunctionDeclaration] against the volume limit.
  @override
  void visitFunctionDeclaration(
    /// The declaration to measure.
    FunctionDeclaration node,
  ) {
    // The whole declaration is measured — signature tokens count too.
    _measure(node, nameToken: node.name);
  }

  /// Scores a [MethodDeclaration] against the volume limit.
  @override
  void visitMethodDeclaration(
    /// The declaration to measure.
    MethodDeclaration node,
  ) {
    _measure(node, nameToken: node.name);
  }

  /// Scores a [ConstructorDeclaration] against the volume limit.
  @override
  void visitConstructorDeclaration(
    /// The declaration to measure.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, sourceRange: node.errorRange);
  }

  /// Scores a standalone [FunctionExpression] against the volume limit.
  @override
  void visitFunctionExpression(
    /// The expression to measure.
    FunctionExpression node,
  ) {
    // A closure inside a named declaration folds into that declaration's
    // span; only the outermost standalone closure gets its own measure.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  /// Measures [node] and reports when its volume exceeds [limit].
  ///
  /// The diagnostic is placed at [sourceRange] when given, otherwise at
  /// [nameToken] when a real name token is available, otherwise at [node]
  /// itself.
  void _measure(
    /// The declaration or expression to measure.
    AstNode node, {

    /// The token the function's name is reported at, when available.
    Token? nameToken,

    /// An explicit source range to report at, taking precedence over
    /// [nameToken].
    SourceRange? sourceRange,
  }) {
    final volume = halsteadVolume(node);
    if (volume > limit) {
      final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
      final entityName = functionEntityName(node, unit.lineInfo);
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [entityName, volume.toStringAsFixed(2), limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(
          nameToken,
          arguments: [entityName, volume.toStringAsFixed(2), limit],
        );
      } else {
        rule.reportAtNode(
          node,
          arguments: [entityName, volume.toStringAsFixed(2), limit],
        );
      }
    }
  }
}
