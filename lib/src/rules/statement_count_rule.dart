import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import 'function_gate.dart';

/// Reports functions with more statements than the limit (`statement_count`,
/// default 40). Every statement counts once, headers such as `if` and `for`
/// included. Blocks and labels only hold others and do not count, and neither does
/// the declaration of a local function, which is measured on its own.
class StatementCountRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_statement_count',
    '{0} has {1} statements, exceeding the limit of {2}.',
    correctionMessage: 'Split the function into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  StatementCountRule([PqtConfig? config])
    : super(
        'statement_count',
        code,
        description: 'Statements per function.',
        config: config,
        check: bodyCheck(_countStatements),
      );
}

/// Counts the statements of [body], without those of local functions.
int _countStatements(
  /// The body to measure.
  AstNode body,
) => body
    .nodesWhere(
      (node) =>
          node is Statement &&
          node is! Block &&
          node is! LabeledStatement &&
          node is! FunctionDeclarationStatement,
      isEdge: isNamedFunction,
    )
    .length;
