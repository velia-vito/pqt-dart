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
///   [FunctionExpressionInvocation], or [InstanceCreationExpression] —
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
    'Call nesting depth {0} exceeds the limit of {1}.',
    correctionMessage: 'Flatten the call chain into intermediate variables.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CallNestingRule([this._config])
    : super(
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
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final CallNestingRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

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
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  void _measure(
    AstNode node,
    AstNode? body, {
    Token? nameToken,
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final depth = _Depths().run(body);
    if (depth > limit) {
      if (sourceRange != null) {
        rule.reportAtSourceRange(sourceRange, arguments: [depth, limit]);
      } else if (nameToken != null && !nameToken.isSynthetic) {
        rule.reportAtToken(nameToken, arguments: [depth, limit]);
      } else {
        rule.reportAtNode(node, arguments: [depth, limit]);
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
  int _maxDepth = 0;

  int run(AstNode body) {
    _visit(body, 0);
    return _maxDepth;
  }

  void _visit(AstNode node, int argDepth) {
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

  static bool _isCallLike(AstNode node) =>
      node is MethodInvocation ||
      node is FunctionExpressionInvocation ||
      node is InstanceCreationExpression;
}
