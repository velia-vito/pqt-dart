import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/platform_types.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';

/// Reports class-like declarations that depend on more others than the limit
/// (`coupling`, default 10).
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

  /// Creates the rule. Without [config], the settings of the package apply.
  CouplingRule([PqtConfig? config])
    : super(
        'coupling',
        code,
        description: 'Distinct coupled class-like elements per declaration.',
        config: config,
        check: _checkCoupling,
      );
}

/// Reports [node] when it depends on too many others.
void _checkCoupling(
  /// The open gate.
  Gate gate,

  /// The declaration to measure.
  AnnotatedNode node,
) {
  final own = classLikeElement(node);
  final others = <Element>{};
  walkClass(node, (inner) {
    final used = switch (inner) {
      NamedType(:final element) => element,
      InstanceCreationExpression(:final staticType) => staticType?.element,
      DotShorthandInvocation(:final memberName) =>
        memberName.element?.enclosingElement,
      DotShorthandConstructorInvocation(:final constructorName) =>
        constructorName.element?.enclosingElement,
      _ => null,
    };
    if (used is! InstanceElement || isPlatformElement(used)) return;
    final counted = _sealedRootOf(used);
    if (used != own && counted != own) others.add(counted);
  });
  reportClassWhenOver(gate, node, others.length);
}

/// The topmost sealed supertype of [element], or [element] itself when it is
/// no case of a sealed type.
InstanceElement _sealedRootOf(
  /// A class-like element.
  InstanceElement element,
) {
  if (element is! InterfaceElement) return element;
  for (final type in element.allSupertypes) {
    final parent = type.element;
    if (parent is ClassElement && parent.isSealed) return _sealedRootOf(parent);
  }
  return element;
}
