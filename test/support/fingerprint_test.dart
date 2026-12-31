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

    test('straight-line windows match only under consistent renaming', () {
      List<int> grams(String body) =>
          computeGrams(tokensOf('void f() { $body }'), 15);
      final original = grams('a = g(b); h(a, b);');
      expect(grams('x = p(y); q(x, y);'), original);
      // Same shape, but the names recur in other places.
      expect(grams('x = p(y); q(y, x);'), isNot(original));
      expect(grams('x = p(y); q(z, y);'), isNot(original));
    });

    test('windows with control flow match under any renaming', () {
      List<int> grams(String body) => computeGrams(tokensOf(body), 14);
      const original = 'void f() { if (a) g(a, b); }';
      expect(grams('void f() { if (x) p(y, x); }'), grams(original));
      // The control flow itself must be the same.
      expect(grams('void f() { while (a) g(a, b); }'), isNot(grams(original)));
    });

    test('an identifier spelled like a keyword is no control flow', () {
      List<int> grams(SourceToken first, String second) =>
          computeGrams([first, identifierAt('a'), identifierAt(second)], 3);
      expect(
        grams(identifierAt('if'), 'a'),
        isNot(grams(identifierAt('if'), 'b')),
      );
      expect(grams(tokenAt('if'), 'a'), grams(tokenAt('if'), 'b'));
    });

    test('imposed code is marked, everything else is not', () {
      final tokens = tokensOf('''
external int now();
enum E { one, two }
class C extends B {
  C(this.a);
  C.zero() { reset(); }
  factory C.fromJson(Map j) { return C(j['a']); }
  int a;
  int b = compute();
  int get c => a;
  int get d => state.d;
  int get e => a + b;
  bool operator ==(Object o) => o is C;
  int get hashCode => a;
  String toString() { return 'C'; }
  Map toJson() => {'a': a};
  C copyWith({int? a}) => C(a ?? this.a);
  void reset() {}
  void hook();
  @override
  void run(int times) { reset(); }
}
''');
      expect(
        tokens.where((t) => !t.isImposed).map((t) => t.lexeme).join(' '),
        'enum E { , } '
        'class C extends B { C . zero ( ) { reset ( ) ; } '
        'int b = compute ( ) ; int get e => a + b ; void reset ( ) { } '
        '{ reset ( ) ; } }',
      );
    });

    test('functions that only copy an object field by field are imposed', () {
      bool isImposed(String source) =>
          tokensOf(source).every((t) => t.isImposed);
      expect(isImposed('N f(N n) => N(id: n.id, text: n.text);'), isTrue);
      expect(
        isImposed(
          'N f(N n) => N(id: n.id, link: L(to: n.link.to), all: [...n.all]);',
        ),
        isFalse,
        reason: 'as many other arguments as copied ones',
      );
      expect(isImposed('N f(N n) => N(id: n.text, text: n.id);'), isFalse);
      expect(isImposed('N f(N n) => g(n.id, n.text);'), isFalse);
      expect(isImposed('N f(N n) { return N(id: n.id); }'), isFalse);
    });

    test('a window touching imposed code is ignored', () {
      final tokens = tokensOf('class C { void m() { n(1); } int a; }');
      final field = tokens.indexWhere((t) => t.isImposed);
      expect(isIgnoredWindow(tokens, field - 6, 6), isFalse);
      expect(isIgnoredWindow(tokens, field - 5, 6), isTrue);
      expect(comparableGrams(tokens, 6), hasLength(field - 6 + 1));
    });

    test('isRepetitiveWindow skips uniform declaration boilerplate', () {
      final fields = tokensOf(
        List.generate(14, (i) => 'final String f$i;').join('\n'),
      );
      expect(isRepetitiveWindow(fields, 0, 50), isTrue);
      expect(comparableGrams(fields, 50), isEmpty);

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
      expect(comparableGrams(alternating, 50), isEmpty);
    });
  });
}
