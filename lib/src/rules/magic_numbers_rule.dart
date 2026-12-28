import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/async_analysis.dart';
import 'function_gate.dart';

/// Reports unnamed numeric literals inside function bodies that exceed the
/// configured limit (`magic_numbers.limit`, default 0 — fire on any
/// occurrence).
///
/// Exempt contexts: `const` declarations/expressions, metadata
/// annotations, enum constants, default parameter values, and trivial
/// constants (`0`, `1`, `-1`, `2`, `0.0`, `1.0`). Also exempts the direct
/// initializer of a `final` local variable (`final timeout = 30;`) so
/// naming a literal resolves the warning cleanly.
class MagicNumbersRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_magic_numbers',
    '{0} contains {1} magic numbers, exceeding the limit of {2}.',
    correctionMessage: 'Extract numeric literals into named constants.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule with an optional injected configuration.
  MagicNumbersRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'magic_numbers',
         code,
         description: 'Unnamed numeric literals per function.',
         config: config,
         check: _checkMagicNumbers,
       );
}

/// Trivial integer values allowed inline without naming.
const Set<int> _trivialInts = <int>{-1, 0, 1, 2};

/// Finds non-trivial unnamed numeric literals inside [shape]'s body.
void _checkMagicNumbers(FunctionGate gate, FunctionShape shape) {
  final body = shape.body;
  if (body == null) return;
  final ownFn = shape.owner is FunctionDeclaration
      ? (shape.owner as FunctionDeclaration).functionExpression
      : null;
  final occurrences = <AstNode>[];
  walkSameFunctionScope(body, ownFn, (node) {
    if (node is! IntegerLiteral && node is! DoubleLiteral) return;
    if (_isTrivialLiteral(node)) return;
    if (_isAllowedNumericContext(node)) return;
    occurrences.add(node);
  });
  reportFunctionOccurrences(gate, shape, occurrences);
}

/// Whether [node] is a trivial numeric constant (`-1`, `0`, `1`, `2`, `0.0`,
/// `1.0`, `-1.0`).
bool _isTrivialLiteral(AstNode node) {
  final negated =
      node.parent is PrefixExpression &&
      (node.parent as PrefixExpression).operator.type == TokenType.MINUS;
  if (node is IntegerLiteral) {
    final value = node.value;
    if (value == null) return true;
    return _trivialInts.contains(negated ? -value : value);
  }
  if (node is DoubleLiteral) {
    final value = negated ? -node.value : node.value;
    return value == -1.0 || value == 0.0 || value == 1.0;
  }
  return true;
}

/// Whether [node] sits in a named-constant or exempt declaration context.
bool _isAllowedNumericContext(AstNode node) {
  final parent = node.parent;
  if (parent is VariableDeclaration &&
      parent.parent is VariableDeclarationList) {
    final list = parent.parent as VariableDeclarationList;
    if (list.isConst || list.isFinal) return true;
  }
  if (parent is PrefixExpression && parent.parent is VariableDeclaration) {
    final v = parent.parent as VariableDeclaration;
    if (v.parent is VariableDeclarationList) {
      final list = v.parent as VariableDeclarationList;
      if (list.isConst || list.isFinal) return true;
    }
  }
  for (AstNode? cur = node.parent; cur != null; cur = cur.parent) {
    if (cur is Annotation ||
        cur is EnumConstantDeclaration ||
        cur is FormalParameter) {
      return true;
    }
    if (cur is InstanceCreationExpression && cur.isConst) return true;
    if (cur is TypedLiteral && cur.isConst) return true;
    if (cur is FunctionBody) return false;
  }
  return false;
}
