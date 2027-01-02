import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports functions with more unnamed numbers than the limit (`magic_numbers`,
/// default 0). -1, 0, 1 and 2 need no name, and neither do -1.0, 0.0 and 1.0. A
/// number that a `const` or `final` variable, a constant object, an enum value, an
/// annotation or a default value holds has one. Every closure is measured on its
/// own, and tests are not measured.
class MagicNumbersRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_magic_numbers',
    '{0} contains {1} magic numbers, exceeding the limit of {2}.',
    correctionMessage: 'Extract numeric literals into named constants.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  MagicNumbersRule([PqtConfig? config])
    : super(
        'magic_numbers',
        code,
        description: 'Unnamed numeric literals per function.',
        config: config,
        check: _checkNumbers,
        measuresClosures: true,
        skipsTests: true,
      );
}

/// Reports the unnamed numbers in [shape].
void _checkNumbers(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) => reportEach(
  gate,
  shape,
  shape.body?.nodesWhere(_isMagic, isEdge: isFunction) ?? const [],
);

/// Whether [node] is a number without a name.
bool _isMagic(
  /// The node to test.
  AstNode node,
) {
  final value = switch (node) {
    IntegerLiteral(:final value) => value,
    DoubleLiteral(:final value) => value,
    _ => null,
  };
  return value != null && !_isPlain(node, value) && !_isNamed(node);
}

/// Whether the literal [node] says everything by itself.
bool _isPlain(
  /// The literal.
  AstNode node,

  /// Its value, without a minus in front of it.
  num value,
) {
  if (value == 0 || value == 1 || value == 2 && node is IntegerLiteral) {
    final parent = node.parent;
    final isNegative =
        parent is PrefixExpression && parent.operator.type == TokenType.MINUS;
    return value != 2 || !isNegative;
  }
  return false;
}

/// Whether something around the literal [node] gives it a name.
bool _isNamed(
  /// The literal.
  AstNode node,
) => node.ancestors
    .takeWhile((around) => around is! FunctionBody)
    .any(
      (around) => switch (around) {
        Annotation() || EnumConstantDeclaration() || FormalParameter() => true,
        InstanceCreationExpression(:final isConst) ||
        TypedLiteral(:final isConst) => isConst,
        VariableDeclarationList(:final isConst, :final isFinal) =>
          isConst || isFinal,
        _ => false,
      },
    );
