// Pure-unit tests for the pqt_dart.yaml `paths`/`exclude` pattern matcher.
//
// Contract (config.dart docstring + DECISION 2026-12-15 in NOTES.md):
// * wildcard-free patterns are segment-boundary PREFIX matches;
// * patterns containing `*` or `?` are segment-wise globs (`**` spans
//   zero or more segments; `*`/`?` stay inside one segment);
// * matching is case-sensitive; backslashes in patterns are tolerated;
// * the empty pattern matches nothing; trailing slashes are ignored.

import 'package:pqt_dart/src/support/scope_filter.dart';
import 'package:test/test.dart';

void main() {
  group('prefix patterns (no wildcards)', () {
    test('matches a file under the directory', () {
      expect(scopeMatches('lib', 'lib/foo.dart'), isTrue);
    });

    test('matches arbitrarily deep nesting', () {
      expect(scopeMatches('lib', 'lib/src/a/b/c.dart'), isTrue);
    });

    test('does not cross segment boundaries', () {
      expect(scopeMatches('lib', 'libx/a.dart'), isFalse);
      expect(scopeMatches('lib', 'mylib/a.dart'), isFalse);
    });

    test('matches the exact file named by the pattern', () {
      expect(scopeMatches('lib/a.dart', 'lib/a.dart'), isTrue);
      expect(scopeMatches('lib/a.dart', 'lib/a.dartx'), isFalse);
      expect(scopeMatches('lib/a.dart/x', 'lib/a.dart'), isFalse);
    });

    test('matches the whole tree when naming a top-level dir', () {
      expect(scopeMatches('test', 'test/all_of_it.dart'), isTrue);
    });

    test('empty pattern matches nothing', () {
      expect(scopeMatches('', 'lib/foo.dart'), isFalse);
      expect(scopeMatches('', 'anything'), isFalse);
    });

    test('trailing slash is ignored', () {
      expect(scopeMatches('lib/', 'lib/foo.dart'), isTrue);
      expect(scopeMatches('lib/', 'libx/a.dart'), isFalse);
    });

    test('matching is case-sensitive', () {
      expect(scopeMatches('Lib', 'lib/foo.dart'), isFalse);
      expect(scopeMatches('lib', 'Lib/foo.dart'), isFalse);
    });

    test('backslashes in the pattern are tolerated', () {
      expect(scopeMatches(r'lib\gen', 'lib/gen/x.dart'), isTrue);
      expect(scopeMatches(r'lib\gen', 'lib/other/x.dart'), isFalse);
    });
  });

  group('glob patterns (contain * or ?)', () {
    test('** spans leading segments and zero segments', () {
      expect(scopeMatches('**/*.g.dart', 'lib/gen/foo.g.dart'), isTrue);
      expect(scopeMatches('**/*.g.dart', 'foo.g.dart'), isTrue);
      expect(scopeMatches('**/*.g.dart', 'lib/foo.dart'), isFalse);
    });

    test('** in the middle', () {
      expect(scopeMatches('lib/**/test.dart', 'lib/a/b/test.dart'), isTrue);
      expect(scopeMatches('lib/**/test.dart', 'lib/test.dart'), isTrue);
      expect(scopeMatches('lib/**/test.dart', 'lib/a/testx.dart'), isFalse);
      expect(scopeMatches('lib/**/test.dart', 'src/a/test.dart'), isFalse);
    });

    test('trailing ** matches the directory itself and everything under', () {
      expect(scopeMatches('lib/**', 'lib'), isTrue);
      expect(scopeMatches('lib/**', 'lib/a/b.dart'), isTrue);
      expect(scopeMatches('lib/**', 'src/a.dart'), isFalse);
    });

    test('single * stays inside one segment', () {
      expect(scopeMatches('*', 'a.dart'), isTrue);
      expect(scopeMatches('*', 'a/b.dart'), isFalse);
      expect(scopeMatches('f*o.dart', 'foo.dart'), isTrue);
      expect(scopeMatches('f*o.dart', 'fbqo.dart'), isTrue);
      expect(scopeMatches('f*o.dart', 'fo.dart'), isTrue);
    });

    test('? matches exactly one character', () {
      expect(scopeMatches('a?.dart', 'ab.dart'), isTrue);
      expect(scopeMatches('a?.dart', 'abc.dart'), isFalse);
      expect(scopeMatches('a?.dart', 'a.dart'), isFalse);
    });

    test('glob does not match a prefix when it is a glob', () {
      // 'lib*' is a glob: segment-wise, it matches entries OF the root
      // whose name starts with 'lib' - not nested paths by accident.
      expect(scopeMatches('lib*', 'libfoo.dart'), isTrue);
      expect(scopeMatches('lib*', 'lib/foo.dart'), isFalse);
    });
  });
}
