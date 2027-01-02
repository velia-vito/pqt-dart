import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// A question about one node.
typedef AstNodePredicate = bool Function(AstNode node);

/// Walking up, down and along a syntax tree.
extension AstTree on AstNode {
  /// The nodes directly below this one, in source order.
  Iterable<AstNode> get childNodes => childEntities.whereType<AstNode>();

  /// The nodes around this one, innermost first.
  Iterable<AstNode> get ancestors sync* {
    for (var node = parent; node != null; node = node.parent) {
      yield node;
    }
  }

  /// Calls [visit] for this node and everything below it, but for nothing
  /// below a node that [isEdge].
  void walk(void Function(AstNode node) visit, {AstNodePredicate? isEdge}) {
    visit(this);
    if (isEdge != null && isEdge(this)) return;
    for (final child in childNodes) {
      child.walk(visit, isEdge: isEdge);
    }
  }

  /// The nodes that [walk] visits and that pass [test].
  List<AstNode> nodesWhere(AstNodePredicate test, {AstNodePredicate? isEdge}) {
    final found = <AstNode>[];
    walk((node) {
      if (test(node)) found.add(node);
    }, isEdge: isEdge);
    return found;
  }

  /// Whether this node or one below it passes [test].
  bool contains(AstNodePredicate test) =>
      test(this) || childNodes.any((child) => child.contains(test));

  /// Whether [token] is a part of this node.
  bool covers(Token token) => token.offset >= offset && token.offset < end;

  /// The tokens of this node, without comments and without annotations of the
  /// node itself.
  Iterable<Token> get tokens sync* {
    final self = this;
    // The first token of a documented declaration is its doc comment, which
    // leads nowhere.
    Token? token = self is AnnotatedNode
        ? self.firstTokenAfterCommentAndMetadata
        : beginToken;
    for (; token != null && !token.isEof; token = token.next) {
      if (token.offset >= end) break;
      if (token is! CommentToken && token.offset >= 0) yield token;
    }
  }

  /// The [tokens] that take up room. The others are empty pieces of a string
  /// around `$values`, and what the parser made up to recover from an error.
  Iterable<Token> get codeTokens => tokens.where((token) => !token.isSynthetic);
}

/// Whether [node] is a function with a name, which is measured on its own.
bool isNamedFunction(AstNode node) =>
    node is FunctionDeclaration ||
    node is MethodDeclaration ||
    node is ConstructorDeclaration ||
    node is PrimaryConstructorDeclaration;

/// Whether [node] is a function of any kind, closures included.
bool isFunction(AstNode node) =>
    node is FunctionExpression || isNamedFunction(node);

/// Whether [node] is a loop, as a statement or in a collection.
bool isLoop(AstNode node) =>
    node is ForStatement ||
    node is ForElement ||
    node is WhileStatement ||
    node is DoStatement;

/// Whether [node] is a `break` or `continue` that names a label.
bool isLabeledJump(AstNode node) => switch (node) {
  BreakStatement(:final label) ||
  ContinueStatement(:final label) => label != null,
  _ => false,
};

/// Whether [node] is the `if` of an `else if`.
bool isElseIf(AstNode node) => switch (node.parent) {
  IfStatement(:final elseStatement) =>
    node is IfStatement && node == elseStatement,
  IfElement(:final elseElement) => node is IfElement && node == elseElement,
  _ => false,
};

/// Whether [child] is one level deeper in the control flow than its [parent]:
/// a branch, the body of a loop or an arm of a switch. Conditions and headers
/// stay on the level of the construct, and so does an `else if`.
bool isBranch(AstNode parent, AstNode child) => switch (parent) {
  IfStatement(:final expression, :final caseClause) ||
  IfElement(
    :final expression,
    :final caseClause,
  ) => child != expression && child != caseClause && !isElseIf(child),
  ConditionalExpression(:final condition) => child != condition,
  SwitchStatement(:final expression) ||
  SwitchExpression(:final expression) => child != expression,
  ForStatement(:final body) ||
  WhileStatement(:final body) ||
  DoStatement(:final body) => child == body,
  ForElement(:final body) => child == body,
  _ => false,
};

/// [node] together with the parentheses around it.
AstNode withParentheses(AstNode node) {
  final parent = node.parent;
  return parent is ParenthesizedExpression ? withParentheses(parent) : node;
}

/// Whether [node] has an `@override` annotation.
bool hasOverrideAnnotation(AstNode node) =>
    node is AnnotatedNode &&
    node.metadata.any((annotation) => annotation.name.name == 'override');
