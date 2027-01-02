import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';

/// Reports class-like declarations whose methods fall into more unrelated
/// groups than the limit (`class_cohesion`, default 2): LCOM4 of Hitz and
/// Montazeri. Methods are related when they use the same field of the class or
/// one uses the other, and so is everything that is related to both.
class ClassCohesionRule extends PqtClassRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_class_cohesion',
    '{0}: methods form {1} connected components (LCOM4), '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Group methods that share instance fields, or split the '
        'declaration into smaller ones.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  ClassCohesionRule([PqtConfig? config])
    : super(
        'class_cohesion',
        code,
        description: 'LCOM4 connected components of methods per declaration.',
        config: config,
        check: _checkCohesion,
      );
}

/// Related methods, with the names of the fields and the elements of the
/// methods that they use.
typedef _Group = ({List<MethodDeclaration> methods, Set<Object> uses});

/// Reports [node] when its methods form too many groups. A declaration without
/// fields has nothing that they could share, and is left out.
void _checkCohesion(
  /// The open gate.
  Gate gate,

  /// The declaration to measure.
  AnnotatedNode node,
) {
  final own = classLikeElement(node);
  if (own == null) return;
  final fields = {
    for (final field in own.fields)
      if (!field.isStatic &&
          !field.isEnumConstant &&
          !field.isOriginGetterSetter &&
          !field.isOriginEnumValues)
        ?field.name,
  };
  if (fields.isEmpty) return;
  final members = _methodsOf(node);

  /// Counts the groups, with methods from outside that may relate the members.
  int count(
    /// Methods from outside that may relate the members.
    Iterable<MethodDeclaration> helpers,
  ) => _group(
    [...members, ...helpers],
    own,
    fields,
  ).where((group) => _isCounted(group, members)).length;
  if (count(const []) <= gate.limit) return;
  final helpers = _extensionMethodsOn(own, gate.context);
  reportClassWhenOver(gate, node, count(helpers));
}

/// The methods, getters, setters and operators of [node] that are not static.
List<MethodDeclaration> _methodsOf(
  /// A class-like declaration.
  AnnotatedNode node,
) => [
  for (final body in node.childNodes)
    if (body is ClassBody || body is EnumBody)
      for (final member in body.childNodes)
        if (member is MethodDeclaration && !member.isStatic) member,
];

/// The methods of the extensions on [own] in its library. They work on the same
/// private fields and may relate methods that look unrelated.
Iterable<MethodDeclaration> _extensionMethodsOn(
  /// The extended element.
  InstanceElement own,

  /// Gives access to all files of the library.
  RuleContext context,
) => context.allUnits
    .expand((unit) => unit.unit.declarations)
    .whereType<ExtensionDeclaration>()
    .where((it) => it.onClause?.extendedType.type?.element == own)
    .expand(_methodsOf);

/// Puts related [methods] together.
List<_Group> _group(
  /// All methods to look at.
  List<MethodDeclaration> methods,

  /// The element that they belong to.
  InstanceElement own,

  /// Names of its fields.
  Set<String> fields,
) {
  final known = {for (final it in methods) ?it.declaredFragment?.element};
  final groups = <_Group>[];
  for (final method in methods) {
    final uses = {
      ?method.declaredFragment?.element,
      for (final (name, element) in _namesIn(method)) ...[
        if (known.contains(element)) ?element,
        if (fields.contains(name) && _isIn(own, element)) name,
      ],
    };
    final related = groups.where((it) => it.uses.any(uses.contains)).toList();
    related.forEach(groups.remove);
    groups.add((
      methods: [...related.expand((it) => it.methods), method],
      uses: uses.union({...related.expand((it) => it.uses)}),
    ));
  }
  return groups;
}

/// The names in [method], with the elements that they stand for. The name on
/// the left of an assignment has none; what it writes comes with the assignment.
Iterable<(String, Element?)> _namesIn(
  /// The method to search.
  MethodDeclaration method,
) => method
    .nodesWhere(
      (node) =>
          node is SimpleIdentifier || node is CompoundAssignmentExpression,
    )
    .map(
      (node) => switch (node) {
        SimpleIdentifier(:final name, :final element) => (name, element),
        CompoundAssignmentExpression(:final writeElement) => ('', writeElement),
        _ => ('', null),
      },
    );

/// Whether [element], found under the name of a field of [own], is that field.
/// If it is not known, it is taken for it.
bool _isIn(
  /// The class with the field.
  InstanceElement own,

  /// What the name stands for.
  Element? element,
) {
  final field = element is PropertyAccessorElement ? element.variable : element;
  return field == null ||
      field is FieldElement && field.enclosingElement == own;
}

/// Whether [group] says something about the cohesion of its class. It does not
/// if none of the [members] in it has a body, if it is a single `@override`
/// that touches nothing and only answers a question of the supertype, or if it
/// is the getter and setter of one field, which are data like a public field.
bool _isCounted(
  /// Related methods.
  _Group group,

  /// The methods of the class itself.
  List<MethodDeclaration> members,
) {
  final (:methods, :uses) = group;
  final fields = uses.whereType<String>().length;
  if (fields == 1 && methods.every((it) => it.isGetter || it.isSetter)) {
    return false;
  }
  final isLinked = methods.length > 1 || fields > 0;
  return methods.any(
    (method) =>
        members.contains(method) &&
        method.body is! EmptyFunctionBody &&
        (isLinked || !hasOverrideAnnotation(method)),
  );
}
