import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/rule_scaffold.dart';
import 'class_gate.dart';

/// Reports class-like declarations that respond to more methods than the limit
/// (`response_for_class`, default 50): their own, and each different one that they
/// call.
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

  /// Creates the rule. Without [config], the settings of the package apply.
  ResponseForClassRule([PqtConfig? config])
    : super(
        'response_for_class',
        code,
        description:
            'Response set size (own + called methods) per declaration.',
        config: config,
        check: _checkResponse,
      );
}

/// Reports [node] when its own and called methods are over the limit.
void _checkResponse(
  /// The open gate.
  Gate gate,

  /// The declaration to measure.
  AnnotatedNode node,
) {
  final methods = <MethodElement>{...?classLikeElement(node)?.methods};
  walkClass(node, (inner) {
    final called = inner is MethodInvocation ? inner.methodName.element : null;
    if (called is MethodElement) methods.add(called);
  });
  reportClassWhenOver(gate, node, methods.length);
}
