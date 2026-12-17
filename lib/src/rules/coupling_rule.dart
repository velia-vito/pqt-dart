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

/// Reports class-like declarations coupled to more distinct other
/// class-like elements than the configured limit (`coupling.limit`,
/// default 10).
///
/// Semantics (PLAN §2, literal): for each class, enum, mixin and
/// extension declaration, the rule counts the DISTINCT *other*
/// class-like elements the declaration references, via resolved
/// elements:
///
/// * Every `NamedType` in the declaration's subtree resolves through
///   [NamedType.element]. Elements declared in `dart:core` (`int`,
///   `String`, `Object`, `bool`, `num`, `double`, `List`, `Map`,
///   `Set`, `Iterable`, ...) are EXCLUDED: the exclusion set is exactly
///   the class-like elements whose declaring library is `dart:core`
///   (`LibraryElement.isDartCore`), so the gate counts the types a
///   declaration reaches OUTSIDE the core library, not every nominal
///   type it touches.
/// * Every instance creation (`Foo()`) resolves through its static
///   type's element.
/// * References to the declaration's own element never count. `void`
///   and type parameters do not resolve to class-like elements.
/// * The subtree includes member bodies and nested functions (their
///   references belong to the enclosing declaration). An extension's
///   `on` clause type counts like any other type reference. A nested
///   class-like declaration, should one ever appear, is measured on
///   its own.
///
/// * Dot shorthands (stable since Dart 3.10) resolve to the invoked
///   member or constructor element (probe evidence: `memberName.element`
///   is the MethodElement, `constructorName.element` the
///   ConstructorElement). The reference counts toward that element's
///   ENCLOSING class-like declaration — the class the member belongs
///   to. Non-call shorthand access (`DotShorthandNameExpression`) is
///   out of scope.
/// * Extension type declarations are measured like the other
///   class-like declarations; the report name token is the
///   `namePart.typeName` token.
///
/// Written-out static-method targets (`Foo.bar()`) remain out of scope:
/// only the shorthand form resolves the member element.
class CouplingRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_coupling',
    '{0} is coupled to {1} distinct other class-like elements, '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Reduce the number of distinct types the declaration depends on.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Project configuration override; `null` reads `pqt_dart.yaml`
  /// at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CouplingRule([
    /// Pre-resolved project configuration; `null` falls back to
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_coupling',
         description: 'Distinct coupled class-like elements per declaration.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('coupling') || !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('coupling')!;
    final visitor = _Visitor(this, limit);
    registry.addClassDeclaration(this, visitor);
    registry.addEnumDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
    registry.addExtensionDeclaration(this, visitor);
    registry.addExtensionTypeDeclaration(this, visitor);
  }
}

/// Visitor that measures the coupling of each registered class-like
/// declaration and reports those exceeding [limit].
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports violations.
  final CouplingRule rule;

  /// Maximum distinct coupled elements allowed per declaration.
  final int limit;

  /// Binds the reporting [rule] and the distinct-element [limit].
  _Visitor(
    /// The rule that reports violations.
    this.rule,

    /// Maximum distinct coupled elements allowed per declaration.
    this.limit,
  );

  /// Measures [node] as a class declaration.
  @override
  void visitClassDeclaration(
    /// The class declaration node being measured.
    ClassDeclaration node,
  ) => _measure(node);

  /// Measures [node] as an enum declaration.
  @override
  void visitEnumDeclaration(
    /// The enum declaration node being measured.
    EnumDeclaration node,
  ) => _measure(node);

  /// Measures [node] as a mixin declaration.
  @override
  void visitMixinDeclaration(
    /// The mixin declaration node being measured.
    MixinDeclaration node,
  ) => _measure(node);

  /// Measures [node] as an extension declaration.
  @override
  void visitExtensionDeclaration(
    /// The extension declaration node being measured.
    ExtensionDeclaration node,
  ) => _measure(node);

  /// Measures [node] as an extension type declaration.
  @override
  void visitExtensionTypeDeclaration(
    /// The extension type declaration node being measured.
    ExtensionTypeDeclaration node,
  ) => _measure(node);

  /// Counts distinct coupled elements in [node] and reports when the
  /// count exceeds [limit].
  void _measure(
    /// The class declaration whose coupling is counted.
    AnnotatedNode node,
  ) {
    final ownElement = _ownElement(node);
    final references = <Element>{};
    _collect(node, node, ownElement, references);
    if (references.length <= limit) return;
    final name = _nameToken(node);
    final label = _declarationLabel(node, ownElement);
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [label, references.length, limit]);
    } else {
      // Anonymous extensions have no name token.
      rule.reportAtNode(node, arguments: [label, references.length, limit]);
    }
  }

  /// Walks [node]'s subtree from [start], adding distinct class-like
  /// references (excluding [ownElement]) to [references].
  void _collect(
    /// Current subtree node being visited.
    AstNode node,

    /// Root node the walk started from.
    AstNode start,

    /// The declaration's own element, excluded from the count.
    Element? ownElement,

    /// Accumulator of distinct coupled class-like elements.
    Set<Element> references,
  ) {
    if (node is NamedType) {
      _add(node.element, ownElement, references);
    } else if (node is InstanceCreationExpression) {
      _add(node.staticType?.element, ownElement, references);
    } else if (node is DotShorthandInvocation ||
        node is DotShorthandConstructorInvocation) {
      // Dot shorthands resolve to the invoked member or constructor
      // element (probe evidence: MethodElement / ConstructorElement,
      // owned by the declaring class); the reference counts toward
      // that owner, which `_add` classifies and filters as usual.
      final Element? member = switch (node) {
        DotShorthandInvocation(:final memberName) => memberName.element,
        DotShorthandConstructorInvocation(:final constructorName) =>
          constructorName.element,
        _ => null,
      };
      _add(member?.enclosingElement, ownElement, references);
    }
    // A nested class-like declaration (should one ever appear) is
    // measured on its own — do not descend into it.
    if (node != start && _isClassLikeDeclaration(node)) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collect(child, start, ownElement, references);
    }
  }

  /// Adds [element] to [refs] when it is class-like, declared outside
  /// `dart:core`, and not [ownElement].
  static void _add(
    /// Candidate element, possibly unresolved.
    Element? element,

    /// The declaration's own element, never counted.
    Element? ownElement,

    /// Accumulator of distinct coupled class-like elements.
    Set<Element> refs,
  ) {
    if (element == null || element == ownElement) return;
    // dart:core exclusion (T8 B2): every element declared in the core
    // library (int, String, Object, List, ...) is skipped; the gate
    // counts references outside the core library.
    if (element.library?.isDartCore == true) return;
    if (_isClassLike(element)) refs.add(element);
  }

  /// Whether [element] is a class, enum, mixin or extension type.
  static bool _isClassLike(
    /// Candidate element to classify.
    Element element,
  ) =>
      element is ClassElement ||
      element is EnumElement ||
      element is MixinElement ||
      element is ExtensionElement ||
      element is ExtensionTypeElement;

  /// Whether [node] is a class-like declaration.
  static bool _isClassLikeDeclaration(
    /// Node to test for class-like declaration status.
    AstNode node,
  ) =>
      node is ClassDeclaration ||
      node is EnumDeclaration ||
      node is MixinDeclaration ||
      node is ExtensionDeclaration ||
      node is ExtensionTypeDeclaration;

  /// The element declared by [node], or `null`.
  static Element? _ownElement(
    /// Declaration whose own element is resolved.
    AnnotatedNode node,
  ) {
    return switch (node) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      ExtensionDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      ExtensionTypeDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      _ => null,
    };
  }

  /// The name token of [node] used for reporting, or `null`.
  static Token? _nameToken(
    /// Declaration whose name token is resolved for reporting.
    AnnotatedNode node,
  ) {
    return switch (node) {
      ClassDeclaration(:final namePart) => namePart.typeName,
      EnumDeclaration(:final namePart) => namePart.typeName,
      MixinDeclaration(:final name) => name,
      ExtensionDeclaration(:final name) => name,
      ExtensionTypeDeclaration(:final namePart) => namePart.typeName,
      _ => null,
    };
  }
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
