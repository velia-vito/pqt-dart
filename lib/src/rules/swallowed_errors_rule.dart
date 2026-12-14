import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config.dart';
import '../pqt_config_access.dart';
import 'function_scope.dart';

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
///
/// Counting is per measured function (function family): catches inside
/// nested closures fold into the enclosing declaration (catches are
/// statements — attribution is unambiguous, and closures are never
/// measured separately); catches inside local functions belong to those
/// functions, never to the enclosing one (local functions measure on
/// their own — no double counting).
///
/// Delta over the standard `empty_catches` lint: comment-only bodies,
/// unused exception parameters without throw/rethrow, and per-function
/// counting.
class SwallowedErrorsRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_swallowed_errors',
    'Function has {0} catch clauses that swallow the exception, exceeding '
        'the limit of {1}.',
    correctionMessage:
        'Use, log or rethrow the caught exception instead of swallowing it.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  SwallowedErrorsRule([this._config])
    : super(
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
    final visitor = _Visitor(this, limit);
    registry.addFunctionDeclaration(this, visitor);
    registry.addMethodDeclaration(this, visitor);
    registry.addConstructorDeclaration(this, visitor);
    registry.addFunctionExpression(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final SwallowedErrorsRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) =>
      _measure(node, nameToken: node.name);

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _measure(node, nameToken: node.name);

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      _measure(node, sourceRange: node.errorRange);

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure inside a named declaration folds into that declaration;
    // only the outermost standalone closure gets its own measurement.
    if (!isStandaloneFunctionExpression(node)) return;
    _measure(node);
  }

  void _measure(AstNode scope, {Token? nameToken, SourceRange? sourceRange}) {
    var count = 0;
    for (final child in scope.childEntities.whereType<AstNode>()) {
      _collect(child, (clause) {
        if (_isSwallowed(clause)) count++;
      });
    }
    if (count <= limit) return;
    if (sourceRange != null) {
      rule.reportAtSourceRange(sourceRange, arguments: [count, limit]);
    } else if (nameToken != null && !nameToken.isSynthetic) {
      rule.reportAtToken(nameToken, arguments: [count, limit]);
    } else {
      rule.reportAtNode(scope, arguments: [count, limit]);
    }
  }

  void _collect(AstNode node, void Function(CatchClause) onCatch) {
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

  static bool _isSwallowed(CatchClause clause) {
    // Empty or comment-only body: comments are not statements, so an
    // empty statement list covers both forms.
    if (clause.body.statements.isEmpty) return true;
    final parameter = clause.exceptionParameter;
    // An `on`-only clause (no capture) is only flagged for an empty body
    // (documented edge); bare `catch { }` is invalid Dart.
    if (parameter == null) return false;
    // The exception is surfaced when the body throws or rethrows
    // anywhere in its subtree (deferred surfacing counts).
    if (_containsThrowOrRethrow(clause.body)) return false;
    // The exception is used when any identifier in the body resolves to
    // the parameter element. A null fragment element cannot prove
    // non-use — do not flag (false negatives beat false positives).
    final element = parameter.declaredFragment?.element;
    if (element == null) return false;
    return !_containsUse(clause.body, element);
  }

  static bool _containsThrowOrRethrow(AstNode node) {
    if (node is ThrowExpression || node is RethrowExpression) return true;
    for (final child in node.childEntities.whereType<AstNode>()) {
      if (_containsThrowOrRethrow(child)) return true;
    }
    return false;
  }

  static bool _containsUse(AstNode node, Element element) {
    if (node is Identifier && node.element == element) return true;
    for (final child in node.childEntities.whereType<AstNode>()) {
      if (_containsUse(child, element)) return true;
    }
    return false;
  }
}
