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

/// Reports functions whose control-flow nesting depth exceeds the configured
/// limit (`nesting.limit`, default 4).
///
/// Depth semantics:
///
/// * The function body starts at depth 0; entering the body of an `if`, a
///   loop, a `switch` (statement or expression), or a ternary branch adds one
///   level.
/// * An `else if` chain does not add levels: every body in the chain sits at
///   the same depth as the first `if`'s body. A plain `else` body sits at the
///   same depth as its `if`'s body.
/// * `try`, `catch`, and `finally` are transparent: their blocks sit at the
///   depth of the enclosing structure.
/// * Closures (function expressions) count toward the enclosing named
///   function; nested *named* functions restart the depth and are measured
///   independently.
/// * Standalone function expressions — the outermost closure not lexically
///   inside a named function declaration — are measured on their own; the
///   diagnostic points at the whole expression.
class NestingRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_nesting',
    'Control-flow nesting depth {0} exceeds the limit of {1}.',
    correctionMessage: 'Extract the deeply nested code into its own function.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is positional
  /// so the private field can use an initializing formal (named parameters may
  /// not start with `_`).
  NestingRule([this._config])
    : super(
        name: 'pqt_nesting',
        description: 'Control-flow block nesting depth per function.',
      );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('nesting') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('nesting')!;
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final NestingRule rule;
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
    final depth = _DepthWalker().run(body);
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

/// Computes the maximum control-flow nesting depth of one function body.
class _DepthWalker {
  int run(AstNode body) => _depthWithin(body, 0);

  /// Returns the deepest control-flow body reachable within [node], given
  /// that [node]'s own contents sit at [depth].
  int _depthWithin(AstNode node, int depth) {
    // Nested named functions restart depth and are measured independently.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration) {
      return depth;
    }

    switch (node) {
      case IfStatement():
        var max = _depthWithin(node.expression, depth);
        max = _deeper(max, _depthWithin(node.thenStatement, depth + 1));
        final elseStatement = node.elseStatement;
        if (elseStatement != null) {
          if (elseStatement is IfStatement) {
            // `else if`: the chain stays at the original depth.
            max = _deeper(max, _depthWithin(elseStatement, depth));
          } else {
            max = _deeper(max, _depthWithin(elseStatement, depth + 1));
          }
        }
        return max;
      case ForStatement():
      case WhileStatement():
      case DoStatement():
        var max = depth;
        for (final child in node.childEntities.whereType<AstNode>()) {
          max = _deeper(
            max,
            _depthWithin(child, child is Statement ? depth + 1 : depth),
          );
        }
        return max;
      case SwitchStatement():
        var max = _depthWithin(node.expression, depth);
        for (final member in node.members) {
          max = _deeper(max, _depthWithin(member, depth + 1));
        }
        return max;
      case SwitchExpression():
        var max = _depthWithin(node.expression, depth);
        for (final switchCase in node.cases) {
          max = _deeper(max, _depthWithin(switchCase, depth + 1));
        }
        return max;
      case ConditionalExpression():
        var max = _depthWithin(node.condition, depth);
        max = _deeper(max, _depthWithin(node.thenExpression, depth + 1));
        max = _deeper(max, _depthWithin(node.elseExpression, depth + 1));
        return max;
      default:
        // Includes try/catch/finally, which are transparent.
        var max = depth;
        for (final child in node.childEntities.whereType<AstNode>()) {
          max = _deeper(max, _depthWithin(child, depth));
        }
        return max;
    }
  }

  static int _deeper(int a, int b) => a > b ? a : b;
}
