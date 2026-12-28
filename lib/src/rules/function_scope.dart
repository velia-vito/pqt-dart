import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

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
        current is PrimaryConstructorDeclaration ||
        current is FunctionExpression) {
      return false;
    }
  }
  return true;
}

/// The human-readable name of the function-like [node] a function-family
/// gate measures, used as the first diagnostic argument so every pqt
/// message names its subject.
///
/// Naming rules (family convention, shared by the function-family gates):
///
/// * [FunctionDeclaration] and [MethodDeclaration]: the declared name.
/// * [ConstructorDeclaration]: the constructor's own name token when it is
///   named; otherwise the enclosing class's name.
/// * A standalone [FunctionExpression] (see [isStandaloneFunctionExpression]):
///   `closure at line N`, where N is the one-based line of the
///   expression's first character.
/// * Anything else — or a nameless form whose guards all fail — falls back
///   to `function at line N`.
String functionEntityName(
  /// The function-like declaration or expression being measured.
  AstNode node,

  /// The line map of the compilation unit containing [node]; only the
  /// line-number fallback labels consult it.
  LineInfo lineInfo,
) {
  switch (node) {
    case FunctionDeclaration():
      return _namedOrLineLabel(node, node.name.lexeme, lineInfo);
    case MethodDeclaration():
      return _namedOrLineLabel(node, node.name.lexeme, lineInfo);
    case ConstructorDeclaration():
      // An unnamed constructor's `name` is null; fall back to the
      // enclosing class's name, and to the line label when even that is
      // unavailable.
      return _namedOrLineLabel(
        node,
        node.name?.lexeme ?? _enclosingClassName(node),
        lineInfo,
      );
    case PrimaryConstructorDeclaration():
      return _namedOrLineLabel(
        node,
        node.constructorName?.name.lexeme ?? _enclosingClassName(node),
        lineInfo,
      );
    case FunctionExpression():
      return 'closure at line ${_lineNumber(node, lineInfo)}';
    default:
      return _functionAtLineLabel(node, lineInfo);
  }
}

/// Returns [name] when it is non-null and non-empty, otherwise the
/// `function at line N` fallback label for [node].
String _namedOrLineLabel(
  /// The node whose start line labels the fallback.
  AstNode node,

  /// The candidate name, or null when the form carries none.
  String? name,

  /// The line map of the unit containing [node].
  LineInfo lineInfo,
) {
  if (name != null && name.isNotEmpty) return name;
  return _functionAtLineLabel(node, lineInfo);
}

/// The `function at line N` fallback label for [node], N being the
/// one-based line of its first character.
String _functionAtLineLabel(
  /// The node whose start line labels the fallback.
  AstNode node,

  /// The line map of the unit containing [node].
  LineInfo lineInfo,
) => 'function at line ${_lineNumber(node, lineInfo)}';

/// The lexeme of the enclosing class's name for [node], or null when no
/// enclosing [ClassDeclaration] exists or its name token is empty.
String? _enclosingClassName(
  /// The constructor declaration whose enclosing class is searched.
  AstNode node,
) {
  for (
    AstNode? current = node.parent;
    current != null;
    current = current.parent
  ) {
    if (current is ClassDeclaration) {
      final name = current.namePart.typeName.lexeme;
      return name.isEmpty ? null : name;
    }
  }
  return null;
}

/// The one-based line number of [node]'s first character under
/// [lineInfo]; a node without a source position (offset below zero)
/// reports line 1 rather than throwing.
int _lineNumber(
  /// The node whose first character is located.
  AstNode node,

  /// The line map of the unit containing [node].
  LineInfo lineInfo,
) {
  final offset = node.offset;
  return offset < 0 ? 1 : lineInfo.getLocation(offset).lineNumber;
}
