import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// A source token relevant to fingerprinting: its lexeme and its exact
/// position in the file.
class SourceToken {
  /// The token's source text.
  final String lexeme;

  /// The offset of [lexeme] within the file.
  final int offset;

  /// The length of [lexeme] in code units.
  final int length;

  /// Creates a token fingerprint record.
  SourceToken(this.lexeme, this.offset, this.length);
}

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
/// non-EOF, real (non-synthetic) tokens in source order.
///
/// The analyzer's token chain (`.next`) skips comments (they hang off
/// `precedingComments`); the walk still guards against CommentToken and
/// synthetic tokens (debt_markers precedent, NOTES.md). EOF is excluded:
/// its empty lexeme would otherwise act as a constant token matching
/// across every file.
List<SourceToken> extractTokens(CompilationUnit unit) {
  final tokens = <SourceToken>[];
  for (Token? token = unit.beginToken; token != null; token = token.next) {
    if (token.type == TokenType.EOF) break;
    if (token is CommentToken) continue;
    if (token.offset < 0) continue; // synthetic: no source position
    tokens.add(SourceToken(token.lexeme, token.offset, token.length));
  }
  return tokens;
}

/// Computes k-gram fingerprints for [tokens]: window `i` covers tokens
/// `i` through `i + k - 1` (inclusive). Returns `n - k + 1` grams; empty
/// when `n < k` (a clone of at least k tokens cannot exist).
///
/// Hashing is two-level: each token's lexeme is hashed once, then each
/// window folds its tokens' hashes as 8-byte big-endian values. Per-token
/// hashing makes token boundaries unambiguous (no separator injection),
/// and the fixed-width fold keeps the per-file cost at O(n*k) cheap
/// integer ops (PLAN section 7 performance budget) while staying
/// collision-safe at 64 bits.
List<int> computeGrams(List<SourceToken> tokens, int k) {
  if (k < 1) {
    throw ArgumentError.value(k, 'k', 'must be >= 1');
  }
  final n = tokens.length;
  if (n < k) return const <int>[];
  final tokenHashes = List<int>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    tokenHashes[i] = stableHash(tokens[i].lexeme);
  }
  final grams = List<int>.filled(n - k + 1, 0);
  for (var start = 0; start <= n - k; start++) {
    var hash = _fnvBasis;
    for (var j = start; j < start + k; j++) {
      for (var shift = 56; shift >= 0; shift -= 8) {
        hash = (hash ^ ((tokenHashes[j] >> shift) & 0xff)) * _fnvPrime;
      }
    }
    grams[start] = hash;
  }
  return grams;
}
