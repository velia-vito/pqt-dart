import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'class_gate.dart';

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
  final components = _countComponents(methods, own, ownFields);
  reportClassWhenOver(gate, node, own, components);
}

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
/// counted. They still connect the methods that call them.
int _countComponents(
  /// Instance methods of the declaration.
  List<MethodDeclaration> methods,

  /// The owning declaration element.
  InstanceElement own,

  /// Names of eligible own instance fields.
  Set<String> ownFields,
) {
  final byField = <String, List<int>>{};
  final memberIndex = <ExecutableElement, int>{};
  for (var i = 0; i < methods.length; i++) {
    final el = methods[i].declaredFragment?.element;
    if (el != null) memberIndex[el] = i;
    for (final name in _accessedFields(methods[i], own, ownFields)) {
      byField.putIfAbsent(name, () => <int>[]).add(i);
    }
  }
  final parent = List<int>.generate(
    methods.length,
    (
      /// Method index seeding the union-find array.
      int i,
    ) => i,
  );
  for (final indices in byField.values) {
    for (var k = 1; k < indices.length; k++) {
      _union(parent, indices[0], indices[k]);
    }
  }
  for (var i = 0; i < methods.length; i++) {
    _linkMethodCalls(methods[i], i, memberIndex, parent);
  }
  return <int>{
    for (var i = 0; i < parent.length; i++)
      if (methods[i].body is! EmptyFunctionBody) _find(parent, i),
  }.length;
}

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
