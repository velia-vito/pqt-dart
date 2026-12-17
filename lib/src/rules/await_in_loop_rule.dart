import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

/// Sink invoked for every await occurrence collected inside the measured
/// scope.
///
/// An occurrence is an [AwaitExpression] node, or — for a `for await`
/// loop — the LOOP node itself: the loop's `await` is the `awaitKeyword`
/// token, which has no node of its own, so the loop carries the
/// occurrence (T8-B1 await-for fix).
///
/// A typedef rather than an inline function type: the analyzer does not
/// associate doc comments with inline function-typed parameters, so the
/// doc_comment gate could never be satisfied on such a parameter.
typedef _AwaitSink = void Function(AstNode);

/// Reports functions with more `await` expressions inside loops than the
/// configured limit (`await_in_loop.limit`, default 0 — fire on any
/// occurrence).
///
/// Counting semantics (probe-verified, NOTES.md):
///
/// * An `await` counts when the ancestor chain from the await up to the
///   measured function hits a LOOP before any function boundary. Loops
///   are for/for-in/while/do-while statements and collection-for
///   (`ForElement`). The check is lexical: an `await` in a for-initializer
///   or loop condition counts like one in the body.
/// * A `for await` loop's implicit await is the loop's `awaitKeyword`
///   TOKEN — no [AwaitExpression] node exists for it. The loop node
///   itself is collected as ONE occurrence and counts when it sits
///   inside another loop: its implicit await runs per iteration of the
///   outer loop (T8-B1 await-for fix; spec T8-B1: `await for` inside a
///   loop counts).
/// * A nested closure or local function is a BOUNDARY: its awaits run
///   when it runs, not per iteration of the enclosing loop, so they are
///   never attributed to the enclosing function.
/// * Local functions are declarations and measure on their own; the
///   enclosing function's walk skips their subtrees (no double
///   counting). Closures nested inside named declarations fold away:
///   their awaits are neither attributed outward nor measured
///   separately.
/// * A constructor can never fire: a constructor body cannot be async,
///   and any `await` inside one sits behind a closure boundary.
///
/// A FunctionDeclaration's own FunctionExpression wrapper (AST quirk:
/// FunctionDeclaration > FunctionExpression > body) is not a boundary;
/// every other function-like node is. MethodDeclaration and
/// ConstructorDeclaration carry their body directly (no wrapper).
///
/// Reporting is per occurrence (T8-B1 anchor fix): when a scope's
/// in-loop count exceeds the limit, EVERY in-loop occurrence carries a
/// diagnostic anchored at the occurrence itself — the [AwaitExpression],
/// or the loop node for a `for await` header — each reporting the
/// scope's total count and the limit.
///
/// There is no standard await-in-loop lint; the correction suggests
/// `Future.wait` for the sequential-await smell.
class AwaitInLoopRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_await_in_loop',
    '{0} has {1} awaits inside loops, exceeding the limit of {2}.',
    correctionMessage:
        'Awaits inside a loop run one after another; consider Future.wait '
        'to run them concurrently.',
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
  AwaitInLoopRule([
    /// The config to read the limit from, or null for `pqt_dart.yaml`.
    this._config,
  ]) : super(
         name: 'pqt_await_in_loop',
         description: 'Awaits inside loops per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('await_in_loop') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('await_in_loop')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits every declaration kind the await-in-loop gate covers.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final AwaitInLoopRule rule;

  /// The maximum number of in-loop awaits allowed per function.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the owning rule, the limit this visitor checks against, and
  /// the analysis context for one measurement pass.
  _Visitor(
    /// The rule whose diagnostics are reported.
    this.rule,

    /// The maximum number of in-loop awaits allowed per function.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Measures a top-level function's in-loop awaits.
  @override
  void visitFunctionDeclaration(
    /// The visited function declaration whose awaits are measured.
    FunctionDeclaration node,
  ) => _measure(node, ownFunctionExpression: node.functionExpression);

  /// Measures a method's in-loop awaits.
  @override
  void visitMethodDeclaration(
    /// The visited method declaration whose awaits are measured.
    MethodDeclaration node,
  ) => _measure(node);

  /// Measures a constructor declaration; registered for family
  /// completeness (a constructor body cannot be async, so the
  /// measurement is provably always 0).
  @override
  void visitConstructorDeclaration(
    /// The visited constructor declaration.
    ConstructorDeclaration node,
  ) =>
      // A constructor body cannot be async; registered for family
      // consistency (the measurement is provably always 0).
      _measure(node);

  /// Measures a function expression's in-loop awaits; only the
  /// outermost standalone closure is measured (a nested closure folds
  /// into its enclosing declaration).
  @override
  void visitFunctionExpression(
    /// The visited function expression node.
    FunctionExpression node,
  ) {
    // A closure inside a named declaration folds into that declaration;
    // only the outermost standalone closure gets its own measurement.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  /// Counts the awaits attributed to [scope] and reports when the count
  /// exceeds the limit.
  ///
  /// When more occurrences sit inside loops than the limit tolerates,
  /// every in-loop occurrence is reported — one lint per occurrence,
  /// anchored at the occurrence itself (the [AwaitExpression], or the
  /// loop node for a `for await` header) — each carrying the scope's
  /// total count and the limit (T8-B1 anchor fix).
  void _measure(
    /// The declaration whose body is measured for in-loop awaits.
    AstNode scope, {

    /// The declaration's own FunctionExpression wrapper, exempt from
    /// the boundary check (a FunctionDeclaration's wrapper is not a
    /// function boundary).
    AstNode? ownFunctionExpression,
  }) {
    final occurrences = <AstNode>[];
    for (final child in scope.childEntities.whereType<AstNode>()) {
      _collect(child, scope, ownFunctionExpression, (
        /// The await occurrence collected from the measured subtree.
        node,
      ) {
        if (_isInsideLoop(node, scope, ownFunctionExpression)) {
          occurrences.add(node);
        }
      });
    }
    if (occurrences.length <= limit) return;
    final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
    final entityName = functionEntityName(scope, unit.lineInfo);
    for (final node in occurrences) {
      rule.reportAtNode(
        node,
        arguments: [entityName, occurrences.length, limit],
      );
    }
  }

  /// Walks [node]'s subtree handing every await occurrence to [onAwait]:
  /// each [AwaitExpression], plus each `for await` loop node (its
  /// implicit await is a token with no node of its own — T8-B1
  /// await-for fix). Awaits behind a loop ancestor count; nested local
  /// functions are never entered (they measure on their own, no double
  /// counting).
  void _collect(
    /// The subtree node currently being walked.
    AstNode node,

    /// The declaration whose in-loop awaits are being measured.
    AstNode scope,

    /// The scope's own FunctionExpression wrapper, exempt from the
    /// boundary check (see [_isInsideLoop]).
    AstNode? ownFunctionExpression,

    /// Called for every collected occurrence; decides whether it counts.
    _AwaitSink onAwait,
  ) {
    if (node is AwaitExpression) {
      onAwait(node);
    }
    // A `for await` loop's implicit await is the awaitKeyword TOKEN on
    // the loop node; hand the loop itself to the sink as one occurrence.
    // The sink's loop check decides whether it counts (a `for await`
    // inside another loop runs its implicit await per outer iteration).
    if (node is ForStatement && node.awaitKeyword != null) {
      onAwait(node);
    } else if (node is ForElement && node.awaitKeyword != null) {
      onAwait(node);
    }
    // A nested local function measures on its own: its awaits belong to
    // it, never to this measurement (no double counting).
    if (node is FunctionDeclaration) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collect(child, scope, ownFunctionExpression, onAwait);
    }
  }

  /// Whether [awaitNode] sits inside a loop before reaching the measured
  /// [scope]: a loop ancestor means the occurrence counts; a function
  /// boundary (other than the scope's own wrapper) means it does not.
  /// [awaitNode] is an [AwaitExpression] or — for a `for await` header —
  /// the loop node itself, whose implicit await counts only when an
  /// OUTER loop encloses it.
  static bool _isInsideLoop(
    /// The await expression being classified.
    AstNode awaitNode,

    /// The declaration whose body is measured.
    AstNode scope,

    /// The scope's own FunctionExpression wrapper, not a boundary.
    AstNode? ownFunctionExpression,
  ) {
    for (
      AstNode? current = awaitNode.parent;
      current != null && current != scope;
      current = current.parent
    ) {
      if (_isLoop(current)) return true;
      // The declaration's OWN FunctionExpression wrapper is not a
      // boundary (AST quirk: FunctionDeclaration > FunctionExpression).
      if (_isFunctionBoundary(current) && current != ownFunctionExpression) {
        return false;
      }
    }
    return false;
  }

  /// Whether [node] is one of the loop forms the gate counts: for,
  /// for-in, while, do-while or a collection-for element.
  static bool _isLoop(
    /// The node to classify as a loop form or not.
    AstNode node,
  ) =>
      node is ForStatement ||
      node is ForElement ||
      node is WhileStatement ||
      node is DoStatement;

  /// Whether [node] is function-like: an await past one runs when that
  /// function runs, never per iteration of an enclosing loop.
  static bool _isFunctionBoundary(
    /// The node to classify as a function boundary or not.
    AstNode node,
  ) =>
      node is FunctionDeclaration ||
      node is MethodDeclaration ||
      node is ConstructorDeclaration ||
      node is FunctionExpression;
}
