import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'class_gate.dart';

/// Reports class-like declarations coupled to more distinct other
/// class-like elements than the configured limit (`coupling.limit`,
/// default 10).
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

/// Adds [element] to [refs] when it is non-core class-like and not [ownElement].
void _addCoupled(
  /// Candidate element.
  Element? element,

  /// Own declaration element.
  Element? ownElement,

  /// Accumulator set.
  Set<Element> refs,
) {
  if (element == null || element == ownElement) return;
  if (_isCoreElement(element)) return;
  if (_isClassLikeElement(element)) refs.add(element);
}

/// Whether `dart:core` provides [element], by declaring or re-exporting it.
///
/// `Future` and `Stream` are declared in `dart:async`, but every file gets
/// them from `dart:core`, so they are no more of a dependency than `List`.
bool _isCoreElement(
  /// Candidate element.
  Element element,
) {
  final name = element.name;
  final core = element.library?.typeProvider.objectElement.library;
  if (name == null || core == null) return false;
  return core.exportNamespace.get2(name) == element;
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
