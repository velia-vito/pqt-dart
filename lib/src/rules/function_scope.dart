import 'package:analyzer/dart/ast/ast.dart';

/// Whether [node] is a standalone function expression: the outermost
/// [FunctionExpression] with no [FunctionDeclaration], [MethodDeclaration],
/// [ConstructorDeclaration] or [FunctionExpression] ancestor.
///
/// Closures inside named declarations fold into those declarations'
/// measurements, and nested closures fold into their outermost ancestor's,
/// so only standalone expressions — a closure assigned to a top-level or
/// class variable, passed as a top-level argument, and so on — need
/// measuring on their own.
bool isStandaloneFunctionExpression(FunctionExpression node) {
  for (
    AstNode? current = node.parent;
    current != null;
    current = current.parent
  ) {
    if (current is FunctionDeclaration ||
        current is MethodDeclaration ||
        current is ConstructorDeclaration ||
        current is FunctionExpression) {
      return false;
    }
  }
  return true;
}
