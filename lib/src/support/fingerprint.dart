import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/source_range.dart';

import 'function_metrics.dart';

/// A source token relevant to fingerprinting: its lexeme and its exact
/// position in the file.
class SourceToken {
  /// The token's source text.
  final String lexeme;

  /// The offset of [lexeme] within the file.
  final int offset;

  /// The length of [lexeme] in code units.
  final int length;

  /// Whether [lexeme] is a non-keyword IDENTIFIER. [computeGrams] hashes
  /// identifiers as a fixed placeholder, so renaming them never changes
  /// a fingerprint; keywords, literals and punctuation keep their lexeme
  /// identity. Hand-built tokens default to false.
  final bool isIdentifier;

  /// Creates a token fingerprint record.
  SourceToken(
    this.lexeme,
    this.offset,
    this.length, {

    /// Whether the token is a non-keyword identifier (see
    /// [isIdentifier]).
    this.isIdentifier = false,
  });
}

/// The fingerprint format version written into every cache entry.
///
/// Bump whenever [extractTokens] or [computeGrams] changes what a gram
/// MEANS: the entry parser (duplicate_store.dart) version-gates on it,
/// so pre-bump entries are ignored and self-heal (deleted + re-recorded)
/// instead of silently mixing schemas.
///
/// * 1 — pre-T4: directives included in the tokens; identifier lexemes
///   hashed as-is.
/// * 2 — directive ranges excluded (G1/P2); identifier tokens hash as a
///   fixed placeholder (G1/P3).
/// * 3 — uniform repetitive declaration/list windows excluded from
///   duplicate indexing (see [isRepetitiveWindow]).
const int fingerprintFormatVersion = 3;

/// FNV-1a 64-bit offset basis (standard constant).
const _fnvBasis = 0xcbf29ce484222325;

/// FNV-1a 64-bit prime multiplier (standard constant).
const _fnvPrime = 0x100000001b3;

/// Stable FNV-1a 64-bit hash of [input] over its UTF-16 code units.
///
/// Deliberately NOT `String.hashCode`: the VM's string hash is not
/// guaranteed stable across SDK versions, and the fingerprint cache
/// outlives the session that wrote it. Deterministic integer arithmetic
/// only — no crypto dependency (pubspec is official-only).
int stableHash(String input) {
  var hash = _fnvBasis;
  for (var i = 0; i < input.length; i++) {
    hash = (hash ^ input.codeUnitAt(i)) * _fnvPrime;
  }
  return hash;
}

/// Extracts fingerprint-relevant tokens from [unit]: non-comment,
/// non-EOF, real (non-synthetic) tokens in source order, with every
/// DIRECTIVE (library tag, `part of`, import, export) excluded.
///
/// The analyzer's token chain (`.next`) skips comments (they hang off
/// `precedingComments`); the walk still guards against CommentToken and
/// synthetic tokens (debt_markers precedent, NOTES.md). EOF is excluded:
/// its empty lexeme would otherwise act as a constant token matching
/// across every file. Directive ranges drop out too: import/export lines
/// are scope plumbing, not code shape — two files whose bodies are
/// identical but whose imports differ must fingerprint identically
/// (G1/P2), and a directive-only file must carry no grams at all.
List<SourceToken> extractTokens(CompilationUnit unit) {
  final tokens = <SourceToken>[];
  // Source spans of every directive in this unit. They are disjoint
  // from each other and from the code proper; a token whose offset
  // falls inside one of them is plumbing, not fingerprint material.
  final directiveRanges = <SourceRange>[
    for (final directive in unit.directives)
      SourceRange(directive.offset, directive.length),
  ];
  for (Token? token = unit.beginToken; token != null; token = token.next) {
    if (token.type == TokenType.EOF) break;
    // Comments hang off `precedingComments` (the walk still guards
    // against them, debt_markers precedent), and synthetic tokens have
    // no source position (NOTES.md) — one merged skip for both.
    if (token is CommentToken || token.offset < 0) continue;
    if (isInsideAnyRange(token, directiveRanges)) continue;
    tokens.add(
      SourceToken(
        token.lexeme,
        token.offset,
        token.length,
        isIdentifier: token.type == TokenType.IDENTIFIER,
      ),
    );
  }
  return tokens;
}

/// Placeholder lexeme that every IDENTIFIER token hashes as (G1/P3):
/// clone detection is about CODE SHAPE, not names — renaming an
/// identifier must not change the file's fingerprints. The angle
/// brackets are deliberately exotic so no real lexeme can collide.
const _identifierPlaceholder = '⟨id⟩';

/// Computes k-gram fingerprints for [tokens]: window `i` covers tokens
/// `i` through `i + k - 1` (inclusive). Returns `n - k + 1` grams; empty
/// when `n < k` (a clone of at least k tokens cannot exist).
///
/// Hashing is two-level: each token's lexeme is hashed once ([_tokenFingerprintHash]),
/// then each window folds its tokens' hashes as 8-byte big-endian values
/// ([_foldWindow]). Per-token hashing makes token boundaries unambiguous
/// (no separator injection), and the fixed-width fold keeps the per-file
/// cost at O(n*k) cheap integer ops (PLAN section 7 performance budget)
/// while staying collision-safe at 64 bits.
///
/// IDENTIFIER tokens hash as [_identifierPlaceholder] instead of their
/// lexeme (G1/P3): renaming identifiers must not change fingerprints.
List<int> computeGrams(List<SourceToken> tokens, int k) {
  if (k < 1) {
    throw ArgumentError.value(k, 'k', 'must be >= 1');
  }
  final n = tokens.length;
  if (n < k) return const <int>[];
  final tokenHashes = List<int>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    tokenHashes[i] = _tokenFingerprintHash(tokens[i]);
  }
  final grams = List<int>.filled(n - k + 1, 0);
  for (var start = 0; start <= n - k; start++) {
    grams[start] = _foldWindow(tokenHashes, start, k);
  }
  return grams;
}

/// Normalized key for [token] used in fingerprinting and uniformity checks.
String _normalizedLexeme(
  /// Token whose normalized fingerprint key is computed.
  SourceToken token,
) => token.isIdentifier ? _identifierPlaceholder : token.lexeme;

/// Maximum repeating cycle length treated as a uniform boilerplate window
/// (e.g. `enumValue,` = 2, `final String x;` = 4, `required this.x,` = 5).
const int _maxRepetitivePeriod = 8;

/// Minimum number of full cycle repetitions required to classify a window
/// as uniform boilerplate rather than a genuine duplicated block.
const int _minRepetitiveCycles = 3;

/// Whether the [k]-token window starting at [start] is composed entirely of
/// a short repeating cycle (period 1..[_maxRepetitivePeriod], repeated at
/// least [_minRepetitiveCycles] times), such as consecutive field
/// declarations, `required this.x,` parameters, enum values, or registry
/// lists.
bool isRepetitiveWindow(List<SourceToken> tokens, int start, int k) {
  final end = start + k;
  if (end > tokens.length || k < _minRepetitiveCycles) return false;
  final maxPeriod = k ~/ _minRepetitiveCycles;
  final cap = maxPeriod < _maxRepetitivePeriod
      ? maxPeriod
      : _maxRepetitivePeriod;
  for (var period = 1; period <= cap; period++) {
    var repeats = true;
    for (var i = start + period; i < end; i++) {
      if (_normalizedLexeme(tokens[i]) !=
          _normalizedLexeme(tokens[i - period])) {
        repeats = false;
        break;
      }
    }
    if (repeats) return true;
  }
  return false;
}

/// Returns the non-repetitive k-gram hashes of [tokens] (deduplicated
/// windows that are NOT uniform boilerplate per [isRepetitiveWindow]).
List<int> nonRepetitiveGrams(List<SourceToken> tokens, int k) {
  final grams = computeGrams(tokens, k);
  return [
    for (var i = 0; i < grams.length; i++)
      if (!isRepetitiveWindow(tokens, i, k)) grams[i],
  ];
}

/// One token's fingerprint hash (G1/P3): IDENTIFIER tokens hash as
/// [_identifierPlaceholder] instead of their lexeme — renaming
/// identifiers must not change fingerprints — everything else hashes as
/// its exact lexeme via [stableHash].
int _tokenFingerprintHash(
  /// The token whose lexeme is hashed.
  SourceToken token,
) => stableHash(_normalizedLexeme(token));

/// Shift offset of the most significant byte in a 64-bit integer.
const int _topByteShift = 56;

/// Bit width of one folded byte.
const int _bitsPerByte = 8;

/// Bitmask extracting a single byte.
const int _byteMask = 0xff;

/// FNV-1a fold of the k-token window beginning at [start]: each token's
/// pre-hashed value is folded as 8-byte big-endian values, so token
/// boundaries stay unambiguous and collision-safe at 64 bits.
int _foldWindow(
  /// The pre-hashed token values to fold.
  List<int> tokenHashes,

  /// Index of the window's first token in [tokenHashes].
  int start,

  /// The window width in tokens.
  int k,
) {
  var hash = _fnvBasis;
  for (var j = start; j < start + k; j++) {
    for (var shift = _topByteShift; shift >= 0; shift -= _bitsPerByte) {
      hash = (hash ^ ((tokenHashes[j] >> shift) & _byteMask)) * _fnvPrime;
    }
  }
  return hash;
}
