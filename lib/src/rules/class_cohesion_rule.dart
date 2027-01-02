import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'class_gate.dart';
import 'function_gate.dart';

/// Reports class-like declarations whose LCOM4 (Hitz & Montazeri 1995)
/// exceeds the configured limit (`class_cohesion.limit`, default 2).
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

  /// Creates the rule.
  ClassCohesionRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'class_cohesion',
         code,
         description: 'LCOM4 connected components of methods per declaration.',
         config: config,
         check: _checkCohesion,
       );
}

/// Measures LCOM4 for [node] and reports when it exceeds the gate limit.
void _checkCohesion(
  /// Active gate state.
  ClassGate gate,

  /// Class-like declaration being measured.
  AnnotatedNode node,
) {
  final own = classLikeElement(node);
  if (own is! InstanceElement) return;
  final methods = _methodsOf(node);
  if (methods.isEmpty) return;
  final ownFields = _ownInstanceFields(own);
  if (ownFields.isEmpty) return;
  final alone = _countComponents(methods, const [], own, ownFields);
  if (alone <= gate.limit) return;
  final helpers = _extensionMethodsOn(own, gate.context);
  final components = _countComponents(methods, helpers, own, ownFields);
  reportClassWhenOver(gate, node, own, components);
}

/// Collects the methods of the extensions on [own] in its library. They work
/// on the same private fields and may join methods that look unrelated.
List<MethodDeclaration> _extensionMethodsOn(
  /// The extended declaration's element.
  InstanceElement own,

  /// Gives access to all units of the library.
  RuleContext context,
) => [
  for (final unit in context.allUnits)
    for (final declaration in unit.unit.declarations)
      if (declaration is ExtensionDeclaration &&
          declaration.onClause?.extendedType.type?.element == own)
        ..._methodsOf(declaration),
];

/// Collects the names of [own]'s real (non-static, non-enum-constant,
/// non-getter/setter) instance fields.
Set<String> _ownInstanceFields(
  /// Declaration element whose fields are scanned.
  InstanceElement own,
) {
  final fields = <String>{};
  for (final field in own.fields) {
    if (field.isStatic ||
        field.isEnumConstant ||
        field.isOriginGetterSetter ||
        field.isOriginEnumValues) {
      continue;
    }
    final name = field.name;
    if (name != null) fields.add(name);
  }
  return fields;
}

/// Counts connected components (true LCOM4) of [methods] joined by shared
/// [ownFields] accesses OR direct method/getter/setter calls within [own].
///
/// Members without a body (`external`, abstract) cannot touch a field, so a
/// component made only of them says nothing about cohesion and is not
/// counted. They still connect the methods that call them, and so do
/// [helpers]. An `@override` that touches nothing of the declaration is not
/// counted either: it answers a question that the supertype asks. The getter
/// and setter of a single field are a property, which is data like a public
/// field, and no responsibility of its own.
int _countComponents(
  /// Instance methods of the declaration.
  List<MethodDeclaration> members,

  /// Methods from outside that connect members, but are none themselves.
  List<MethodDeclaration> helpers,

  /// The owning declaration element.
  InstanceElement own,

  /// Names of eligible own instance fields.
  Set<String> ownFields,
) {
  final methods = [...members, ...helpers];
  final parent = List<int>.generate(
    methods.length,
    (
      /// Method index seeding the union-find array.
      int i,
    ) => i,
  );
  final touching = _linkByFields(methods, own, ownFields, parent);
  _linkByCalls(methods, parent);
  final components = <int, List<int>>{};
  for (var i = 0; i < methods.length; i++) {
    components.putIfAbsent(_find(parent, i), () => []).add(i);
  }
  return components.values.where((
    /// Indices of connected methods.
    List<int> component,
  ) {
    if (_isProperty(component, methods, touching)) return false;
    final isLinked =
        component.length > 1 || touching.containsKey(component.single);
    return component.any(
      (
        /// Index of a method in the component.
        int i,
      ) => i < members.length && _showsCohesion(methods[i], isLinked: isLinked),
    );
  }).length;
}

/// Whether [component] is nothing but the getter and setter of one field.
bool _isProperty(
  /// Indices of connected methods.
  List<int> component,

  /// All methods.
  List<MethodDeclaration> methods,

  /// The fields that each method touches.
  Map<int, Set<String>> touching,
) {
  final fields = <String>{for (final i in component) ...?touching[i]};
  return fields.length == 1 &&
      component.every(
        (
          /// Index of a method in the component.
          int i,
        ) => methods[i].isGetter || methods[i].isSetter,
      );
}

/// Unions the [methods] that access the same field, and returns the fields by
/// the index of each method that accesses any.
Map<int, Set<String>> _linkByFields(
  /// Methods to connect.
  List<MethodDeclaration> methods,

  /// The owning declaration element.
  InstanceElement own,

  /// Names of eligible own instance fields.
  Set<String> ownFields,

  /// Union-find parent array.
  List<int> parent,
) {
  final firstWith = <String, int>{};
  final touching = <int, Set<String>>{};
  for (var i = 0; i < methods.length; i++) {
    final fields = _accessedFields(methods[i], own, ownFields);
    if (fields.isNotEmpty) touching[i] = fields;
    for (final name in fields) {
      _union(parent, firstWith.putIfAbsent(name, () => i), i);
    }
  }
  return touching;
}

/// Unions the [methods] that call each other.
void _linkByCalls(
  /// Methods to connect.
  List<MethodDeclaration> methods,

  /// Union-find parent array.
  List<int> parent,
) {
  final memberIndex = <ExecutableElement, int>{};
  for (var i = 0; i < methods.length; i++) {
    final element = methods[i].declaredFragment?.element;
    if (element != null) memberIndex[element] = i;
  }
  for (var i = 0; i < methods.length; i++) {
    _linkMethodCalls(methods[i], i, memberIndex, parent);
  }
}

/// Whether a component that [member] is in counts: the member has a body, and
/// is not just an answer to the supertype.
bool _showsCohesion(
  /// Instance method of the declaration.
  MethodDeclaration member, {

  /// Whether it touches a field or is connected to another member.
  required bool isLinked,
}) =>
    member.body is! EmptyFunctionBody &&
    (isLinked || !hasOverrideAnnotation(member));

/// Unions [callerIndex] with every own instance member invoked in [method].
void _linkMethodCalls(
  /// Method whose subtree is scanned for intra-class calls.
  MethodDeclaration method,

  /// Index of [method] in the union-find array.
  int callerIndex,

  /// Lookup from own [ExecutableElement] (methods/getters/setters) to index.
  Map<ExecutableElement, int> memberIndex,

  /// Union-find parent array.
  List<int> parent,
) {
  /// Walks [node] uniting [callerIndex] with any called own member.
  void walk(
    /// Current AST node being inspected.
    AstNode node,
  ) {
    _linkNodeCall(node, callerIndex, memberIndex, parent);
    if (node != method && isClassLikeDeclaration(node)) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      walk(child);
    }
  }

  walk(method);
}

/// Unions [callerIndex] with [node]'s targets that are own instance members.
///
/// The name on the left of an assignment resolves to no element of its own;
/// the setter it calls is on the enclosing assignment or increment.
void _linkNodeCall(
  /// Candidate AST node (method invocation, getter/tear-off identifier, or
  /// assignment).
  AstNode node,

  /// Index of the calling method.
  int callerIndex,

  /// Lookup from own [ExecutableElement] to union-find index.
  Map<ExecutableElement, int> memberIndex,

  /// Union-find parent array.
  List<int> parent,
) {
  final target = switch (node) {
    MethodInvocation() => node.methodName.element,
    SimpleIdentifier() => node.element,
    CompoundAssignmentExpression() => node.writeElement,
    _ => null,
  };
  if (target is! ExecutableElement) return;
  final calleeIndex = memberIndex[target];
  if (calleeIndex != null) _union(parent, callerIndex, calleeIndex);
}

/// Collects names of [own]'s instance fields accessed inside [method].
Set<String> _accessedFields(
  /// Method whose subtree is scanned.
  MethodDeclaration method,

  /// Owning declaration element.
  InstanceElement own,

  /// Eligible own instance field names.
  Set<String> ownFields,
) {
  final accessed = <String>{};
  _walkFieldAccesses(method, method, own, ownFields, accessed);
  return accessed;
}

/// Walks [node] collecting own-field accesses into [accessed].
void _walkFieldAccesses(
  /// Current AST node.
  AstNode node,

  /// Root method node.
  MethodDeclaration method,

  /// Owning declaration element.
  InstanceElement own,

  /// Eligible own instance field names.
  Set<String> ownFields,

  /// Accumulator for matched field names.
  Set<String> accessed,
) {
  _recordFieldAccess(node, own, ownFields, accessed);
  if (node != method && isClassLikeDeclaration(node)) return;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _walkFieldAccesses(child, method, own, ownFields, accessed);
  }
}

/// Records an own-field access if [node] represents one.
void _recordFieldAccess(
  /// Candidate AST node.
  AstNode node,

  /// Owning declaration element.
  InstanceElement own,

  /// Eligible own instance field names.
  Set<String> ownFields,

  /// Accumulator for matched field names.
  Set<String> accessed,
) {
  if (node is SimpleIdentifier) {
    _recordSimpleIdentifier(node, own, ownFields, accessed);
  } else if (node is PrefixedIdentifier) {
    if (node.prefix.staticType?.element == own &&
        ownFields.contains(node.identifier.name)) {
      accessed.add(node.identifier.name);
    }
  } else if (node is PropertyAccess) {
    final target = node.realTarget;
    if (target is! SuperExpression &&
        target.staticType?.element == own &&
        ownFields.contains(node.propertyName.name)) {
      accessed.add(node.propertyName.name);
    }
  }
}

/// Records a bare [SimpleIdentifier] access when it refers to an own field.
void _recordSimpleIdentifier(
  /// Candidate identifier.
  SimpleIdentifier node,

  /// Owning declaration element.
  InstanceElement own,

  /// Eligible own instance field names.
  Set<String> ownFields,

  /// Accumulator for matched field names.
  Set<String> accessed,
) {
  final element = node.element;
  if (element == null) {
    if (ownFields.contains(node.name)) accessed.add(node.name);
    return;
  }
  if (_isShadowingElement(element)) return;
  final target = element is PropertyAccessorElement
      ? element.variable
      : element;
  if (target is FieldElement &&
      !target.isStatic &&
      target.enclosingElement == own) {
    final name = target.name;
    if (name != null && ownFields.contains(name)) accessed.add(name);
  }
}

/// Whether [element] shadows an instance field name.
bool _isShadowingElement(
  /// Resolved identifier element.
  Element element,
) =>
    element is LocalVariableElement ||
    element is FormalParameterElement ||
    (element is ExecutableElement && element is! PropertyAccessorElement);

/// Returns the root of [i]'s set in the union-find [parent] array.
int _find(
  /// Union-find parent array.
  List<int> parent,

  /// Index whose root is sought.
  int i,
) {
  while (parent[i] != i) {
    parent[i] = parent[parent[i]];
    i = parent[i];
  }
  return i;
}

/// Merges the sets containing [a] and [b] in [parent].
void _union(
  /// Union-find parent array.
  List<int> parent,

  /// First set member.
  int a,

  /// Second set member.
  int b,
) {
  final ra = _find(parent, a);
  final rb = _find(parent, b);
  if (ra != rb) parent[ra] = rb;
}

/// Returns the direct instance method members of [node].
List<MethodDeclaration> _methodsOf(
  /// Declaration whose methods are collected.
  AnnotatedNode node,
) {
  final members = switch (node) {
    ClassDeclaration(:final body) => body.members,
    EnumDeclaration(:final body) => body.members,
    MixinDeclaration(:final body) => body.members,
    ExtensionDeclaration(:final body) => body.members,
    ExtensionTypeDeclaration(:final body) => body.members,
    _ => const <ClassMember>[],
  };
  return _instanceMethods(members);
}

/// Filters [members] to non-static [MethodDeclaration]s.
List<MethodDeclaration> _instanceMethods(
  /// Class body members to filter.
  Iterable<ClassMember> members,
) => members
    .whereType<MethodDeclaration>()
    .where(
      (
        /// Candidate method declaration.
        MethodDeclaration method,
      ) => !method.isStatic,
    )
    .toList();
