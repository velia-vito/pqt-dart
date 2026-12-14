// One-shot quality-gate runner: the same steps as the pre-commit gate
// (format -> analyze -> test), aborting at the first failing step.
// `dart test` includes test/integration (the example-subprocess suite),
// so this runner covers everything CI covers.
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
  stdout.writeln(code == 0
      ? '== $name: PASS =='
      : '== $name: FAIL (exit $code) ==');
  return code;
}

Future<void> main() async {
  final steps = <(String, List<String>)>[
    ('format', ['format', 'lib', 'test']),
    ('analyze', ['analyze', '--fatal-infos', 'lib', 'test']),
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
