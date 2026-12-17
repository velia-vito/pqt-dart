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

/// Reports functions whose count of boolean-typed parameters (positional
/// AND named) exceeds the configured limit (`flag_arguments.limit`,
/// default 1).
///
/// Counting is resolution-based (family convention): a parameter counts
/// when its RESOLVED element type is core `bool`. The `isDartCoreBool`
/// semantics (probe-verified, NOTES.md):
///
/// * Nullable `bool?` COUNTS — a nullable boolean is still a flag.
/// * Typedef'd booleans (`typedef Flag = bool`) COUNT: the resolved type
///   is bool.
/// * Field formals (`C(this.enabled)`) count through the field's type.
/// * Container parameters (`List<bool>`, `Map<String, bool>`) and
///   function types (`bool Function()`) do NOT count: the parameter type
///   is not bool. Untyped parameters resolve to InvalidType and never
///   count.
///
/// Scope = the function family: top-level functions, methods (setters
/// included), constructors and standalone function expressions. Local
/// functions are declarations and measure on their own; closures nested
/// inside named declarations are never measured separately -- their
/// parameters do NOT count toward the enclosing declaration either
/// (locked by test_nested_closure_folds_away).
///
/// `@override` members are EXEMPT (T8-B3 adjudication): an override's
/// parameter list is dictated by the base-class signature, so gating
/// which bools it carries would demand an API change the override
/// cannot make on its own.

/// The standard lint `avoid_positional_boolean_parameters` covers
/// positional bools only; this gate adds named parameters and a count
/// limit (README notes the official lint).
///
/// Report location: family convention — the function/method name token,
/// the constructor's errorRange (starts at the class name), the whole
/// expression for standalone closures.
class FlagArgumentsRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_flag_arguments',
    '{0} has {1} boolean parameters, exceeding the limit of {2}.',
    correctionMessage:
        'Pass fewer boolean flags; consider an enum or separate '
        'functions.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The project config to read limits from, or null to consult
  /// `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  FlagArgumentsRule([
    /// The config to read the limit from, or null for `pqt_dart.yaml`.
    this._config,
  ]) : super(
         name: 'pqt_flag_arguments',
         description: 'Boolean parameters (positional + named) per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('flag_arguments') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('flag_arguments')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits every declaration kind the flag-arguments gate covers.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final FlagArgumentsRule rule;

  /// The maximum number of boolean parameters allowed per function.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the owning rule, the limit this visitor checks against, and
  /// the analysis context for one measurement pass.
  _Visitor(
    /// The rule whose diagnostics are reported.
    this.rule,

    /// The maximum number of boolean parameters allowed per function.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Counts a top-level function's boolean parameters.
  @override
  void visitFunctionDeclaration(
    /// The visited function declaration whose parameters are counted.
    FunctionDeclaration node,
  ) => _measure(node, node.functionExpression.parameters, nameToken: node.name);

  /// Counts a method's boolean parameters.
  @override
  void visitMethodDeclaration(
    /// The visited method declaration whose parameters are counted.
    MethodDeclaration node,
  ) => _measure(node, node.parameters, nameToken: node.name);

  /// Counts a constructor's boolean parameters; the report starts at the
  /// class name (see the body comment).
  @override
  void visitConstructorDeclaration(
    /// The visited constructor declaration.
    ConstructorDeclaration node,
  ) =>
      // An unnamed constructor's `name` is null (its name is the class
      // name); `errorRange` spans the constructor's name portion -- the
      // class name when unnamed, the full `Class.name` when named -- so
      // the diagnostic always starts at the class name.
      _measure(node, node.parameters, sourceRange: node.errorRange);

  /// Counts an outermost standalone closure's boolean parameters; a
  /// nested closure's parameters count toward nothing.
  @override
  void visitFunctionExpression(
    /// The visited function expression node.
    FunctionExpression node,
  ) {
    // A closure inside a named declaration is skipped: only the
    // outermost standalone closure gets its own measurement, and a
    // nested closure's parameters count toward nothing.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.parameters);
  }

  /// Counts the boolean-typed parameters of [parameters] and reports the
  /// owning declaration when the count exceeds the limit. An
  /// `@override`-annotated [node] is exempt: its parameter list is pinned
  /// by the overridden declaration.
  void _measure(
    /// The declaration being measured (the report target).
    AstNode node,

    /// The parameter list to count; null skips the measurement.
    FormalParameterList? parameters, {

    /// The token to report at; the whole [node] when null.
    Token? nameToken,

    /// An explicit source range to report at instead of a token.
    SourceRange? sourceRange,
  }) {
    if (parameters == null) return;
    // @override exemption (T8-B3): see [_hasOverrideAnnotation] — the
    // parameter list of an overriding member is dictated by the
    // base-class signature, so it is not a local API decision this gate
    // could push back on.
    if (_hasOverrideAnnotation(node)) return;
    final count = _countBoolParameters(parameters);
    if (count <= limit) return;
    final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
    final entityName = functionEntityName(node, unit.lineInfo);
    if (sourceRange != null) {
      rule.reportAtSourceRange(
        sourceRange,
        arguments: [entityName, count, limit],
      );
    } else if (nameToken != null && !nameToken.isSynthetic) {
      rule.reportAtToken(nameToken, arguments: [entityName, count, limit]);
    } else {
      rule.reportAtNode(node, arguments: [entityName, count, limit]);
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

/// Counts the boolean-typed parameters of [parameters] — the gate's
/// measured quantity. Extracted from `_measure` (T8-B3 dogfood
/// self-fix): the exemption branch of T8-B3 item 1 pushed `_measure`
/// past the project's own halstead/cyclomatic limits, and the loop is
/// the natural split point.
int _countBoolParameters(
  /// The parameter list to scan.
  FormalParameterList parameters,
) {
  var count = 0;
  for (final parameter in parameters.parameters) {
    final type = parameter.declaredFragment?.element.type;
    if (type != null && type.isDartCoreBool) count++;
  }
  return count;
}
