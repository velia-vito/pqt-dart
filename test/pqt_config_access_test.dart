import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/pqt_config_access.dart';
import 'package:test/test.dart';

void main() {
  group('isFileInScopePaths', () {
    test('empty pattern lists select every file', () {
      final c = PqtConfig.defaults();
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isTrue);
      expect(isFileInScopePaths(r'Y:\elsewhere\any.dart', null, c), isTrue);
    });

    test('prefix pattern matches a file under the prefix', () {
      final c = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isTrue);
    });

    test('prefix respects segment boundaries', () {
      final c = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(
        isFileInScopePaths(r'X:\proj\libx\a.dart', r'X:\proj', c),
        isFalse,
      );
    });

    test('pattern longer than the path never matches', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - lib/sub/deep\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isFalse);
    });

    test('any of several path patterns may match', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - bin\n  - lib\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isTrue);
      expect(
        isFileInScopePaths(r'X:\proj\tool\b.dart', r'X:\proj', c),
        isFalse,
      );
    });

    test('exclude patterns remove files selected by paths', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - lib\nexclude:\n  - "**/*.g.dart"\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isTrue);
      expect(
        isFileInScopePaths(r'X:\proj\lib\gen\a.g.dart', r'X:\proj', c),
        isFalse,
      );
    });

    test('exclude alone applies when paths is empty', () {
      final c = PqtConfig.parseYaml(
        'exclude:\n  - "**/*.g.dart"\n',
        origin: 'test',
      );
      expect(
        isFileInScopePaths(r'X:\proj\lib\a.g.dart', r'X:\proj', c),
        isFalse,
      );
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', r'X:\proj', c), isTrue);
    });

    test('null root matches patterns against the full path', () {
      final c = PqtConfig.parseYaml(
        'paths:\n  - "X:/proj/lib"\n',
        origin: 'test',
      );
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', null, c), isTrue);
      final c2 = PqtConfig.parseYaml('paths:\n  - lib\n', origin: 'test');
      expect(isFileInScopePaths(r'X:\proj\lib\a.dart', null, c2), isFalse);
    });
  });
}
