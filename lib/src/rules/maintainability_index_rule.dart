import 'dart:math' as math;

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

/// Reports functions whose Maintainability Index falls below the
/// configured limit (`maintainability_index.limit`, default 40).
///
/// The index (community-normalized Coleman-style formula) combines the
/// three per-function measures pqt_dart already gates on:
///
/// ```
/// MI = (171 - 5.2*ln(V) - 0.23*G - 16.2*ln(S+1)) * 100 / 171
/// ```
///
/// * V — Halstead volume of the declaration (tokenization shared with
///   `pqt_halstead_volume`).
/// * G — cyclomatic complexity of the body (increments shared with
///   `pqt_cyclomatic_complexity`). Adjudicated (T8-B3): a `catch (_)`
///   wildcard clause is NOT special-cased in G — it adds its per-clause
///   increment like any other catch clause. Whether such a clause
///   SWALLOWS is pqt_swallowed_errors' separate question, recorded in
///   that rule's doc (a distinct adjudication, not a copy).
/// * S — lines of code in the declaration's span (`pqt_sloc` semantics:
///   lines occupied by code tokens; nested named declarations excluded
///   like V and G).
///
/// The result is clamped to 0..100. Community bands: >= 85 highly
/// maintainable, 65-85 moderate, < 65 low.
///
/// Unlike every other gate the direction is INVERTED: a high index is
/// good, so the gate fires when MI < limit.
///
/// Scoping matches the function family: named declarations and standalone
/// function expressions are measured. Bodyless forms (abstract methods,
/// semicolon-bodied constructors) measure from their header tokens — on
/// analyzer 14.7.0 they carry a non-null empty body, so G = 1 and S = 1
/// (family precedent: the halstead gate measures abstract methods too).
class MaintainabilityIndexRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_maintainability_index',
    '{0} has a maintainability index of {1}, below the limit of {2}.',
    correctionMessage: 'Split the function or reduce its size and complexity.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The explicit configuration override, or `null` to consult the
  /// project's `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  MaintainabilityIndexRule([
    /// The explicit configuration override, or `null` to consult the
    /// project's `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_maintainability_index',
         description: 'Maintainability index per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('maintainability_index') ||
        !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('maintainability_index')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Measures each function's Maintainability Index and reports the
/// declarations that fall below the limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule used to report below-limit maintainability index.
  final MaintainabilityIndexRule rule;

  /// The configured maintainability index limit.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting rule, the configured limit, and the analysis
  /// context for one measurement pass.
  _Visitor(
    /// The rule used to report below-limit maintainability index.
    this.rule,

    /// The configured maintainability index limit.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Measures a named function declaration's maintainability index.
  @override
  void visitFunctionDeclaration(
    /// The declaration whose function-expression body is measured.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  /// Measures a method declaration's maintainability index.
  @override
  void visitMethodDeclaration(
    /// The declaration whose body is measured.
    MethodDeclaration node,
  ) {
    _measure(node, node.body, nameToken: node.name);
  }

  /// Measures a constructor declaration's maintainability index.
  @override
  void visitConstructorDeclaration(
    /// The declaration whose body is measured.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class
    // name); `errorRange` spans the constructor's name portion -- the
    // class name when unnamed, the full `Class.name` when named -- so
    // the diagnostic always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  /// Measures a standalone function expression's maintainability index.
  @override
  void visitFunctionExpression(
    /// The expression to measure when it stands alone.
    FunctionExpression node,
  ) {
    // A closure inside a named declaration folds into that declaration's
    // measures; only the outermost standalone closure gets its own.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  /// Measures [body]'s maintainability index and reports when it falls
  /// below the limit, anchoring the diagnostic at [sourceRange],
  /// [nameToken], or [node] in that order of preference.
  void _measure(
    /// The declaration whose volume and lines of code are measured, and
    /// the diagnostic's fallback anchor.
    AstNode node,

    /// The body whose cyclomatic complexity is measured; `null` skips the check.
    AstNode? body, {

    /// Token the diagnostic is anchored at, when non-synthetic.
    Token? nameToken,

    /// Explicit range for the diagnostic, taking precedence over the others.
    SourceRange? sourceRange,
  }) {
    // Defensive: on analyzer 14.7.0 even bodyless forms carry a
    // non-null (empty) body, so this null guard never triggers — but
    // an EMPTY body is exactly the shape that makes the volume guard
    // below reachable (T8-B3 adjudication): a declaration whose token
    // stream carries at most one distinct operand lexeme — e.g.
    // `void f() {}`, whose only operand is its own name — gives n <= 1,
    // hence V = N * log2(n) = 0 (V is 0 outright when n = 0).
    if (body == null) return;
    final volume = halsteadVolume(node);
    // Reachable via an empty body (n <= 1; see above): ln(V) is
    // undefined at V = 0, so the formula skips such declarations.
    if (volume <= 0) return;
    // currentUnit is a RuleContextUnit wrapper; the CompilationUnit (and
    // with it the line map) hangs off `.unit`.
    final unit = _context.currentUnit?.unit;
    if (unit == null) return; // Defensive: visiting always runs in a unit.
    final complexity = cyclomaticComplexity(body);
    final sloc = codeLineCount(node, unit);
    final index = _maintainabilityIndex(volume, complexity, sloc);
    if (index < limit) {
      final entityName = functionEntityName(node, unit.lineInfo);
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [entityName, index.toStringAsFixed(2), limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(
          nameToken,
          arguments: [entityName, index.toStringAsFixed(2), limit],
        );
      } else {
        rule.reportAtNode(
          node,
          arguments: [entityName, index.toStringAsFixed(2), limit],
        );
      }
    }
  }
}

/// The community-normalized Coleman-style index, clamped to 0..100.
double _maintainabilityIndex(
  /// Halstead volume of the measured body.
  double volume,

  /// Cyclomatic complexity of the measured body.
  int complexity,

  /// Lines of code in the declaration's span.
  int sloc,
) {
  final raw =
      171 -
      5.2 * math.log(volume) -
      0.23 * complexity -
      16.2 * math.log(sloc + 1);
  final normalized = raw * 100 / 171;
  if (normalized < 0) return 0;
  if (normalized > 100) return 100;
  return normalized;
}
