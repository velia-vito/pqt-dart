import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/ast_tree.dart';
import '../support/async_analysis.dart';
import '../support/rule_scaffold.dart';
import 'function_gate.dart';

/// Reports `async` functions with more blocking `dart:io` calls than the limit
/// (`sync_in_async`, default 0): `sleep`, and everything that ends with `Sync`
/// except for quick questions about a file, for which `avoid_slow_async_io`
/// recommends the blocking call. Tests are not measured.
class SyncInAsyncRule extends PqtFunctionRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_sync_in_async',
    '{0} has {1} blocking sync dart:io calls inside an async function, '
        'exceeding the limit of {2}.',
    correctionMessage:
        'Use the asynchronous counterpart (e.g. readAsString) and await it '
        'instead of blocking the event loop.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config], the settings of the package apply.
  SyncInAsyncRule([PqtConfig? config])
    : super(
        'sync_in_async',
        code,
        description: 'Blocking sync dart:io calls inside async functions.',
        config: config,
        check: _checkCalls,
        measuresClosures: true,
        skipsTests: true,
      );
}

/// Reports the blocking calls in [shape] if it is `async`.
void _checkCalls(
  /// The open gate.
  Gate gate,

  /// The function to measure.
  FunctionShape shape,
) {
  final body = shape.body;
  if (!isAsyncBody(body)) return;
  reportEach(gate, shape, body!.nodesWhere(_isBlocking, isEdge: isFunction));
}

/// Calls that are quicker than their asynchronous counterparts.
const Set<String> _quickCalls = <String>{
  'existsSync',
  'statSync',
  'typeSync',
  'isDirectorySync',
  'isFileSync',
  'isLinkSync',
  'lastModifiedSync',
  'lastAccessedSync',
  'lengthSync',
};

/// Whether [node] is a call that blocks until the system has answered.
bool _isBlocking(
  /// The node to test.
  AstNode node,
) {
  final element = node is MethodInvocation ? node.methodName.element : null;
  final name = element?.name;
  return name != null &&
      element?.library?.uri.toString() == 'dart:io' &&
      (name == 'sleep' || name.endsWith('Sync') && !_quickCalls.contains(name));
}
