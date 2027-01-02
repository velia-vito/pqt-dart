import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:pqt_dart/src/support/ast_tree.dart';
import 'package:test/test.dart';

/// Parses [content] into a compilation unit (diagnostics ignored).
CompilationUnit parseUnit(String content) =>
    parseString(content: content, throwIfDiagnostics: false).unit;

Token? _firstCodeToken(CompilationUnit unit) => unit.codeTokens.firstOrNull;

void main() {
  group('codeTokens', () {
    test('returns the leading import token at offset 0', () {
      final token = _firstCodeToken(
        parseUnit('import "dart:math";\n\nvoid main() {}\n'),
      );
      expect(token, isNotNull);
      expect(token!.lexeme, 'import');
      expect(token.offset, 0);
    });

    test('skips leading line and doc comments', () {
      final token = _firstCodeToken(
        parseUnit('// a note\n/// a doc comment\nvoid main() {}\n'),
      );
      expect(token, isNotNull);
      expect(token!.lexeme, 'void');
    });

    test('returns null for a comments-only file', () {
      final token = _firstCodeToken(
        parseUnit('// only a comment\n/* and a block */\n'),
      );
      expect(token, isNull);
    });

    test('returns null for an empty file', () {
      expect(_firstCodeToken(parseUnit('')), isNull);
    });

    test('never returns a synthetic token (T8-B3 recovery)', () {
      final token = _firstCodeToken(parseUnit('part of;\nvoid main() {}\n'));
      expect(token, isNotNull);
      expect(token!.offset, greaterThanOrEqualTo(0));
    });
  });
}
