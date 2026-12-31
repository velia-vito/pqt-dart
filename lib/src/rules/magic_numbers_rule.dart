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
/// naming a literal resolves the warning cleanly. Test files are not measured.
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

  @override
  bool get measuresEveryExpression => true;

  /// Tests are left out: the numbers there are the data and the
  /// expected results, and mean what the test around them says.
  @override
  bool get skipsTests => true;
}

/// Trivial integer values allowed inline without naming.
const Set<int> _trivialInts = <int>{-1, 0, 1, 2};

/// Finds non-trivial unnamed numeric literals inside [shape]'s body.
void _checkMagicNumbers(
  /// Active gate state.
  FunctionGate gate,

  /// Measured function shape.
  FunctionShape shape,
) {
  final body = shape.body;
  if (body == null) return;
  final occurrences = collectNodesInBody(body, shape.owner, _isMagicNumber);
  reportFunctionOccurrences(gate, shape, occurrences);
}

/// Whether [node] is a non-trivial numeric literal outside an exempt context.
bool _isMagicNumber(
  /// Candidate AST node.
  AstNode node,
) {
  if (node is! IntegerLiteral && node is! DoubleLiteral) return false;
  return !_isTrivialLiteral(node) && !_isAllowedNumericContext(node);
}

/// Whether [node] is a trivial numeric constant (`-1`, `0`, `1`, `2`, `0.0`,
/// `1.0`, `-1.0`).
bool _isTrivialLiteral(
  /// Numeric literal node to classify.
  AstNode node,
) {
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

/// Whether [node] sits inside a `const` or `final` variable initializer
/// (including constructor/call arguments such as
/// `final timeout = Duration(seconds: 30);`).
bool _isConstOrFinalInitializer(
  /// Numeric literal node to inspect.
  AstNode node,
) {
  for (AstNode? cur = node.parent; cur != null; cur = cur.parent) {
    if (cur is VariableDeclaration) {
      final list = cur.parent;
      return list is VariableDeclarationList && (list.isConst || list.isFinal);
    }
    if (cur is FunctionBody || cur is Block || cur is Statement) return false;
  }
  return false;
}

/// Whether [ancestor] establishes an exempt constant/declaration context.
bool _isExemptAncestor(
  /// Ancestor AST node between the literal and the function body.
  AstNode ancestor,
) => switch (ancestor) {
  Annotation() || EnumConstantDeclaration() || FormalParameter() => true,
  InstanceCreationExpression(:final isConst) => isConst,
  TypedLiteral(:final isConst) => isConst,
  _ => false,
};

/// Whether [node] sits in a named-constant or exempt declaration context.
bool _isAllowedNumericContext(
  /// Numeric literal node to inspect.
  AstNode node,
) {
  if (_isConstOrFinalInitializer(node)) return true;
  for (AstNode? cur = node.parent; cur != null; cur = cur.parent) {
    if (_isExemptAncestor(cur)) return true;
    if (cur is FunctionBody) return false;
  }
  return false;
}
