import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../pqt_config_access.dart';

/// Reports class-like declarations whose LCOM4 (Hitz & Montazeri 1995)
/// exceeds the configured limit (`class_cohesion.limit`, default 2).
///
/// LCOM4 semantics (PLAN §4, literal): the graph's nodes are the
/// declaration's OWN methods; two methods are connected when they access
/// the SAME instance field of the declaration. LCOM4 is the number of
/// connected components; a method accessing no instance field is an
/// isolated node. 1 = fully cohesive. The gate fires when the component
/// count exceeds the limit.
///
/// Methods are the declaration's declared methods -- getters, setters,
/// operators and statics included; constructors are not methods and are
/// excluded. Enum constants are not instance fields. Field initializers
/// and constructor bodies contribute nothing (they are not methods).
///
/// Field-access detection (analyzer 14.7.0 resolution facts, NOTES.md):
/// qualified member WRITES resolve to `null` and READS to a getter
/// element, so accesses are detected by NAME, guarded by the receiver's
/// static type:
///
/// * Bare identifiers count when they do not resolve to a local variable,
///   parameter or function (shadowing) and the name matches an own
///   instance field. A bare read/write of an instance field resolves to
///   its implicit getter/setter (a `PropertyAccessorElement` — an
///   `ExecutableElement`, but NOT excluded by the shadowing guard).
/// * `prefix.name` and `target.name` count when the receiver's static
///   type is the declaration itself; `super.name` never counts (inherited
///   fields belong to the superclass's cohesion).
/// * Static fields and enum constants never count (instance fields only).
///
/// A receiver typed as a supertype (dynamic dispatch) is not counted --
/// documented limitation. The walk covers method bodies and nested
/// functions (their accesses belong to the enclosing method). A nested
/// class-like declaration, should one ever appear, is measured on its own.
///
/// Report location: the class/enum/mixin/extension name token (anonymous
/// extensions: the whole node).
class ClassCohesionRule extends AnalysisRule {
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

  /// The project config providing the `class_cohesion` gate overrides;
  /// `null` falls back to the project's `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  ClassCohesionRule([
    /// The project config providing the `class_cohesion` gate overrides;
    /// `null` falls back to the project's `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_class_cohesion',
         description: 'LCOM4 connected components of methods per declaration.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('class_cohesion') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('class_cohesion')!;
    final visitor = _Visitor(this, limit);
    registry.addClassDeclaration(this, visitor);
    registry.addEnumDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
    registry.addExtensionDeclaration(this, visitor);
  }
}

/// Applies the class-cohesion gate to each visited class-like declaration.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance that reports the violation.
  final ClassCohesionRule rule;

  /// Maximum number of field-sharing method groups tolerated.
  final int limit;

  /// Binds the reporting [rule] and the [limit] to check against.
  _Visitor(
    /// The rule instance that reports the violation.
    this.rule,

    /// Maximum number of field-sharing method groups tolerated.
    this.limit,
  );

  /// Measures a class declaration's field-sharing cohesion against the
  /// gate.
  @override
  void visitClassDeclaration(
    /// The class declaration being visited.
    ClassDeclaration node,
  ) => _measure(node);

  /// Measures an enum declaration's field-sharing cohesion against the
  /// gate.
  @override
  void visitEnumDeclaration(
    /// The enum declaration being visited.
    EnumDeclaration node,
  ) => _measure(node);

  /// Measures a mixin declaration's field-sharing cohesion against the
  /// gate.
  @override
  void visitMixinDeclaration(
    /// The mixin declaration being visited.
    MixinDeclaration node,
  ) => _measure(node);

  /// Measures an extension declaration's field-sharing cohesion against
  /// the gate.
  @override
  void visitExtensionDeclaration(
    /// The extension declaration being visited.
    ExtensionDeclaration node,
  ) => _measure(node);

  /// Groups the declaration's methods by shared own-instance-field access
  /// and reports a violation when the resulting field-sharing groups
  /// exceed the gate.
  void _measure(
    /// The class-like declaration being measured.
    AnnotatedNode node,
  ) {
    final own = _ownElement(node);
    if (own == null) return;
    final methods = _methodsOf(node);
    if (methods.isEmpty) return;
    final ownFields = <String>{};
    for (final field in own.fields) {
      if (field.isStatic || field.isEnumConstant) continue;
      final name = field.name;
      if (name != null) ownFields.add(name);
    }
    // field name -> indices of the methods accessing it.
    final byField = <String, List<int>>{};
    for (var i = 0; i < methods.length; i++) {
      for (final name in _accessedFields(methods[i], own, ownFields)) {
        byField.putIfAbsent(name, () => <int>[]).add(i);
      }
    }
    final parent = List<int>.generate(
      methods.length,
      (
        /// The method index being seeded into the union-find array.
        int i,
      ) => i,
    );
    for (final indices in byField.values) {
      for (var k = 1; k < indices.length; k++) {
        _union(parent, indices[0], indices[k]);
      }
    }
    final components = <int>{
      for (var i = 0; i < parent.length; i++) _find(parent, i),
    }.length;
    if (components <= limit) return;
    final name = _nameToken(node);
    final label = _declarationLabel(node, own);
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [label, components, limit]);
    } else {
      // Anonymous extensions have no name token.
      rule.reportAtNode(node, arguments: [label, components, limit]);
    }
  }

  /// The names of the declaration's OWN instance fields accessed anywhere
  /// in [method]'s subtree (method bodies, nested functions, parameter
  /// default values).
  static Set<String> _accessedFields(
    /// The method whose subtree is scanned for field accesses.
    MethodDeclaration method,

    /// The declaration element whose instance fields are being measured.
    InstanceElement own,

    /// Names of the declaration's own instance fields eligible for
    /// counting.
    Set<String> ownFields,
  ) {
    final accessed = <String>{};

    /// Recursively collects own-field accesses in [node]'s subtree,
    /// skipping shadowed names and nested class-like declarations.
    void walk(
      /// The AST node whose subtree is being walked.
      AstNode node,
    ) {
      if (node is SimpleIdentifier) {
        final element = node.element;
        // Shadowed by a local/parameter or a function name: not a field
        // access. A bare read/write of an instance field resolves to its
        // implicit getter/setter -- a PropertyAccessorElement, which IS
        // an ExecutableElement, so accessors are explicitly let through
        // (red-team surface 6 found the exclusion; it turned every
        // bare-read-shared class into false positives).
        if (element is LocalVariableElement ||
            element is FormalParameterElement ||
            (element is ExecutableElement &&
                element is! PropertyAccessorElement)) {
          return;
        }
        if (ownFields.contains(node.name)) accessed.add(node.name);
      } else if (node is PrefixedIdentifier) {
        if (node.prefix.staticType?.element == own &&
            ownFields.contains(node.identifier.name)) {
          accessed.add(node.identifier.name);
        }
      } else if (node is PropertyAccess) {
        final target = node.realTarget;
        // `super.name` never counts: inherited fields belong to the
        // superclass's cohesion.
        if (target is! SuperExpression &&
            target.staticType?.element == own &&
            ownFields.contains(node.propertyName.name)) {
          accessed.add(node.propertyName.name);
        }
      }
      // A nested class-like declaration (should one ever appear) is
      // measured on its own — do not descend into it.
      if (node != method && _isClassLikeDeclaration(node)) return;
      for (final child in node.childEntities.whereType<AstNode>()) {
        walk(child);
      }
    }

    walk(method);
    return accessed;
  }

  /// Returns the root of [i]'s set in the union-find [parent] array,
  /// compressing the path traversed along the way.
  static int _find(
    /// The union-find parent array mapping each method index toward its
    /// set representative.
    List<int> parent,

    /// The method index whose set root is being found.
    int i,
  ) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  /// Merges the sets containing [a] and [b] in the union-find [parent] array.
  static void _union(
    /// The union-find parent array mapping each method index toward its
    /// set representative.
    List<int> parent,

    /// The method index of the first set to merge.
    int a,

    /// The method index of the second set to merge.
    int b,
  ) {
    final ra = _find(parent, a);
    final rb = _find(parent, b);
    if (ra != rb) parent[ra] = rb;
  }

  /// Returns the direct method members of [node], or an empty list
  /// when the node is not a class-like declaration.
  static List<MethodDeclaration> _methodsOf(
    /// The declaration whose methods are collected.
    AnnotatedNode node,
  ) => switch (node) {
    ClassDeclaration(:final body) =>
      body.members.whereType<MethodDeclaration>().toList(),
    EnumDeclaration(:final body) =>
      body.members.whereType<MethodDeclaration>().toList(),
    MixinDeclaration(:final body) =>
      body.members.whereType<MethodDeclaration>().toList(),
    ExtensionDeclaration(:final body) =>
      body.members.whereType<MethodDeclaration>().toList(),
    _ => const <MethodDeclaration>[],
  };

  /// Returns [node]'s own [InstanceElement], or `null` when the
  /// declaration resolves to no element or a non-instance one.
  static InstanceElement? _ownElement(
    /// The declaration whose element is being resolved.
    AnnotatedNode node,
  ) {
    final element = switch (node) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      ExtensionDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      _ => null,
    };
    return element is InstanceElement ? element : null;
  }

  /// Whether [node] is a class, enum, mixin, or extension declaration.
  static bool _isClassLikeDeclaration(
    /// The node being tested.
    AstNode node,
  ) =>
      node is ClassDeclaration ||
      node is EnumDeclaration ||
      node is MixinDeclaration ||
      node is ExtensionDeclaration;

  /// Returns [node]'s name token, or `null` when the declaration has
  /// no name (e.g. an anonymous extension).
  static Token? _nameToken(
    /// The class-like declaration whose name token is being looked up.
    AnnotatedNode node,
  ) => switch (node) {
    ClassDeclaration(:final namePart) => namePart.typeName,
    EnumDeclaration(:final namePart) => namePart.typeName,
    MixinDeclaration(:final name) => name,
    ExtensionDeclaration(:final name) => name,
    _ => null,
  };
}

/// The name shown for [node] in the diagnostic: the resolved element's
/// name when it has one, else the declaration's name token, else a
/// positional label — anonymous extensions have no name to show.
String _declarationLabel(
  /// The class-like declaration being named.
  AnnotatedNode node,

  /// The declaration's resolved element, or `null` when unresolved.
  Element? ownElement,
) {
  final elementName = ownElement?.name;
  if (elementName != null && elementName.isNotEmpty) return elementName;
  final name = _Visitor._nameToken(node);
  if (name != null && !name.isSynthetic) return name.lexeme;
  // Only an anonymous extension reaches here. `lineInfo` lives on the
  // enclosing compilation unit, so resolve it through the parent chain.
  final unit = node.thisOrAncestorOfType<CompilationUnit>();
  final line = unit?.lineInfo.getLocation(node.offset).lineNumber;
  return line == null ? 'extension' : 'extension at line $line';
}
