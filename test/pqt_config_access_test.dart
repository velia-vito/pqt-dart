import 'package:path/path.dart' as p;
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/pqt_config_access.dart';
import 'package:test/test.dart';

/// Root of a made-up package, absolute on the system that runs the tests.
final String _root = p.style == p.Style.windows ? r'X:\proj' : '/proj';

/// The file at [path] in that package, written the way the system does.
String _file(String path) => p.joinAll([_root, ...path.split('/')]);

void main() {
  group('isFileInScopePaths', () {
    test('empty pattern lists select every file', () {
      final c = PqtConfig.defaults();
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isTrue);
      expect(isFileInScopePaths(r'Y:\elsewhere\any.dart', null, c), isTrue);
    });

    test('prefix pattern matches a file under the prefix', () {
      final c = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isTrue);
    });

    test('prefix respects segment boundaries', () {
      final c = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(isFileInScopePaths(_file('libx/a.dart'), _root, c), isFalse);
    });

    test('pattern longer than the path never matches', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - lib/sub/deep\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isFalse);
    });

    test('any of several path patterns may match', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - bin\n  - lib\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isTrue);
      expect(isFileInScopePaths(_file('tool/b.dart'), _root, c), isFalse);
    });

    test('exclude patterns remove files selected by paths', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - lib\nexclude:\n  - "**/*.g.dart"\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isTrue);
      expect(isFileInScopePaths(_file('lib/gen/a.g.dart'), _root, c), isFalse);
    });

    test('exclude alone applies when paths is empty', () {
      final c = PqtConfig.parseYaml(
        'exclude:\n  - "**/*.g.dart"\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(_file('lib/a.g.dart'), _root, c), isFalse);
      expect(isFileInScopePaths(_file('lib/a.dart'), _root, c), isTrue);
    });

    test('null root matches patterns against the full path', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - "${_root.replaceAll(r'\', '/')}/lib"\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(_file('lib/a.dart'), null, c), isTrue);
      final c2 = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(isFileInScopePaths(_file('lib/a.dart'), null, c2), isFalse);
    });
  });
}
