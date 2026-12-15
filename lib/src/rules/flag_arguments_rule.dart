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
    'Function has {0} boolean parameters, exceeding the limit of {1}.',
    correctionMessage:
        'Pass fewer boolean flags; consider an enum or separate '
        'functions.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  FlagArgumentsRule([this._config])
    : super(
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
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final FlagArgumentsRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) =>
      _measure(node, node.functionExpression.parameters, nameToken: node.name);

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _measure(node, node.parameters, nameToken: node.name);

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      // An unnamed constructor's `name` is null (its name is the class
      // name); `errorRange` spans the constructor's name portion -- the
      // class name when unnamed, the full `Class.name` when named -- so
      // the diagnostic always starts at the class name.
      _measure(node, node.parameters, sourceRange: node.errorRange);

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure inside a named declaration is skipped: only the
    // outermost standalone closure gets its own measurement, and a
    // nested closure's parameters count toward nothing.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.parameters);
  }

  void _measure(
    AstNode node,
    FormalParameterList? parameters, {
    Token? nameToken,
    SourceRange? sourceRange,
  }) {
    if (parameters == null) return;
    var count = 0;
    for (final parameter in parameters.parameters) {
      final type = parameter.declaredFragment?.element.type;
      if (type != null && type.isDartCoreBool) count++;
    }
    if (count <= limit) return;
    if (sourceRange != null) {
      rule.reportAtSourceRange(sourceRange, arguments: [count, limit]);
    } else if (nameToken != null && !nameToken.isSynthetic) {
      rule.reportAtToken(nameToken, arguments: [count, limit]);
    } else {
      rule.reportAtNode(node, arguments: [count, limit]);
    }
  }
}
