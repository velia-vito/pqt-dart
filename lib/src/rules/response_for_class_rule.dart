import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import 'class_gate.dart';

/// Reports class-like declarations whose response set exceeds the
/// configured limit (`response_for_class.limit`, default 50).
class ResponseForClassRule extends PqtClassRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_response_for_class',
    '{0} responds to {1} distinct methods (own + called), '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Reduce the number of distinct methods the declaration calls.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule.
  ResponseForClassRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'response_for_class',
         code,
         description:
             'Response set size (own + called methods) per declaration.',
         config: config,
         check: _checkResponseForClass,
       );
}

/// Computes [node]'s response set and reports when it exceeds the gate limit.
void _checkResponseForClass(
  /// Active gate state.
  ClassGate gate,

  /// Class-like declaration being measured.
  AnnotatedNode node,
) {
  final element = classLikeElement(node);
  if (element is! InstanceElement) return;
  final responseSet = <MethodElement>{...element.methods};
  _collectCalls(node, node, responseSet);
  reportClassWhenOver(gate, node, element, responseSet.length);
}

/// Adds every distinct method called in [node]'s subtree to [calls].
void _collectCalls(
  /// Current AST node.
  AstNode node,

  /// Root declaration node.
  AstNode start,

  /// Accumulator for distinct called methods.
  Set<MethodElement> calls,
) {
  if (node is MethodInvocation) {
    final element = node.methodName.element;
    if (element is MethodElement) calls.add(element);
  }
  if (node != start && isClassLikeDeclaration(node)) return;
  for (final child in node.childEntities.whereType<AstNode>()) {
    _collectCalls(child, start, calls);
  }
}
