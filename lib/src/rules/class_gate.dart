import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';

import '../support/rule_scaffold.dart';

/// Measurement callback for one class-like gate.
typedef ClassGateCheck = void Function(ClassGate gate, AnnotatedNode node);

/// Shared state for one class-like gate analysis run.
typedef ClassGate = ({PqtClassRule rule, int limit, RuleContext context});

/// Base for gates measured per class-like declaration.
class PqtClassRule extends PqtLimitGateRule {
  /// The concrete measurement callback.
  final ClassGateCheck check;

  /// Binds this rule to [gate], its diagnostic identity, and [check].
  PqtClassRule(
    super.gate,
    super.code, {
    required super.description,
    super.config,

    /// The concrete measurement callback.
    required this.check,
  });

  @override
  void registerNodeProcessors(
    /// The analyzer visitor registry.
    RuleVisitorRegistry registry,

    /// The analysis context.
    RuleContext context,
  ) {
    final limit = openGateLimit(context);
    if (limit == null) return;
    final state = (rule: this, limit: limit, context: context);
    registry.addCompilationUnit(
      this,
      PqtUnitCallbackVisitor(
        (
          /// The visited compilation unit.
          CompilationUnit unit,
        ) => walkAstNodes(unit, (
          /// Current AST node.
          AstNode node,
        ) {
          if (isClassLikeDeclaration(node) && node is AnnotatedNode) {
            check(state, node);
          }
        }),
      ),
    );
  }
}

/// Reports a class-like metric at its name token, or the whole node for
/// anonymous extensions, when [value] exceeds `gate.limit`.
void reportClassWhenOver(
  /// The active gate state.
  ClassGate gate,

  /// The measured declaration.
  AnnotatedNode node,

  /// The declaration's resolved element, when available.
  Element? element,

  /// The measured integer value.
  int value,
) {
  if (value <= gate.limit) return;
  final token = classNameToken(node);
  final label = classLikeLabel(node, element);
  final arguments = <Object>[label, value, gate.limit];
  if (token != null && !token.isSynthetic) {
    gate.rule.reportAtToken(token, arguments: arguments);
  } else {
    gate.rule.reportAtNode(node, arguments: arguments);
  }
}

/// Whether [node] is a class, enum, mixin, extension, or extension type.
bool isClassLikeDeclaration(
  /// The node to classify.
  AstNode node,
) =>
    node is ClassDeclaration ||
    node is EnumDeclaration ||
    node is MixinDeclaration ||
    node is ExtensionDeclaration ||
    node is ExtensionTypeDeclaration;

/// The resolved element declared by a class-like [node], if any.
Element? classLikeElement(
  /// The declaration to resolve.
  AnnotatedNode node,
) => switch (node) {
  ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
  EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
  MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
  ExtensionDeclaration(:final declaredFragment) => declaredFragment?.element,
  ExtensionTypeDeclaration(:final declaredFragment) =>
    declaredFragment?.element,
  _ => null,
};

/// The name token of a class-like [node], when it has one.
Token? classNameToken(
  /// The declaration to inspect.
  AnnotatedNode node,
) => switch (node) {
  ClassDeclaration(:final namePart) => namePart.typeName,
  EnumDeclaration(:final namePart) => namePart.typeName,
  MixinDeclaration(:final name) => name,
  ExtensionDeclaration(:final name) => name,
  ExtensionTypeDeclaration(:final namePart) => namePart.typeName,
  _ => null,
};

/// The display label for a class-like [node] and optional resolved [element].
String classLikeLabel(
  /// The declaration being labeled.
  AnnotatedNode node,

  /// Its resolved element, when available.
  Element? element,
) {
  final elementName = element?.name;
  if (elementName != null && elementName.isNotEmpty) return elementName;
  final token = classNameToken(node);
  if (token != null && !token.isSynthetic) return token.lexeme;
  final unit = node.thisOrAncestorOfType<CompilationUnit>();
  final line = unit?.lineInfo.getLocation(node.offset).lineNumber;
  return line == null ? 'extension' : 'extension at line $line';
}
