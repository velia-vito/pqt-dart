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
/// Report location: the class/enum/mixin/extension name token (anonymous
/// extensions: the whole node).
class ResponseForClassRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_response_for_class',
    'Declaration responds to {0} distinct methods (own + called), '
        'exceeding the limit of {1}.',
    correctionMessage:
        'Reduce the number of distinct methods the declaration calls.',
    severity: DiagnosticSeverity.WARNING,
  );

  final PqtConfig? _config;

  /// Creates the rule.
  ///
  /// When the optional config argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time. The argument is
  /// positional so the private field can use an initializing formal.
  ResponseForClassRule([this._config])
    : super(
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
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final ResponseForClassRule rule;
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
    final element = switch (node) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      EnumDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      ExtensionDeclaration(:final declaredFragment) =>
        declaredFragment?.element,
      _ => null,
    };
    if (element is! InstanceElement) return;
    final responseSet = <MethodElement>{...element.methods};
    _collectCalls(node, node, responseSet);
    final total = responseSet.length;
    if (total <= limit) return;
    final name = _nameToken(node);
    if (name != null && !name.isSynthetic) {
      rule.reportAtToken(name, arguments: [total, limit]);
    } else {
      // Anonymous extensions have no name token.
      rule.reportAtNode(node, arguments: [total, limit]);
    }
  }

  void _collectCalls(AstNode node, AstNode start, Set<MethodElement> calls) {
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

  static bool _isClassLikeDeclaration(AstNode node) =>
      node is ClassDeclaration ||
      node is EnumDeclaration ||
      node is MixinDeclaration ||
      node is ExtensionDeclaration;

  static Token? _nameToken(AnnotatedNode node) => switch (node) {
    ClassDeclaration(:final namePart) => namePart.typeName,
    EnumDeclaration(:final namePart) => namePart.typeName,
    MixinDeclaration(:final name) => name,
    ExtensionDeclaration(:final name) => name,
    _ => null,
  };
}
