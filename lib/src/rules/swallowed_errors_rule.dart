import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/async_analysis.dart';
import 'function_gate.dart';

/// Reports functions with more exception-swallowing catch clauses than
/// the configured limit (`swallowed_errors.limit`, default 0 — fire on
/// any occurrence).
///
/// A catch clause SWALLOWS the exception when:
///
/// * its body is empty or comment-only — comments are not statements, so
///   an empty statement list covers both forms, OR
/// * it declares an exception parameter that is never used (no
///   identifier anywhere in the body resolves to the parameter element)
///   AND the body contains no `throw`/`rethrow`.
///
/// An empty body is accepted when the clause names the one exception it is
/// for (`on NotFound`, not `on Exception` or `on Object`) and a comment in it
/// says why nothing has to be done: that is a decision, not an oversight.
/// With such a comment, a clause may also catch everything when the `try`
/// awaits a browser's promise (`await promise.toDart`): a browser refuses with
/// a JavaScript value, which has no Dart type to name.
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
class SwallowedErrorsRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_swallowed_errors',
    '{0} has {1} catch clauses that swallow the exception, exceeding '
        'the limit of {2}.',
    correctionMessage:
        'Use, log or rethrow the caught exception instead of swallowing it.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  SwallowedErrorsRule([
    /// The configuration to use; when omitted, the project's `pqt_dart.yaml`
    /// is consulted at analysis time.
    PqtConfig? config,
  ]) : super(
         'swallowed_errors',
         code,
         description: 'Catch clauses that swallow the exception per function.',
         config: config,
         check: _checkSwallowedErrors,
       );
}

/// Reports functions whose swallowed-errors count exceeds the limit.
void _checkSwallowedErrors(
  /// The active gate state.
  FunctionGate gate,

  /// The measured function shape.
  FunctionShape shape,
) {
  final found = <CatchClause>[];
  for (final child in shape.owner.childEntities.whereType<AstNode>()) {
    _collectCatchClauses(child, found);
  }
  final swallowed = <AstNode>[
    for (final clause in found)
      if (_isSwallowed(clause)) clause,
  ];
  reportFunctionOccurrences(gate, shape, swallowed);
}

/// Walks [node]'s subtree collecting catch clauses into [out], skipping
/// nested local functions.
void _collectCatchClauses(
  /// The node whose descendants are walked.
  AstNode node,

  /// Accumulator of catch clauses found.
  List<CatchClause> out,
) {
  if (node is CatchClause) out.add(node);
  if (node is FunctionDeclaration) return;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _collectCatchClauses(child, out);
  }
}

/// Returns whether [clause] swallows its exception.
bool _isSwallowed(
  /// The catch clause to inspect.
  CatchClause clause,
) {
  if (clause.body.statements.isEmpty) return !_isExplained(clause);
  final parameter = clause.exceptionParameter;
  if (parameter == null) return false;
  if (_containsThrowOrRethrow(clause.body, null)) return false;
  final element = parameter.declaredFragment?.element;
  if (element == null) return false;
  return !_containsUse(clause.body, element);
}

/// Types that stand for any failure rather than a certain one.
const Set<String> _anyFailure = <String>{'Object', 'Exception', 'Error'};

/// Returns whether the empty [clause] has a comment, and is for one certain
/// exception or for what a browser refuses.
bool _isExplained(
  /// The catch clause with an empty body.
  CatchClause clause,
) {
  if (clause.body.rightBracket.precedingComments == null) return false;
  return _namesCertainException(clause) || _awaitsPromise(clause.parent);
}

/// Returns whether [clause] is for one exception rather than for any failure.
bool _namesCertainException(
  /// The catch clause to inspect.
  CatchClause clause,
) {
  final element = clause.exceptionType?.type?.element;
  if (element is! InterfaceElement) return false;
  return !element.library.isDartCore || !_anyFailure.contains(element.name);
}

/// Returns whether the body of [statement] awaits a promise of a browser.
bool _awaitsPromise(
  /// The `try` statement around a catch clause.
  AstNode? statement,
) {
  if (statement is! TryStatement) return false;
  var isFound = false;
  walkSameFunctionScope(statement.body, null, (
    /// A node of the body.
    AstNode node,
  ) {
    if (node is AwaitExpression && _isPromise(node.expression)) isFound = true;
  });
  return isFound;
}

/// Returns whether [awaited] is `promise.toDart`, from `dart:js_interop`.
bool _isPromise(
  /// The awaited expression.
  Expression awaited,
) {
  final name = switch (awaited) {
    PropertyAccess(:final propertyName) => propertyName,
    PrefixedIdentifier(:final identifier) => identifier,
    _ => null,
  };
  return name?.name == 'toDart' &&
      name?.element?.library?.uri.toString() == 'dart:js_interop';
}

/// Returns whether [node]'s subtree contains a throw or rethrow that
/// surfaces into the subtree's own scope.
bool _containsThrowOrRethrow(
  /// The AST subtree to search.
  AstNode node,

  /// The node that lexically contains [node], or null at the root.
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
bool _isInvokedClosure(
  /// The closure to inspect.
  FunctionExpression closure,

  /// The lexical parent of [closure], or null when it has none.
  AstNode? parent,
) {
  AstNode expression = closure;
  while (expression.parent is ParenthesizedExpression) {
    expression = expression.parent!;
  }
  final calleeParent = expression.parent;
  if (calleeParent is InvocationExpression &&
      calleeParent.function == expression) {
    return true;
  }
  if (parent is Argument && parent.argumentExpression == closure) {
    return true;
  }
  if (parent is ArgumentList) {
    final grandparent = parent.parent;
    if (grandparent is InvocationExpression ||
        grandparent is InstanceCreationExpression) {
      return true;
    }
  }
  return false;
}

/// Returns whether [node]'s subtree references [element].
bool _containsUse(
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
