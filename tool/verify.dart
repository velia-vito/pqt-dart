// One-shot quality-gate runner: the same steps as the pre-commit gate
// (format -> analyze -> test), aborting at the first failing step.
// Format covers every Dart source tree in the repo (lib, test, tool,
// example); `dart test` includes test/integration (the example-subprocess
// suite), so this runner covers everything CI covers.
//
// Usage: dart tool/verify.dart
import 'dart:io';

Future<int> _run(String name, List<String> args) async {
  stdout.writeln('== $name: dart ${args.join(' ')} ==');
  final process = await Process.start(
    Platform.resolvedExecutable,
    args,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  stdout.writeln(
    code == 0 ? '== $name: PASS ==' : '== $name: FAIL (exit $code) ==',
  );
  return code;
}

Future<void> main() async {
  final steps = <(String, List<String>)>[
    ('format', ['format', 'lib', 'test', 'tool', 'example']),
    // Single-target analyze runs: a multi-target `dart analyze lib test`
    // with plugins intermittently drops whole targets' diagnostics on BOTH
    // channels (verified 2026-12-15 — dev: 130/796/895; stable 3.14.3:
    // 765/820 across identical runs; single-target runs are stable and
    // exact). No trust flags: the supported channel (Dart stable) runs
    // plugins automatically and rejects the dev-channel trust flags
    // (usage error, exit 64). Mirrors CI.
    ('analyze-lib', ['analyze', '--fatal-infos', 'lib']),
    ('analyze-test', ['analyze', '--fatal-infos', 'test']),
    ('test', ['test']),
  ];
  for (final (name, args) in steps) {
    final code = await _run(name, args);
    if (code != 0) {
      exitCode = code;
      return;
    }
  }
  stdout.writeln('verify: ALL STEPS PASS');
}
