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
///   [NamedType.element]. Core SDK types (`int`, `String`, `Object`,
///   ...) are class-like elements and count — the gate is literal.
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
/// Static-method targets (`Foo.bar()`) and other expression-level
/// references without a type annotation are out of scope for now.
/// Extension types are not measured (no stable name API).
class CouplingRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_coupling',
    'Declaration is coupled to {0} distinct other class-like elements, '
        'exceeding the limit of {1}.',
    correctionMessage:
        'Reduce the number of distinct types the declaration depends on.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  CouplingRule([this._config])
    : super(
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
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final CouplingRule rule;
  final int limit;

  _Visitor(this.rule, this.limit);

  @override
  void visitClassDeclaration(ClassDeclaration node) => _measure(node);

  @override
  void visitEnumDeclaration(EnumDeclaration node) => _measure(node);

  @override
  void visitMixinDeclaration(MixinDeclaration node) => _measure(node);

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) => _measure(node);

  void _measure(AnnotatedNode node) {
    final ownElement = _ownElement(node);
    final references = <Element>{};
    _collect(node, node, ownElement, references);
    if (references.length <= limit) return;
    final name = _nameToken(node);
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [references.length, limit]);
    } else {
      // Anonymous extensions have no name token.
      rule.reportAtNode(node, arguments: [references.length, limit]);
    }
  }

  void _collect(
    AstNode node,
    AstNode start,
    Element? ownElement,
    Set<Element> references,
  ) {
    if (node is NamedType) {
      _add(node.element, ownElement, references);
    } else if (node is InstanceCreationExpression) {
      _add(node.staticType?.element, ownElement, references);
    }
    // A nested class-like declaration (should one ever appear) is
    // measured on its own — do not descend into it.
    if (node != start && _isClassLikeDeclaration(node)) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collect(child, start, ownElement, references);
    }
  }

  static void _add(Element? element, Element? ownElement, Set<Element> refs) {
    if (element == null || element == ownElement) return;
    if (_isClassLike(element)) refs.add(element);
  }

  static bool _isClassLike(Element element) =>
      element is ClassElement ||
      element is EnumElement ||
      element is MixinElement ||
      element is ExtensionElement ||
      element is ExtensionTypeElement;

  static bool _isClassLikeDeclaration(AstNode node) =>
      node is ClassDeclaration ||
      node is EnumDeclaration ||
      node is MixinDeclaration ||
      node is ExtensionDeclaration;

  static Element? _ownElement(AnnotatedNode node) {
    return switch (node) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      ExtensionDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      _ => null,
    };
  }

  static Token? _nameToken(AnnotatedNode node) {
    return switch (node) {
      ClassDeclaration(:final namePart) => namePart.typeName,
      EnumDeclaration(:final namePart) => namePart.typeName,
      MixinDeclaration(:final name) => name,
      ExtensionDeclaration(:final name) => name,
      _ => null,
    };
  }
}
