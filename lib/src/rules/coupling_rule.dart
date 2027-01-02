import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/platform_types.dart';
import 'class_gate.dart';

/// Reports class-like declarations coupled to more distinct other
/// class-like elements than the configured limit (`coupling.limit`,
/// default 10).
///
/// What the Dart SDK or Flutter provides does not count: it is there for every
/// class, and says how much is on the screen or which platform is behind it,
/// not how much of the project the class depends on. A sealed type counts once
/// together with its cases: Dart asks for all of them wherever the type is
/// taken apart.
class CouplingRule extends PqtClassRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_coupling',
    '{0} is coupled to {1} distinct other class-like elements, '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Reduce the number of distinct types the declaration depends on.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule.
  CouplingRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'coupling',
         code,
         description: 'Distinct coupled class-like elements per declaration.',
         config: config,
         check: _checkCoupling,
       );
}

/// Counts distinct coupled class-like elements in [node] and reports when over.
void _checkCoupling(
  /// Active gate state.
  ClassGate gate,

  /// Class-like declaration being measured.
  AnnotatedNode node,
) {
  final ownElement = classLikeElement(node);
  final references = <Element>{};
  _collectCoupled(node, node, ownElement, references);
  reportClassWhenOver(gate, node, ownElement, references.length);
}

/// Walks [node]'s subtree adding distinct coupled class-like elements.
void _collectCoupled(
  /// Current AST node.
  AstNode node,

  /// Root declaration node.
  AstNode start,

  /// The declaration's own element, excluded from the count.
  Element? ownElement,

  /// Accumulator of distinct coupled elements.
  Set<Element> references,
) {
  if (node is NamedType) {
    _addCoupled(node.element, ownElement, references);
  } else if (node is InstanceCreationExpression) {
    _addCoupled(node.staticType?.element, ownElement, references);
  } else if (node is DotShorthandInvocation) {
    _addCoupled(
      node.memberName.element?.enclosingElement,
      ownElement,
      references,
    );
  } else if (node is DotShorthandConstructorInvocation) {
    _addCoupled(
      node.constructorName.element?.enclosingElement,
      ownElement,
      references,
    );
  }
  if (node != start && isClassLikeDeclaration(node)) return;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _collectCoupled(child, start, ownElement, references);
  }
}

/// Adds [element] to [refs] when it is class-like, not [ownElement] and not
/// part of the Dart SDK or Flutter.
void _addCoupled(
  /// Candidate element.
  Element? element,

  /// Own declaration element.
  Element? ownElement,

  /// Accumulator set.
  Set<Element> refs,
) {
  if (element == null || !_isClassLikeElement(element)) return;
  if (isPlatformElement(element)) return;
  final counted = _sealedRootOf(element);
  if (element != ownElement && counted != ownElement) refs.add(counted);
}

/// The topmost sealed supertype of [element], or [element] itself when it is
/// no case of a sealed type.
Element _sealedRootOf(
  /// Candidate element.
  Element element,
) {
  if (element is! InterfaceElement) return element;
  for (final type in element.allSupertypes) {
    final parent = type.element;
    if (parent is ClassElement && parent.isSealed) return _sealedRootOf(parent);
  }
  return element;
}

/// Whether [element] is a class, enum, mixin, extension, or extension type.
bool _isClassLikeElement(
  /// Candidate element.
  Element element,
) =>
    element is ClassElement ||
    element is EnumElement ||
    element is MixinElement ||
    element is ExtensionElement ||
    element is ExtensionTypeElement;
