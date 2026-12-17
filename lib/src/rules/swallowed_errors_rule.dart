import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

/// Sink invoked for every catch clause found below a walked node.
///
/// A typedef rather than an inline function type: the analyzer does not
/// associate doc comments with inline function-typed parameters, so the
/// doc_comment gate could never be satisfied on such a parameter.
typedef _CatchSink = void Function(CatchClause);

/// Reports functions with more exception-swallowing catch clauses than
/// the configured limit (`swallowed_errors.limit`, default 0 — fire on
/// any occurrence).
///
/// A catch clause SWALLOWS the exception when (probe-verified semantics,
/// NOTES.md):
///
/// * its body is empty or comment-only — comments are not statements, so
///   an empty statement list covers both forms, OR
/// * it declares an exception parameter that is never used (no
///   identifier anywhere in the body resolves to the parameter element)
///   AND the body contains no `throw`/`rethrow`.
///
/// Usage is resolution-based (family convention): `Identifier.element`
/// compared against `parameter.declaredFragment?.element` — element
/// identity is form-safe (probe-verified, including on-clause parameters,
/// whose type resolves through the on-type). Deferred uses count: an
/// identifier inside a nested closure inside the body is a use.
///
/// Throw surfacing is closure-aware (T8-B1): a `throw`/`rethrow` inside a
/// closure counts ONLY when that closure is lexically invoked in the try
/// scope — as the callee of an invocation (`(() {...})()`, parenthesized
/// or bare) or as a named or positional argument of one (`f(cb: c)`,
/// `f(c)`, `Timer(duration, c)`). An uncalled closure's throw never
/// surfaces into the enclosing catch scope.
///
/// Documented edges:
///
/// * An `on`-only clause (no capture parameter) is only flagged for an
///   empty body — there is no parameter to be unused.
/// * Bare `catch { }` is INVALID Dart (`catchSyntax`: catch must be
///   followed by parenthesized identifiers); invalid code is out of
///   scope — on recovered trees the rule stays sane but does not
///   guarantee meaningful counts.
/// * Only the exception parameter matters: an unused stack-trace
///   parameter alongside a used exception is clean.
/// * Invocation detection is lexical (the parent chain): a closure
///   called through a variable (`final c = () {...}; c();`) is NOT
///   detected — its literal's lexical position is the declaration — so
///   its throw stays inside it. False negatives beat false positives.
/// * The `catch (_)` wildcard is not special-cased (audit item,
///   DECLINED): exempting `_` would rest on a weak analogy to the
///   standard `empty_catches` lint — `_` there marks an intentionally
///   EMPTY body, while this rule counts silent DISCARD regardless of the
///   parameter's shape, and an unused `_` is precisely the clearest
///   declaration of intent to swallow. The divergence is deliberate.
///
/// Counting is per measured function (function family): catches inside
/// nested closures fold into the enclosing declaration (catches are
/// statements — attribution is unambiguous, and closures are never
/// measured separately); catches inside local functions belong to those
/// functions, never to the enclosing one (local functions measure on
/// their own — no double counting).
///
/// Reporting is per swallowed clause (T8-B1 anchor fix): when a scope's
/// swallowed count exceeds the limit, EVERY swallowed catch clause carries
/// a diagnostic anchored at the clause itself, each reporting the scope's
/// total swallowed count and the limit.
///
/// Delta over the standard `empty_catches` lint: comment-only bodies,
/// unused exception parameters without throw/rethrow, and per-function
/// counting.
class SwallowedErrorsRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_swallowed_errors',
    '{0} has {1} catch clauses that swallow the exception, exceeding '
        'the limit of {2}.',
    correctionMessage:
        'Use, log or rethrow the caught exception instead of swallowing it.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Pre-resolved project configuration; `null` falls back to reading
  /// `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  SwallowedErrorsRule([
    /// Pre-resolved project configuration; `null` falls back to reading
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_swallowed_errors',
         description: 'Catch clauses that swallow the exception per function.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('swallowed_errors') ||
        !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('swallowed_errors')!;
    final visitor = _Visitor(this, limit, context);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

/// Visits declaration bodies and counts the exceptions they swallow.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that receives the finding when the limit is exceeded.
  final SwallowedErrorsRule rule;

  /// Maximum number of swallowed exceptions tolerated before reporting.
  final int limit;

  /// The analysis context providing the current compilation unit.
  final RuleContext _context;

  /// Binds the reporting [rule], the [limit] to check against, and the
  /// analysis context for one measurement pass.
  _Visitor(
    /// The rule that receives the finding when the limit is exceeded.
    this.rule,

    /// Maximum number of swallowed exceptions tolerated before reporting.
    this.limit,

    /// The analysis context providing the current compilation unit.
    this._context,
  );

  /// Measures swallowed exceptions inside the function/method/constructor body.
  @override
  void visitFunctionDeclaration(
    /// The function declaration node being visited.
    FunctionDeclaration node,
  ) => _measure(node);

  /// Measures swallowed exceptions inside the function/method/constructor body.
  @override
  void visitMethodDeclaration(
    /// The method declaration node being visited.
    MethodDeclaration node,
  ) => _measure(node);

  /// Measures swallowed exceptions inside the function/method/constructor body.
  @override
  void visitConstructorDeclaration(
    /// The constructor declaration node being visited.
    ConstructorDeclaration node,
  ) => _measure(node);

  /// Measures swallowed exceptions inside a standalone closure body.
  @override
  void visitFunctionExpression(
    /// The function expression node being visited.
    FunctionExpression node,
  ) {
    // A closure inside a named declaration folds into that declaration;
    // only the outermost standalone closure gets its own measurement.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  /// Measures swallowed exceptions inside the given scope.
  ///
  /// When more clauses swallow than the limit tolerates, every swallowed
  /// catch clause is reported — one lint per clause, anchored at the
  /// clause itself — each carrying the scope's total swallowed count and
  /// the limit (T8-B1 anchor fix: the diagnostic points at each offending
  /// catch clause rather than at the function name).
  void _measure(
    /// The declaration scope whose body is searched.
    AstNode scope,
  ) {
    final swallowed = <CatchClause>[];
    for (final child in scope.childEntities.whereType<AstNode>()) {
      _collect(child, (
        /// The catch clause found during the walk.
        clause,
      ) {
        if (_isSwallowed(clause)) swallowed.add(clause);
      });
    }
    if (swallowed.length <= limit) return;
    final unit = _context.currentUnit?.unit ?? _context.definingUnit.unit;
    final entityName = functionEntityName(scope, unit.lineInfo);
    for (final clause in swallowed) {
      rule.reportAtNode(
        clause,
        arguments: [entityName, swallowed.length, limit],
      );
    }
  }

  /// Walks the subtree below the given node, reporting every catch clause found.
  void _collect(
    /// The AST node whose descendants are walked.
    AstNode node,

    /// Callback invoked for every catch clause found.
    _CatchSink onCatch,
  ) {
    if (node is CatchClause) {
      onCatch(node);
    }
    // A nested local function measures on its own: its catches belong to
    // it, never to this measurement (no double counting). Closures are
    // NOT skipped: their catches fold into this measurement.
    if (node is FunctionDeclaration) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collect(child, onCatch);
    }
  }

  /// Returns whether the given catch clause swallows its exception.
  static bool _isSwallowed(
    /// The catch clause to inspect.
    CatchClause clause,
  ) {
    // Empty or comment-only body: comments are not statements, so an
    // empty statement list covers both forms.
    if (clause.body.statements.isEmpty) return true;
    final parameter = clause.exceptionParameter;
    // An `on`-only clause (no capture) is only flagged for an empty body
    // (documented edge); bare `catch { }` is invalid Dart.
    if (parameter == null) return false;
    // The exception is surfaced when the body throws or rethrows
    // anywhere in its subtree (deferred surfacing counts), subject to the
    // closure-lexing rule below.
    if (_containsThrowOrRethrow(clause.body, null)) return false;
    // The exception is used when any identifier in the body resolves to
    // the parameter element. A null fragment element cannot prove
    // non-use — do not flag (false negatives beat false positives).
    final element = parameter.declaredFragment?.element;
    if (element == null) return false;
    return !_containsUse(clause.body, element);
  }

  /// Returns whether the given subtree contains a throw or rethrow
  /// statement that surfaces into the subtree's own scope.
  ///
  /// Closure-awareness (T8-B1): a [FunctionExpression]'s body is searched
  /// only when the closure is lexically invoked within the subtree
  /// ([_isInvokedClosure]); an uncalled closure's throw never surfaces.
  static bool _containsThrowOrRethrow(
    /// The AST subtree to search.
    AstNode node,

    /// The node that lexically contains [node], or null at the subtree
    /// root.
    AstNode? parent,
  ) {
    if (node is ThrowExpression || node is RethrowExpression) return true;
    if (node is FunctionExpression && !_isInvokedClosure(node, parent)) {
      return false;
    }
    for (final child in node.childEntities.whereType<AstNode>()) {
      if (_containsThrowOrRethrow(child, node)) return true;
    }
    return false;
  }

  /// Returns whether [closure] is lexically invoked by its [parent].
  ///
  /// An invocation counts when the closure — after peeling any
  /// parenthesization (`(c)()` groups it before calling) — is the callee
  /// of an [InvocationExpression] (`function == closure`: `c()`,
  /// `(c)()`), a named argument of a call (`f(cb: c)`: the parent
  /// [Argument] whose `argumentExpression` is the closure), or a
  /// positional argument of a call or construction (`f(c)`: the
  /// analyzer places a positional argument expression directly in the
  /// [ArgumentList], whose parent is the invocation). Any other lexical
  /// position (a variable declaration, a collection literal) leaves the
  /// closure's throws inside it.
  static bool _isInvokedClosure(
    /// The closure to inspect.
    FunctionExpression closure,

    /// The lexical parent of [closure], or null when it has none.
    AstNode? parent,
  ) {
    // Peel parentheses: `(c)()` groups the closure before invoking it.
    AstNode expression = closure;
    while (expression.parent is ParenthesizedExpression) {
      expression = expression.parent!;
    }
    // Callee of an invocation: `c()`, `(c)()`.
    final calleeParent = expression.parent;
    if (calleeParent is InvocationExpression &&
        calleeParent.function == expression) {
      return true;
    }
    // Named argument of a call: `f(cb: c)`.
    if (parent is Argument && parent.argumentExpression == closure) {
      return true;
    }
    // Positional argument of a call or construction: `f(c)` — a
    // positional argument expression sits directly in the ArgumentList
    // (only named arguments get an Argument wrapper).
    if (parent is ArgumentList) {
      final grandparent = parent.parent;
      if (grandparent is InvocationExpression ||
          grandparent is InstanceCreationExpression) {
        return true;
      }
    }
    return false;
  }

  /// Returns whether the given subtree uses the given element.
  static bool _containsUse(
    /// The AST subtree to search.
    AstNode node,

    /// The element whose usage is searched for.
    Element element,
  ) {
    if (node is Identifier && node.element == element) return true;
    for (final child in node.childEntities.whereType<AstNode>()) {
      if (_containsUse(child, element)) return true;
    }
    return false;
  }
}
