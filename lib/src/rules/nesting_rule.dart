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
/// * Collection `if`/`for` elements count like statement `if`s and loops:
///   the element's body sits one level deeper (T8-B1 node-gap fix).
/// * A case clause's `when` guard is a header condition: its expression is
///   evaluated at the case's own depth and earns no level of its own — the
///   case body already sits one level below the switch (T8-B1: `if`/
///   element conditions and switch members are handled explicitly so the
///   guard's depth is pinned; a `switch`-EXPRESSION case is not handled
///   explicitly — the case kinds share no common public interface — but
///   the default children walk evaluates its guard at the case's own
///   depth anyway, so the pin holds on that path too).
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
    '{0} has a control-flow nesting depth of {1}, exceeding the limit of {2}.',
    correctionMessage: 'Extract the deeply nested code into its own function.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The explicit configuration override, or `null` to consult the project's
  /// `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is positional
  /// so the private field can use an initializing formal (named parameters may
  /// not start with `_`).
  NestingRule([
    /// The explicit configuration override, or `null` to consult the
    /// project's `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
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
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits each registered node kind and measures its nesting depth against
/// the configured limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule used to report over-limit nesting.
  final NestingRule rule;

  /// The maximum allowed nesting depth.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting rule, the configured limit for one pass, and
  /// the analysis context for one measurement pass.
  _Visitor(
    /// The rule used to report over-limit nesting.
    this.rule,

    /// The maximum allowed nesting depth.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Checks a named function declaration's body against the limit.
  @override
  void visitFunctionDeclaration(
    /// The declaration whose function-expression body is measured.
    FunctionDeclaration node,
  ) {
    _measure(node, node.functionExpression.body, nameToken: node.name);
  }

  /// Checks a method declaration's body against the limit.
  @override
  void visitMethodDeclaration(
    /// The declaration whose body is measured.
    MethodDeclaration node,
  ) {
    _measure(node, node.body, nameToken: node.name);
  }

  /// Checks a constructor declaration's body against the limit.
  @override
  void visitConstructorDeclaration(
    /// The declaration whose body is measured.
    ConstructorDeclaration node,
  ) {
    // An unnamed constructor's `name` is null (its name is the class name);
    // `errorRange` spans the constructor's name portion -- the class name
    // when unnamed, the full `Class.name` when named -- so the diagnostic
    // always starts at the class name.
    _measure(node, node.body, sourceRange: node.errorRange);
  }

  /// Checks a standalone function expression against the limit.
  @override
  void visitFunctionExpression(
    /// The expression to measure when it stands alone.
    FunctionExpression node,
  ) {
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node, node.body);
  }

  /// Measures [body]'s nesting depth and reports when it exceeds the limit,
  /// anchoring the diagnostic at [nameToken], [sourceRange], or [node] in
  /// that order of preference.
  void _measure(
    /// The node the diagnostic falls back to when nothing else is available.
    AstNode node,

    /// The body whose nesting depth is measured; `null` skips the check.
    AstNode? body, {

    /// Token the diagnostic is anchored at, when non-synthetic.
    Token? nameToken,

    /// Explicit range for the diagnostic, taking precedence over the others.
    SourceRange? sourceRange,
  }) {
    if (body == null) return;
    final depth = _DepthWalker().run(body);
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

/// Computes the maximum control-flow nesting depth of one function body.
class _DepthWalker {
  /// Computes the maximum control-flow nesting depth reachable within
  /// [body], starting the search at depth 0.
  int run(
    /// The body whose nesting depth is computed.
    AstNode body,
  ) => _depthWithin(body, 0);

  /// Returns the deepest control-flow body reachable within [node], given
  /// that [node]'s own contents sit at [depth].
  int _depthWithin(
    /// The node whose descendants are searched.
    AstNode node,

    /// The nesting depth assigned to [node]'s own contents.
    int depth,
  ) {
    // Nested named functions restart depth and are measured independently.
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration) {
      return depth;
    }

    switch (node) {
      case IfStatement():
        var max = _depthWithin(node.expression, depth);
        // Pattern-matching syntax (`if (x case P when G)`) carries the
        // pattern and optional guard in a CaseClause; its contents are
        // header conditions at the if's own depth.
        final caseClause = node.caseClause;
        if (caseClause != null) {
          max = _deeper(max, _depthWithin(caseClause, depth));
        }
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
      case IfElement():
        var max = _depthWithin(node.expression, depth);
        final caseClause = node.caseClause;
        if (caseClause != null) {
          max = _deeper(max, _depthWithin(caseClause, depth));
        }
        max = _deeper(max, _depthWithin(node.thenElement, depth + 1));
        final elseElement = node.elseElement;
        if (elseElement != null) {
          if (elseElement is IfElement) {
            // `else if`: the element chain stays at the original depth.
            max = _deeper(max, _depthWithin(elseElement, depth));
          } else {
            max = _deeper(max, _depthWithin(elseElement, depth + 1));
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
      case ForElement():
        // The loop parts stay at the element's depth; the body element
        // sits one level deeper (mirrors statement loops).
        var max = depth;
        for (final child in node.childEntities.whereType<AstNode>()) {
          max = _deeper(
            max,
            _depthWithin(child, child is CollectionElement ? depth + 1 : depth),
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
        // Pinned gap (T8-B1): the cases are `SwitchExpressionCase` nodes,
        // which fall through to the default children walk — their contents
        // (including a `when`-guard's expression) are all evaluated at the
        // depth handed to the case itself, so the guard-depth pin holds on
        // that path too.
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
      case CaseClause():
        // The `when` guard is a header condition: its expression is
        // evaluated at the case's own depth and earns no level of its own
        // (the case body already sits one level below the switch). Handled
        // explicitly so the guard's depth is pinned on every path that
        // reaches a case clause — switch members, switch-expression cases,
        // and `IfElement` conditions.
        var max = depth;
        final whenClause = node.guardedPattern.whenClause;
        if (whenClause != null) {
          max = _deeper(max, _depthWithin(whenClause.expression, depth));
        }
        for (final child in node.childEntities.whereType<AstNode>()) {
          max = _deeper(max, _depthWithin(child, depth));
        }
        return max;
      case SwitchPatternCase():
        var max = depth;
        final whenClause = node.guardedPattern.whenClause;
        if (whenClause != null) {
          max = _deeper(max, _depthWithin(whenClause.expression, depth));
        }
        for (final child in node.childEntities.whereType<AstNode>()) {
          max = _deeper(max, _depthWithin(child, depth));
        }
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

  /// Returns whichever of [a] or [b] represents the greater depth.
  static int _deeper(
    /// The first candidate depth.
    int a,

    /// The second candidate depth.
    int b,
  ) => a > b ? a : b;
}
