import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';

/// Measures one class-like declaration and reports it if it is over the limit.
typedef ClassCheck = void Function(Gate gate, AnnotatedNode node);

/// Base of the gates that measure every class, enum, mixin, extension and
/// extension type.
class PqtClassRule extends PqtGateRule {
  /// Creates a rule that calls [check] for each declaration.
  PqtClassRule(
    super.gate,
    super.code, {
    required super.description,
    required ClassCheck check,
    super.config,
  }) : super(
         check: (gate, unit) => unit.walk((node) {
           if (isClassLikeDeclaration(node)) check(gate, node as AnnotatedNode);
         }),
       );
}

/// Reports [node] when [value] is over the limit.
void reportClassWhenOver(Gate gate, AnnotatedNode node, int value) {
  if (value <= gate.limit) return;
  reportAtName(gate, node, classNameToken(node), [
    _labelOf(node),
    value,
    gate.limit,
  ]);
}

/// Whether [node] declares a class, enum, mixin, extension or extension type.
bool isClassLikeDeclaration(AstNode node) =>
    node is ClassDeclaration ||
    node is EnumDeclaration ||
    node is MixinDeclaration ||
    node is ExtensionDeclaration ||
    node is ExtensionTypeDeclaration;

/// The element that the class-like [node] declares.
InstanceElement? classLikeElement(AstNode node) {
  final element = node is Declaration ? node.declaredFragment?.element : null;
  return element is InstanceElement ? element : null;
}

/// The name of the class-like [node], if it has one.
Token? classNameToken(AstNode node) => switch (node) {
  ClassDeclaration(:final namePart) ||
  EnumDeclaration(:final namePart) ||
  ExtensionTypeDeclaration(:final namePart) => namePart.typeName,
  MixinDeclaration(:final name) => name,
  ExtensionDeclaration(:final name) => name,
  _ => null,
};

/// The name of [node] for messages, or the line of an unnamed extension.
String _labelOf(
  /// A class-like declaration.
  AnnotatedNode node,
) {
  final name = classNameToken(node);
  if (name != null && !name.isSynthetic) return name.lexeme;
  final unit = node.thisOrAncestorOfType<CompilationUnit>();
  final line = unit?.lineInfo.getLocation(node.offset).lineNumber;
  return line == null ? 'extension' : 'extension at line $line';
}

/// Calls [visit] for [node] and all below it, but not inside of another
/// class-like declaration.
void walkClass(AnnotatedNode node, void Function(AstNode node) visit) =>
    node.walk(
      visit,
      isEdge: (inner) => inner != node && isClassLikeDeclaration(inner),
    );
