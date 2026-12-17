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
import 'function_scope.dart';

/// Reports functions whose total formal-parameter count — required, optional
/// positional, and named — exceeds the configured limit
/// (`argument_count.limit`, default 5).
///
/// Getters and setters never report: a getter has no formal parameters and a
/// setter's single value parameter sits exactly at any limit ≥ 1. Nested
/// named functions are measured independently.
///
/// `@override` members are EXEMPT (T8-B3 adjudication): an override's
/// parameter list is dictated by the base-class signature, so gating it
/// would demand an API change the override cannot make on its own.
///
/// Parameter lists never fold into an enclosing function, so EVERY function
/// expression is gated on its own parameters, wherever it appears — unlike
/// the other function gates, no standalone-only restriction applies. The
/// diagnostic for one points at the whole expression.
class ArgumentCountRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_argument_count',
    '{0} declares {1} parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Group related parameters into a parameter object, or split the '
        'function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Pre-resolved project configuration; `null` falls back to reading
  /// `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is positional
  /// so the private field can use an initializing formal (named parameters may
  /// not start with `_`).
  ArgumentCountRule([
    /// Pre-resolved project configuration; `null` falls back to reading
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_argument_count',
         description: 'Positional + named parameters per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('argument_count') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('argument_count')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits every declaration kind the argument-count gate covers.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final ArgumentCountRule rule;

  /// The maximum number of parameters allowed per function.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the owning rule, the limit this visitor checks against, and
  /// the analysis context for one measurement pass.
  _Visitor(
    /// The rule instance whose diagnostics are reported.
    this.rule,

    /// The maximum number of parameters allowed per function.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Counts a function declaration's parameters against the limit.
  @override
  void visitFunctionDeclaration(
    /// The visited function declaration.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.parameters, nameToken: node.name);
  }

  /// Counts a method declaration's parameters against the limit.
  @override
  void visitMethodDeclaration(
    /// The visited method declaration.
    MethodDeclaration node,
  ) {
    _measure(node, node.parameters, nameToken: node.name);
  }

  /// Counts a constructor declaration's parameters against the limit.
  @override
  void visitConstructorDeclaration(
    /// The visited constructor declaration.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.parameters, sourceRange: node.errorRange);
  }

  /// Counts a function expression's parameters against the limit.
  @override
  void visitFunctionExpression(
    /// The visited function expression.
    FunctionExpression node,
  ) {
    // A FunctionDeclaration's function-expression half carries the SAME
    // parameter list and is already reported by the declaration visitor —
    // skip it to avoid a double report. (MethodDeclaration and
    // ConstructorDeclaration have no function-expression child.)
    if (node.parent is FunctionDeclaration) return;
    // Parameter lists never fold into an enclosing function, so every
    // remaining function expression is gated on its own parameters,
    // wherever it appears. There is no name token: report at the whole
    // expression.
    final parameters = node.parameters;
    if (parameters == null) return;
    final count = parameters.parameters.length;
    if (count > limit) {
      final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
      rule.reportAtNode(
        node,
        arguments: [functionEntityName(node, unit.lineInfo), count, limit],
      );
    }
  }

  /// Reports the function when its parameter list exceeds the limit.
  ///
  /// [owner] names the measured function in the diagnostic; it is never
  /// a reporting anchor — the anchors stay [parameters], [nameToken] or
  /// [sourceRange] as before. An `@override`-annotated [owner] is exempt:
  /// its parameter list is pinned by the overridden declaration.
  void _measure(
    /// The declaration or expression whose name labels the diagnostic.
    AstNode owner,

    /// The parameter list to measure.
    FormalParameterList? parameters, {

    /// Optional name token used to report the finding.
    Token? nameToken,

    /// Optional explicit source range override for the report.
    SourceRange? sourceRange,
  }) {
    // `parameters` is nullable on function/method expressions in the V2 AST
    // projection; valid code always has a list, so a null means malformed
    // source and there is nothing to measure.
    if (parameters == null) return;
    // @override exemption (T8-B3): see [_hasOverrideAnnotation] — the
    // parameter list of an overriding member is dictated by the
    // base-class signature, so it is not a local API decision this gate
    // could push back on.
    if (_hasOverrideAnnotation(owner)) return;
    final count = parameters.parameters.length;
    if (count <= limit) return;
    final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
    final entityName = functionEntityName(owner, unit.lineInfo);
    if (sourceRange != null) {
      rule.reportAtSourceRange(
        sourceRange,
        arguments: [entityName, count, limit],
      );
    } else if (nameToken != null && !nameToken.isSynthetic) {
      rule.reportAtToken(nameToken, arguments: [entityName, count, limit]);
    } else {
      rule.reportAtNode(parameters, arguments: [entityName, count, limit]);
    }
  }
}

/// Whether [node] carries an `@override` annotation. An overriding
/// member's parameter list is dictated by the base-class signature, so
/// the gate exempts it (T8-B3 adjudication). Matched by the annotation's
/// name, which covers `@override` and `@meta.override`;
/// FunctionExpressions carry no metadata, so closures need no check.
bool _hasOverrideAnnotation(
  /// The declaration to test.
  AstNode node,
) {
  if (node is! AnnotatedNode) return false;
  for (final annotation in node.metadata) {
    if (annotation.name.name == 'override') return true;
  }
  return false;
}
