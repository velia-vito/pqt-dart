import 'package:analyzer/error/error.dart';

import '../config.dart';
import '../support/async_analysis.dart';
import 'function_gate.dart';

/// Reports synchronous blocking `dart:io` calls (`*Sync` methods and
/// `sleep`) executed inside `async` or `async*` function bodies
/// (`sync_in_async.limit`, default 0 — fire on any occurrence). Test files are
/// not measured.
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

  /// Creates the rule with an optional injected configuration.
  SyncInAsyncRule([
    /// Optional project config override; `null` reads `pqt_dart.yaml`.
    PqtConfig? config,
  ]) : super(
         'sync_in_async',
         code,
         description: 'Blocking sync dart:io calls inside async functions.',
         config: config,
         check: _checkSyncInAsync,
       );

  @override
  bool get measuresEveryExpression => true;

  /// Tests are left out: nothing else waits for the event loop, and
  /// inside of `testWidgets` asynchronous files never finish.
  @override
  bool get skipsTests => true;
}

/// Finds blocking sync `dart:io` calls inside an async function body.
void _checkSyncInAsync(
  /// Active gate state.
  FunctionGate gate,

  /// Measured function shape.
  FunctionShape shape,
) {
  final body = shape.body;
  if (!isAsyncBody(body)) return;
  final occurrences = collectNodesInBody(body!, shape.owner, isSyncIoCall);
  reportFunctionOccurrences(gate, shape, occurrences);
}
