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

/// Reports class-like declarations whose response set exceeds the
/// configured limit (`response_for_class.limit`, default 50).
///
/// RFC semantics (PLAN §4: "own methods + distinct methods called",
/// Chidamber & Kemerer 1994 -- textbook, not primary-verified): the
/// response set is the UNION of the declaration's OWN methods and the
/// DISTINCT methods called anywhere in its subtree. Own methods that are
/// also called count ONCE (the textbook response set is a set). The gate
/// fires when the set size exceeds the limit.
///
/// * Own methods: every method the declaration declares (getters,
///   setters, operators and statics included; constructors are not
///   methods).
/// * Called methods: every resolved [MethodElement] at a method
///   invocation in the declaration's subtree -- instance, static,
///   inherited, null-aware (`e?.m()`) and extension-method calls all
///   count. The subtree includes method bodies, field initializers and
///   constructor bodies; nested functions count (their calls belong to
///   the enclosing declaration).
/// * Top-level function calls and constructor calls are not method
///   invocations and never count. Getters read through property syntax
///   (`obj.length`) are not method invocations -- documented limitation.
/// * A nested class-like declaration, should one ever appear, is measured
///   on its own; its calls do not fold into the outer declaration.
///
/// Report location: the class/enum/mixin/extension/extension-type name
/// token (anonymous extensions: the whole node). Extension types are
/// measured like the other class-like declarations -- the same element
/// resolution path as cohesion/coupling; the resolved
/// ExtensionTypeElement IS an InstanceElement, so the guard passes.
/// FINDING (T8 B2): `_collectCalls` counts `MethodInvocation` nodes only;
/// dot-shorthand invocations (`.foo()`) are NOT method invocations and do
/// not count -- the spec's response-for-class bullet is registration-only,
/// a parity gap a later batch may close.
class ResponseForClassRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_response_for_class',
    '{0} responds to {1} distinct methods (own + called), '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Reduce the number of distinct methods the declaration calls.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// The project config this rule was constructed with, if any;
  /// `null` means consult `pqt_dart.yaml` at analysis time.
  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  ResponseForClassRule([
    /// The project config override, or `null` to consult
    /// `pqt_dart.yaml` at analysis time.
    this._config,
  ]) : super(
         name: 'pqt_response_for_class',
         description:
             'Response set size (own + called methods) per '
             'declaration.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('response_for_class') ||
        !fileInScope(context, config)) {
      return;
    }
    final limit = config.limit('response_for_class')!;
    final visitor = _Visitor(this, limit);
    registry.addClassDeclaration(this, visitor);
    registry.addEnumDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
    registry.addExtensionDeclaration(this, visitor);
    registry.addExtensionTypeDeclaration(this, visitor);
  }
}

/// Collects one class-like declaration's response set and reports it
/// when the size exceeds the configured limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule that reports the diagnostic.
  final ResponseForClassRule rule;

  /// Maximum response-set size allowed before the gate fires.
  final int limit;

  /// Creates the visitor for one class-like declaration.
  _Visitor(
    /// The rule used for reporting.
    this.rule,

    /// Maximum response-set size allowed before the gate fires.
    this.limit,
  );

  /// Measures [node]'s response set.
  @override
  void visitClassDeclaration(
    /// The class declaration to measure.
    ClassDeclaration node,
  ) => _measure(node);

  /// Measures [node]'s response set.
  @override
  void visitEnumDeclaration(
    /// The enum declaration to measure.
    EnumDeclaration node,
  ) => _measure(node);

  /// Measures [node]'s response set.
  @override
  void visitMixinDeclaration(
    /// The mixin declaration to measure.
    MixinDeclaration node,
  ) => _measure(node);

  /// Measures [node]'s response set.
  @override
  void visitExtensionDeclaration(
    /// The extension declaration to measure.
    ExtensionDeclaration node,
  ) => _measure(node);

  /// Measures [node]'s response set.
  @override
  void visitExtensionTypeDeclaration(
    /// The extension type declaration to measure.
    ExtensionTypeDeclaration node,
  ) => _measure(node);

  /// Computes [node]'s response set (own methods plus distinct
  /// methods called) and reports it when the size exceeds [limit].
  void _measure(
    /// The class-like declaration to measure.
    AnnotatedNode node,
  ) {
    final element = switch (node) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      ExtensionDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      ExtensionTypeDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      _ => null,
    };
    if (element is! InstanceElement) return;
    final responseSet = <MethodElement>{...element.methods};
    _collectCalls(node, node, responseSet);
    final total = responseSet.length;
    if (total <= limit) return;
    final name = _nameToken(node);
    final label = _declarationLabel(node, element);
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [label, total, limit]);
    } else {
      // Anonymous extensions have no name token.
      rule.reportAtNode(node, arguments: [label, total, limit]);
    }
  }

  /// Adds every distinct method called in [node]'s subtree to [calls],
  /// not descending into class-like declarations nested below [start].
  void _collectCalls(
    /// The current node whose subtree is being examined.
    AstNode node,

    /// The declaration whose subtree is being walked; recursion stops
    /// at further class-like declarations below it.
    AstNode start,

    /// The response set being accumulated.
    Set<MethodElement> calls,
  ) {
    if (node is MethodInvocation) {
      final element = node.methodName.element;
      if (element is MethodElement) calls.add(element);
    }
    // A nested class-like declaration (should one ever appear) is
    // measured on its own — do not descend into it.
    if (node != start && _isClassLikeDeclaration(node)) return;
    for (final child in node.childEntities.whereType<AstNode>()) {
      _collectCalls(child, start, calls);
    }
  }

  /// Whether [node] is a class-like declaration boundary.
  static bool _isClassLikeDeclaration(
    /// The node to test.
    AstNode node,
  ) =>
      node is ClassDeclaration ||
      node is EnumDeclaration ||
      node is MixinDeclaration ||
      node is ExtensionDeclaration ||
      node is ExtensionTypeDeclaration;

  /// The name token of [node], or `null` when there is none.
  static Token? _nameToken(
    /// The declaration whose name token is needed.
    AnnotatedNode node,
  ) => switch (node) {
    ClassDeclaration(:final namePart) => namePart.typeName,
    EnumDeclaration(:final namePart) => namePart.typeName,
    MixinDeclaration(:final name) => name,
    ExtensionDeclaration(:final name) => name,
    ExtensionTypeDeclaration(:final namePart) => namePart.typeName,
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
