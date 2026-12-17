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

/// Reports functions whose call-argument nesting depth exceeds the
/// configured limit (`call_nesting.limit`, default 4).
///
/// Depth semantics:
///
/// * A call-like expression — [MethodInvocation],
///   [FunctionExpressionInvocation], [InstanceCreationExpression],
///   [DotShorthandInvocation], or [DotShorthandConstructorInvocation] —
///   roots a chain at depth 1; every argument level adds 1, so
///   `f(g(h(x)))` has depth 3.
/// * Receivers do not nest: a fluent chain like `a.b().c().d()` has depth
///   1. Named arguments and spreads are transparent wrappers.
/// * Closures count toward the enclosing named function. Nested *named*
///   functions are excluded entirely — their declaration wrapper is
///   invisible to the enclosing measurement and their bodies are measured
///   on their own.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
/// * Super constructor invocations live in initializer lists, which are
///   never measured.
class CallNestingRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_call_nesting',
    '{0} has a call nesting depth of {1}, exceeding the limit of {2}.',
    correctionMessage: 'Flatten the call chain into intermediate variables.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Project configuration override; `null` reads `pqt_dart.yaml`
  /// at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CallNestingRule([
    /// Pre-resolved project configuration; `null` falls back to
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_call_nesting',
         description: 'Call-argument nesting depth.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('call_nesting') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('call_nesting')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visitor that measures the call-argument nesting of each registered
/// function-like declaration and reports those exceeding [limit].
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports violations.
  final CallNestingRule rule;

  /// Maximum allowed call-argument nesting depth.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting [rule], the depth [limit], and the analysis
  /// context for one measurement pass.
  _Visitor(
    /// The rule that reports violations.
    this.rule,

    /// Maximum allowed call-argument nesting depth.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Measures [node] as a top-level function declaration.
  @override
  void visitFunctionDeclaration(
    /// The function declaration node being measured.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  /// Measures [node] as a method declaration.
  @override
  void visitMethodDeclaration(
    /// The method declaration node being measured.
    MethodDeclaration node,
  ) {
    _measure(node, node.body, nameToken: node.name);
  }

  /// Measures [node] as a constructor declaration.
  @override
  void visitConstructorDeclaration(
    /// The constructor declaration node being measured.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  /// Measures [node] as a standalone function expression.
  @override
  void visitFunctionExpression(
    /// The function expression node being measured.
    FunctionExpression node,
  ) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  /// Measures [node]'s call-argument nesting and reports when the depth
  /// exceeds [limit].
  void _measure(
    /// The declaration node the diagnostic anchors to when [nameToken]
    /// is unusable.
    AstNode node,

    /// The function body to measure; nothing is reported when null.
    AstNode? body, {

    /// Name token the diagnostic anchors to when it is not synthetic.
    Token? nameToken,

    /// Explicit diagnostic range, preferred over [nameToken] and [node].
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final depth = _Depths().run(body);
    if (depth > limit) {
      final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
      final entityName = functionEntityName(node, unit.lineInfo);
      if (sourceRange != null) {
        rule.reportAtSourceRange(
          sourceRange,
          arguments: [entityName, depth, limit],
        );
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(nameToken, arguments: [entityName, depth, limit]);
      } else {
        rule.reportAtNode(node, arguments: [entityName, depth, limit]);
      }
    }
  }
}

/// Computes the maximum call-argument nesting depth of one function body
/// in a single linear walk.
///
/// [argDepth] is the nesting level of the node's enclosing argument lists:
/// a call-like node records `argDepth + 1` and descends into its argument
/// expressions at that deeper level, while every other part of the call
/// (receivers above all) stays at the current level — so fluent chains
/// never add depth.
class _Depths {
  /// Deepest call-argument nesting seen so far.
  int _maxDepth = 0;

  /// Measures [body] and returns the maximum call-argument nesting depth.
  int run(
    /// The function body to measure.
    AstNode body,
  ) {
    _visit(body, 0);
    return _maxDepth;
  }

  /// Visits [node] at [argDepth], recording deeper call nesting.
  void _visit(
    /// The node being visited.
    AstNode node,

    /// Nesting level of the argument lists enclosing this node.
    int argDepth,
  ) {
    // Nested named functions are excluded entirely: the declaration
    // wrapper (a FunctionDeclarationStatement) is invisible to the
    // enclosing measurement and the nested body is measured on its own.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration ||
        node is FunctionDeclarationStatement) {
      return;
    }

    if (_isCallLike(node)) {
      final depth = argDepth + 1;
      if (depth > _maxDepth) _maxDepth = depth;
      for (final child in node.childEntities.whereType<AstNode>()) {
        if (child is ArgumentList) {
          // Argument contents sit one level deeper. `argumentExpression`
          // is the value expression — for named arguments, the part after
          // the colon; spreads and closures are plain expressions here.
          for (final argument in child.arguments) {
            _visit(argument.argumentExpression, depth);
          }
        } else {
          _visit(child, argDepth);
        }
      }
      return;
    }

    for (final child in node.childEntities.whereType<AstNode>()) {
      _visit(child, argDepth);
    }
  }

  /// Whether [node] is a node type whose argument lists add nesting depth.
  ///
  /// Dot shorthands (stable since Dart 3.10) parse to
  /// [DotShorthandInvocation] / [DotShorthandConstructorInvocation] and
  /// carry argument lists like any other call: they count (T8 wiring).
  static bool _isCallLike(
    /// The node to classify.
    AstNode node,
  ) =>
      node is MethodInvocation ||
      node is FunctionExpressionInvocation ||
      node is InstanceCreationExpression ||
      node is DotShorthandInvocation ||
      node is DotShorthandConstructorInvocation;
}
