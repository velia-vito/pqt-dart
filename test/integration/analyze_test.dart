// End-to-end proof: real `dart analyze` subprocesses against the consumer
// fixture projects under example/. The rule/config/cache suites prove the
// gates in-process; this suite proves the packaging, the `plugins:` wiring,
// the trust-flag behavior and the exit codes through the real analyzer CLI.
//
// Must run from the repository root (what `dart test` does): the subprocesses
// analyze `example/<name>` and the example packages resolve the plugin
// through relative `path:` entries in their own analysis_options.yaml.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Predicted per-code firing counts for example/dirty. Hand-locked: the
/// fixture's pqt_dart.yaml tunes the limits so every gate trips exactly once
/// with minimal code, and the manual verification run matched this map 1:1.
const _dirtyExpected = <String, int>{
  'pqt_debt_markers': 1,
  // Suppression proof: the fixture has TWO await-in-loop functions; the
  // second is silenced by an ignore comment, so the count stays 1.
  'pqt_await_in_loop': 1,
  'pqt_duplication': 1,
  'pqt_cognitive_complexity': 1,
  'pqt_nesting': 1,
  'pqt_flag_arguments': 1,
  'pqt_argument_count': 1,
  'pqt_swallowed_errors': 1,
  'pqt_class_cohesion': 1,
  'pqt_response_for_class': 1,
};

final _diagnosticLine = RegExp(r'^(?:error|warning|info) - ');
final _pqtCode = RegExp(r' - (pqt_[a-z_]+)$');

int _diagnosticLines(String output) => const LineSplitter()
    .convert(output)
    .where((line) => _diagnosticLine.hasMatch(line))
    .length;

Map<String, int> _pqtCounts(String output) {
  final counts = <String, int>{};
  for (final line in const LineSplitter().convert(output)) {
    final match = _pqtCode.firstMatch(line.trimRight());
    if (match != null) {
      counts[match.group(1)!] = (counts[match.group(1)!] ?? 0) + 1;
    }
  }
  return counts;
}

void main() {
  final dart = Platform.resolvedExecutable;

  Future<ProcessResult> analyze(List<String> flags, String project) =>
      Process.run(dart, [
        'analyze',
        ...flags,
        project,
      ], workingDirectory: Directory.current.path);

  setUpAll(() async {
    expect(
      File('pubspec.yaml').existsSync(),
      isTrue,
      reason: 'integration tests must run from the repository root',
    );
    // Idempotent on a warm checkout; on a fresh CI runner this is what
    // materializes the example packages' .dart_tool directories.
    for (final project in ['example/dirty', 'example/clean']) {
      final result = await Process.run(dart, [
        'pub',
        'get',
      ], workingDirectory: project);
      expect(
        result.exitCode,
        0,
        reason:
            'pub get failed in $project:\n${result.stdout}\n'
            '${result.stderr}',
      );
    }
  });

  test(
    'dirty fixture fires the predicted gates (exit 2, exact counts)',
    () async {
      final result = await analyze(['--trust-plugins'], 'example/dirty');
      // Warning severity is fatal by default -> exit 2 (PLAN phase-1 proof).
      expect(result.exitCode, 2, reason: '${result.stdout}\n${result.stderr}');
      final output = result.stdout as String;
      // Exactly the 10 predicted pqt_ warnings and nothing else: no built-in
      // diagnostics leak into the fixture.
      expect(_diagnosticLines(output), 10);
      expect(_pqtCounts(output), _dirtyExpected);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('clean fixture analyzes quiet under every gate (exit 0)', () async {
    final result = await analyze(['--trust-plugins'], 'example/clean');
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('No issues found'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('--never-trust-plugins keeps the plugin silent', () async {
    final result = await analyze(['--never-trust-plugins'], 'example/dirty');
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, isNot(contains('pqt_')));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('--always-trust-plugins matches --trust-plugins', () async {
    final result = await analyze(['--always-trust-plugins'], 'example/dirty');
    expect(result.exitCode, 2, reason: '${result.stdout}\n${result.stderr}');
    expect(_pqtCounts(result.stdout as String), _dirtyExpected);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
