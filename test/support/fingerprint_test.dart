import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:pqt_dart/src/support/fingerprint.dart';
import 'package:test/test.dart';

/// Parses [content] and returns its fingerprint-relevant tokens.
List<SourceToken> tokensOf(String content) => extractTokens(
  parseString(content: content, throwIfDiagnostics: false).unit,
);

/// Builds a [SourceToken] with a fixed position (for gram math without
/// parsing).
SourceToken tokenAt(String lexeme, [int offset = 0]) =>
    SourceToken(lexeme, offset, lexeme.length);

/// Builds an IDENTIFIER [SourceToken] with a fixed position: it hashes
/// as the placeholder in [computeGrams], so renames are invisible.
SourceToken identifierAt(String lexeme, [int offset = 0]) =>
    SourceToken(lexeme, offset, lexeme.length, isIdentifier: true);

void main() {
  group('stableHash', () {
    test('is deterministic for the same input', () {
      expect(stableHash('hello world'), stableHash('hello world'));
      expect(stableHash(''), stableHash(''));
    });

    test('differs for different inputs', () {
      expect(stableHash('abc'), isNot(stableHash('abd')));
      expect(stableHash('a'), isNot(stableHash('b')));
    });
  });

  group('extractTokens', () {
    test(
      'collects non-comment tokens in source order with exact positions',
      () {
        final source = '''
// leading line comment
void f() {
  /* block */ var x = 1; // trailing
  print(x);
}
''';
        final tokens = tokensOf(source);
        // Lexemes round-trip through the source: offset+length are exact.
        expect(
          tokens.map((t) => source.substring(t.offset, t.offset + t.length)),
          tokens.map((t) => t.lexeme),
        );
        // No comment text and no empty lexemes (EOF excluded).
        expect(tokens.every((t) => !t.lexeme.contains('leading')), isTrue);
        expect(tokens.every((t) => !t.lexeme.contains('block')), isTrue);
        expect(tokens.every((t) => t.lexeme.isNotEmpty), isTrue);
        // The expected code-token shape, in order.
        expect(
          tokens.map((t) => t.lexeme).join(' '),
          'void f ( ) { var x = 1 ; print ( x ) ; }',
        );
      },
    );

    test('token boundaries are unambiguous (per-token hashing)', () {
      // ['ab', 'c'] and ['a', 'bc'] concatenate to the same string; the
      // gram hashes must still differ (each token is hashed before the
      // window fold — no separator injection, no boundary ambiguity).
      final x = computeGrams([tokenAt('ab'), tokenAt('c'), tokenAt('d')], 2);
      final y = computeGrams([tokenAt('a'), tokenAt('bc'), tokenAt('d')], 2);
      expect(x, isNot(y));
    });

    test('identifier flags mark non-keyword identifiers only', () {
      // TokenType.IDENTIFIER semantics: type names count as identifiers
      // (`int` here), keywords do not (`void`), punctuation does not.
      final tokens = tokensOf('void alpha(int beta) => beta;');
      final flagged = tokens.where((t) => t.isIdentifier).map((t) => t.lexeme);
      expect(flagged, ['alpha', 'int', 'beta', 'beta']);
    });

    test('parsed clones differing only in names match', () {
      // End-to-end through extractTokens + computeGrams (G1/P3):
      // alpha/beta vs gamma/delta are all IDENTIFIER tokens -> they
      // hash as the placeholder -> identical grams.
      final a = tokensOf('void alpha() { beta(1); }');
      final b = tokensOf('void gamma() { delta(1); }');
      expect(a.map((t) => t.isIdentifier), b.map((t) => t.isIdentifier));
      expect(computeGrams(a, 3), computeGrams(b, 3));
    });
  });

  group('computeGrams', () {
    test('produces n-k+1 windows', () {
      final tokens = List.generate(10, (i) => tokenAt('t$i'));
      expect(computeGrams(tokens, 4).length, 7);
      expect(computeGrams(tokens, 1).length, 10);
      expect(computeGrams(tokens, 10).length, 1);
    });

    test('is empty when the file has fewer tokens than k', () {
      final tokens = List.generate(2, (i) => tokenAt('t$i'));
      expect(computeGrams(tokens, 3), isEmpty);
      expect(computeGrams(tokens, 2), hasLength(1));
    });

    test('is deterministic and window-sensitive', () {
      final a = List.generate(6, (i) => tokenAt('t$i'));
      final b = List.generate(6, (i) => tokenAt(i == 5 ? 'x5' : 't$i'));
      expect(computeGrams(a, 3), computeGrams(a, 3));
      // Only the last window differs between a and b.
      final ga = computeGrams(a, 3);
      final gb = computeGrams(b, 3);
      expect(ga.sublist(0, 3), gb.sublist(0, 3));
      expect(ga[3], isNot(gb[3]));
    });

    test('identifier renames are fingerprint-invisible', () {
      // Same shape, different identifier names: every identifier hashes
      // as the fixed placeholder, so the grams must be identical.
      final a = computeGrams([
        identifierAt('counter'),
        tokenAt('='),
        tokenAt('1'),
        tokenAt(';'),
      ], 3);
      final b = computeGrams([
        identifierAt('total'),
        tokenAt('='),
        tokenAt('1'),
        tokenAt(';'),
      ], 3);
      expect(a, b);
    });

    test('keywords keep their lexeme identity', () {
      // Only IDENTIFIER tokens normalize: two different keywords in the
      // same shape must still fingerprint differently.
      final voidKw = computeGrams([
        tokenAt('void'),
        identifierAt('f'),
        tokenAt('('),
      ], 3);
      final intKw = computeGrams([
        tokenAt('int'),
        identifierAt('f'),
        tokenAt('('),
      ], 3);
      expect(voidKw, isNot(intKw));
    });

    test('isRepetitiveWindow skips uniform declaration boilerplate', () {
      final fields = tokensOf(
        List.generate(14, (i) => 'final String f$i;').join('\n'),
      );
      expect(isRepetitiveWindow(fields, 0, 50), isTrue);
      expect(nonRepetitiveGrams(fields, 50), isEmpty);

      final params = tokensOf(
        'class C { const C({${List.generate(11, (i) => 'required this.p$i,').join(' ')}}); }',
      );
      final reqStart = params.indexWhere((t) => t.lexeme == 'required');
      expect(isRepetitiveWindow(params, reqStart, 50), isTrue);

      final enumVals = tokensOf(
        'enum E { ${List.generate(27, (i) => 'v$i').join(', ')} }',
      );
      final enumStart = enumVals.indexWhere((t) => t.lexeme == 'v0');
      expect(isRepetitiveWindow(enumVals, enumStart, 50), isTrue);

      final alternating = tokensOf(
        List.generate(
          8,
          (i) => 'final String a$i;\nfinal String? b$i;',
        ).join('\n'),
      );
      expect(isRepetitiveWindow(alternating, 0, 50), isTrue);
      expect(nonRepetitiveGrams(alternating, 50), isEmpty);
    });
  });
}
