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
///   `pqt_cyclomatic_complexity`).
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
    'Maintainability index {0} is below the limit of {1}.',
    correctionMessage: 'Split the function or reduce its size and complexity.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  MaintainabilityIndexRule([this._config])
    : super(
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

class _Visitor extends SimpleAstVisitor<void> {
  final MaintainabilityIndexRule rule;
  final int limit;
  final RuleContext _context;

  _Visitor(this.rule, this.limit, this._context);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _measure(node, node.body, nameToken: node.name);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    // An unnamed constructor's `name` is null (its name is the class
    // name); `errorRange` spans the constructor's name portion -- the
    // class name when unnamed, the full `Class.name` when named -- so
    // the diagnostic always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure inside a named declaration folds into that declaration's
    // measures; only the outermost standalone closure gets its own.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  void _measure(
    AstNode node,
    AstNode? body, {
    Token? nameToken,
    SourceRange? sourceRange,
  }) {
    // Defensive: on analyzer 14.7.0 even bodyless forms carry a
    // non-null (empty) body, so this never triggers in practice — it
    // guards the formula against a null body.
    if (body == null) return;
    final volume = halsteadVolume(node);
    if (volume <= 0) return; // ln(V) undefined; unreachable in practice.
    // currentUnit is a RuleContextUnit wrapper; the CompilationUnit (and
    // with it the line map) hangs off `.unit`.
    final unit = _context.currentUnit?.unit;
    if (unit == null) return; // Defensive: visiting always runs in a unit.
    final complexity = cyclomaticComplexity(body);
    final sloc = codeLineCount(node, unit);
    final index = _maintainabilityIndex(volume, complexity, sloc);
    if (index < limit) {
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [index.toStringAsFixed(2), limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(
          nameToken,
          arguments: [index.toStringAsFixed(2), limit],
        );
      } else {
        rule.reportAtNode(node, arguments: [index.toStringAsFixed(2), limit]);
      }
    }
  }
}

/// The community-normalized Coleman-style index, clamped to 0..100.
double _maintainabilityIndex(double volume, int complexity, int sloc) {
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
