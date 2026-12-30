import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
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

  /// Whether [lexeme] is a non-keyword IDENTIFIER. [computeGrams] never
  /// hashes the name itself, so renaming identifiers does not change
  /// a fingerprint; keywords, literals and punctuation keep their lexeme
  /// identity. Hand-built tokens default to false.
  final bool isIdentifier;

  /// Whether Dart, a supertype or a framework dictates this token, so that
  /// repeating it cannot be avoided (see [_ImposedCodeFinder]). Windows
  /// holding one are never compared. Hand-built tokens default to false.
  final bool isImposed;

  /// Creates a token fingerprint record.
  SourceToken(
    this.lexeme,
    this.offset,
    this.length, {

    /// Whether the token is a non-keyword identifier (see
    /// [isIdentifier]).
    this.isIdentifier = false,
  }) : isImposed = false;

  /// Copies [token], marking it as imposed (see [isImposed]).
  SourceToken.imposed(SourceToken token)
    : lexeme = token.lexeme,
      offset = token.offset,
      length = token.length,
      isIdentifier = token.isIdentifier,
      isImposed = true;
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
/// * 4 — never released.
/// * 5 — windows touching imposed code excluded as well (see
///   [isIgnoredWindow]); identifiers in windows without control flow hash by
///   order of first use instead of as one placeholder (see [computeGrams]).
const int fingerprintFormatVersion = 5;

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
/// synthetic tokens. EOF is excluded: its empty lexeme would otherwise act
/// as a constant token matching across every file. Directive ranges drop
/// out too: import/export lines are scope plumbing, not code shape — two
/// files whose bodies are identical but whose imports differ must
/// fingerprint identically, and a directive-only file must carry no grams.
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
    // against them), and synthetic tokens have no source position — one
    // merged skip for both.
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
  final finder = _ImposedCodeFinder();
  unit.accept(finder);
  return _markImposed(tokens, finder.ranges);
}

/// Returns [tokens] with those inside [ranges] marked as imposed.
List<SourceToken> _markImposed(
  /// Tokens in source order.
  List<SourceToken> tokens,

  /// Disjoint source ranges of imposed code, in source order.
  List<SourceRange> ranges,
) {
  final marked = <SourceToken>[];
  // Both lists are in source order, so one cursor does.
  var next = 0;
  for (final token in tokens) {
    while (next < ranges.length && ranges[next].end <= token.offset) {
      next++;
    }
    final isInside =
        next < ranges.length && ranges[next].offset <= token.offset;
    marked.add(isInside ? SourceToken.imposed(token) : token);
  }
  return marked;
}

/// Members that data types have to spell out by hand, because Dart has
/// nothing to derive them.
const Set<String> _dataMemberNames = <String>{
  '==',
  'hashCode',
  'toString',
  'toJson',
  'fromJson',
  'copyWith',
};

/// Collects the source ranges of code that no refactoring could remove, in
/// source order:
///
/// * what a data type consists of: enum values, fields without initializers,
///   constructors without a body, the [_dataMemberNames] and functions that
///   only copy such an object field by field;
/// * what a supertype or an interface asks for: the signature of an
///   `@override`, but not its body, and members without a body (`external`,
///   abstract);
/// * getters that only forward to another member.
class _ImposedCodeFinder extends RecursiveAstVisitor<void> {
  /// The ranges found so far; disjoint, since none of these nest.
  final List<SourceRange> ranges = <SourceRange>[];

  /// Records everything from the start of [node] to [end].
  void _add(
    /// The declaration that was visited.
    AstNode node,

    /// Offset just past the imposed part.
    int end,
  ) => ranges.add(SourceRange(node.offset, end - node.offset));

  /// Records enum values.
  @override
  void visitEnumConstantDeclaration(
    /// The visited enum value.
    EnumConstantDeclaration node,
  ) => _add(node, node.end);

  /// Records fields that have no initializer.
  @override
  void visitFieldDeclaration(
    /// The visited field declaration.
    FieldDeclaration node,
  ) {
    final isPlain = node.fields.variables.every(
      (
        /// One declared field.
        VariableDeclaration field,
      ) => field.initializer == null,
    );
    if (isPlain) _add(node, node.end);
  }

  /// Records constructors without a body, and `fromJson`.
  @override
  void visitConstructorDeclaration(
    /// The visited constructor.
    ConstructorDeclaration node,
  ) {
    if (node.body is EmptyFunctionBody ||
        _dataMemberNames.contains(node.name?.lexeme)) {
      _add(node, node.end);
    }
  }

  /// Records top-level functions without a body (`external`) and field
  /// copiers.
  @override
  void visitFunctionDeclaration(
    /// The visited function.
    FunctionDeclaration node,
  ) {
    final body = node.functionExpression.body;
    if (body is EmptyFunctionBody || _isFieldCopier(body)) {
      _add(node, node.end);
    }
  }

  /// Records imposed methods whole, and of other overrides the signature.
  @override
  void visitMethodDeclaration(
    /// The visited method, getter, setter or operator.
    MethodDeclaration node,
  ) {
    if (node.body is EmptyFunctionBody ||
        _dataMemberNames.contains(node.name.lexeme) ||
        _isForwardingGetter(node) ||
        _isFieldCopier(node.body)) {
      _add(node, node.end);
    } else if (_isOverride(node)) {
      _add(node, node.body.offset);
    }
  }
}

/// Whether [body] is a single call that mostly passes fields on under their
/// own names, such as `=> Note(id: note.id, text: note.text)`: a `copyWith`
/// by another name.
bool _isFieldCopier(
  /// The function body to classify.
  FunctionBody body,
) {
  if (body is! ExpressionFunctionBody) return false;
  final call = body.expression;
  if (call is! MethodInvocation && call is! InstanceCreationExpression) {
    return false;
  }
  final counter = _FieldCopyCounter();
  call.accept(counter);
  return counter.copied > counter.others;
}

/// Counts the named arguments that copy a field of the same name, and the
/// other named arguments.
class _FieldCopyCounter extends RecursiveAstVisitor<void> {
  /// Named arguments such as `id: note.id`.
  int copied = 0;

  /// All other named arguments.
  int others = 0;

  /// Counts [node] and the named arguments inside it.
  @override
  void visitNamedArgument(
    /// The visited argument.
    NamedArgument node,
  ) {
    final source = switch (node.argumentExpression) {
      PrefixedIdentifier(:final identifier) => identifier.name,
      PropertyAccess(:final propertyName) => propertyName.name,
      _ => null,
    };
    source == node.name.lexeme ? copied++ : others++;
    super.visitNamedArgument(node);
  }
}

/// Whether [node] is annotated with `@override`.
bool _isOverride(
  /// The method-like member to classify.
  MethodDeclaration node,
) => node.metadata.any(
  (
    /// One annotation of the member.
    Annotation annotation,
  ) => annotation.name.name == 'override',
);

/// Whether [node] is a getter that only names another member, such as
/// `get files => _state.files`.
bool _isForwardingGetter(
  /// The method-like member to classify.
  MethodDeclaration node,
) {
  final body = node.body;
  if (!node.isGetter || body is! ExpressionFunctionBody) return false;
  return switch (body.expression) {
    SimpleIdentifier() || PrefixedIdentifier() || PropertyAccess() => true,
    _ => false,
  };
}

/// Keywords of branches, loops and error handling, including the ones that
/// start a further arm, so that copied `case` arms are recognized without
/// their `switch`.
const Set<String> _controlFlowKeywords = <String>{
  'if',
  'else',
  'for',
  'while',
  'do',
  'switch',
  'case',
  'default',
  'try',
  'catch',
  'finally',
};

/// Whether [token] is a control-flow keyword.
bool _isControlFlow(
  /// The token to classify.
  SourceToken token,
) => !token.isIdentifier && _controlFlowKeywords.contains(token.lexeme);

/// Placeholder lexeme that IDENTIFIER tokens hash as (G1/P3) in windows
/// with control flow, and that numbered placeholders start with in the
/// others: renaming an identifier must not change the file's fingerprints.
/// The angle brackets are deliberately exotic so no real lexeme can collide.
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
/// IDENTIFIER names are never hashed (G1/P3): renaming identifiers must not
/// change fingerprints. How they are replaced depends on the window:
///
/// * With control flow, all of them hash as [_identifierPlaceholder]. The
///   branches and loops are a shape of their own, and the same ones over
///   other variables are still the same logic.
/// * Without, each hashes by the order of its first use in the window, so
///   that only a consistent renaming matches. Calls and assignments all look
///   alike; what makes them a copy is that the same names recur in the same
///   places.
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
  final ordinalHashes = [
    for (var i = 0; i < k; i++) stableHash('$_identifierPlaceholder$i'),
  ];
  final grams = List<int>.filled(n - k + 1, 0);
  var lastControlFlow = -1;
  for (var i = 0; i < n; i++) {
    if (_isControlFlow(tokens[i])) lastControlFlow = i;
    final start = i - k + 1;
    if (start < 0) continue;
    grams[start] = lastControlFlow >= start
        ? _foldWindow(tokenHashes, start, k)
        : _foldWindow(
            _renamedHashes(tokens, tokenHashes, ordinalHashes, start),
            0,
            k,
          );
  }
  return grams;
}

/// The hashes of the window beginning at [start], one per entry of
/// [ordinalHashes], with every identifier replaced by the hash of its order
/// of first use.
List<int> _renamedHashes(
  /// Tokens of the file.
  List<SourceToken> tokens,

  /// Pre-hashed values of [tokens].
  List<int> tokenHashes,

  /// Hashes standing for the first, second, ... distinct identifier.
  List<int> ordinalHashes,

  /// Index of the window's first token.
  int start,
) {
  final ordinals = <String, int>{};
  return [
    for (var i = start; i < start + ordinalHashes.length; i++)
      tokens[i].isIdentifier
          ? ordinalHashes[ordinals.putIfAbsent(
              tokens[i].lexeme,
              () => ordinals.length,
            )]
          : tokenHashes[i],
  ];
}

/// Normalized key for [token] used in fingerprinting and uniformity checks.
String _normalizedLexeme(
  /// Token whose normalized fingerprint key is computed.
  SourceToken token,
) => token.isIdentifier ? _identifierPlaceholder : token.lexeme;

/// Maximum repeating cycle length treated as a uniform boilerplate window
/// (e.g. `enumValue,` = 2, `final String x;` = 4, `required this.x,` = 5,
/// alternating `final String a; final String? b;` = 9).
const int _maxRepetitivePeriod = 12;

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

/// Whether the [k]-token window starting at [start] is left out of every
/// comparison: it touches imposed code ([SourceToken.isImposed]) or is uniform ([isRepetitiveWindow]).
bool isIgnoredWindow(List<SourceToken> tokens, int start, int k) {
  final end = start + k < tokens.length ? start + k : tokens.length;
  for (var i = start; i < end; i++) {
    if (tokens[i].isImposed) return true;
  }
  return isRepetitiveWindow(tokens, start, k);
}

/// Returns the k-gram hashes of [tokens] that may be compared with other
/// windows, which excludes every [isIgnoredWindow].
List<int> comparableGrams(List<SourceToken> tokens, int k) {
  final grams = computeGrams(tokens, k);
  return [
    for (var i = 0; i < grams.length; i++)
      if (!isIgnoredWindow(tokens, i, k)) grams[i],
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
