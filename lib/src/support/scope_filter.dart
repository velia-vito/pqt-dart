/// Pattern matching for the pqt_dart.yaml `paths`/`exclude` scope keys.
///
/// A pattern is matched against a file's path RELATIVE to the analyzed
/// package's root, slash-normalized (the caller normalizes; backslashes
/// inside the PATTERN are tolerated here). Two pattern kinds:
///
/// * **Prefix** (no `*` and no `?`): segment-boundary prefix match —
///   `'lib'` selects everything under `lib/` but never `libx/` or
///   `mylib/`. A pattern longer than the path can never match.
/// * **Glob** (contains `*` or `?`): segment-wise glob — `**` spans zero
///   or more path segments, `*` matches any run of characters INSIDE one
///   segment, `?` exactly one. `'**/*.g.dart'` matches `foo.g.dart` and
///   `lib/gen/foo.g.dart`; `'*'` never matches a nested path.
///
/// Matching is case-sensitive; the empty pattern matches nothing; empty
/// and `.` segments (from trailing/duplicate slashes or `./`-relative
/// prefixes) are ignored.
bool scopeMatches(String pattern, String slashPath) {
  final normalized = pattern.replaceAll(r'\', '/');
  final patternSegments = _segments(normalized);
  if (patternSegments.isEmpty) return false;
  final pathSegments = _segments(slashPath);
  if (!normalized.contains('*') && !normalized.contains('?')) {
    return _matchesPrefix(patternSegments, pathSegments);
  }
  // The memo starts empty per call: (pi, si) keys index THIS path's
  // segments, so recorded failures never carry across paths.
  return _matchesGlob(patternSegments, pathSegments, 0, 0, {});
}

/// Splits [path] on `/`, dropping empty segments (from leading,
/// trailing, or duplicated slashes) and `.` segments (self-relative
/// path components such as the `./` prefix of `'./lib'`).
List<String> _segments(
  /// The slash-normalized path to split.
  String path,
) => path
    .split('/')
    .where(
      (
        /// One candidate segment; empty or `.` candidates are dropped.
        segment,
      ) => segment.isNotEmpty && segment != '.',
    )
    .toList();

/// Strict segment-wise prefix match: every pattern segment must equal
/// the corresponding path segment. A pattern longer than the path can
/// never match.
bool _matchesPrefix(
  /// Pattern segments (no glob wildcards).
  List<String> pattern,

  /// Slash-split path segments.
  List<String> path,
) {
  if (pattern.length > path.length) return false;
  for (var i = 0; i < pattern.length; i++) {
    if (pattern[i] != path[i]) return false;
  }
  return true;
}

/// Segment-wise glob match starting at [patternIndex]/[pathIndex].
///
/// [failed] memoizes (pi, si) pairs already proven NOT to match: the
/// subproblem "does `pattern[pi..]` match `path[si..]`?" is a pure
/// function of those indices (both lists are immutable here), and `**`
/// recursion strictly advances pi, so an in-flight pair never re-enters
/// itself. Repeated `**` segments would otherwise re-walk the same
/// suffixes exponentially.
bool _matchesGlob(
  /// Pattern segments; `**` spans zero or more path segments.
  List<String> pattern,

  /// Slash-split path segments being matched.
  List<String> path,

  /// Index of the next unconsumed pattern segment.
  int pi,

  /// Index of the next unconsumed path segment.
  int si,

  /// Memoized (pi, si) pairs that failed to match, keyed
  /// `pi * (path.length + 1) + si` (si ranges over `0..path.length`).
  Set<int> failed,
) {
  final key = pi * (path.length + 1) + si;
  if (failed.contains(key)) return false;
  final matched = _globFrom(pattern, path, pi, si, failed);
  if (!matched) failed.add(key);
  return matched;
}

/// The raw segment-wise glob recursion: does `pattern[pi..]` match
/// `path[si..]`? [failed] is threaded for the memoized entry point
/// [_matchesGlob], which every recursive step routes back through.
bool _globFrom(
  /// Pattern segments; `**` spans zero or more path segments.
  List<String> pattern,

  /// Slash-split path segments being matched.
  List<String> path,

  /// Index of the next unconsumed pattern segment.
  int pi,

  /// Index of the next unconsumed path segment.
  int si,

  /// The memo of [_matchesGlob]; recursive steps re-enter it there.
  Set<int> failed,
) {
  while (pi < pattern.length && si < path.length) {
    if (pattern[pi] == '**') {
      // Consume zero or more path segments, then retry the tail.
      return _expandDoubleStar(pattern, path, pi, si, failed);
    }
    if (!_matchesSegment(pattern[pi], path[si])) return false;
    pi++;
    si++;
  }
  // A trailing `**` may match zero segments; everything else must be
  // consumed exactly.
  while (pi < pattern.length && pattern[pi] == '**') {
    pi++;
  }
  return pi == pattern.length && si == path.length;
}

/// Expands one `**` pattern segment at [pi]: consumes zero or more path
/// segments from [si] onward and retries the pattern tail from each
/// candidate position, returning whether any retry matched. [failed] is
/// threaded for the memoized entry point [_matchesGlob], which every
/// retry routes back through.
bool _expandDoubleStar(
  /// Pattern segments; `**` spans zero or more path segments.
  List<String> pattern,

  /// Slash-split path segments being matched.
  List<String> path,

  /// Index of the `**` pattern segment being expanded.
  int pi,

  /// Index of the first candidate path segment `**` may consume.
  int si,

  /// The memo of [_matchesGlob]; retries re-enter it there.
  Set<int> failed,
) {
  for (var skip = si; skip <= path.length; skip++) {
    if (_matchesGlob(pattern, path, pi + 1, skip, failed)) return true;
  }
  return false;
}

/// Single-segment wildcard match: `*` = any run of characters, `?` =
/// exactly one character. Iterative with star backtracking.
bool _matchesSegment(
  /// The single-segment pattern, possibly containing `*`/`?` wildcards.
  String pattern,

  /// The single path segment to test against [pattern].
  String input,
) {
  var p = 0;
  var s = 0;
  var star = -1;
  var mark = 0;
  while (s < input.length) {
    if (p < pattern.length && (pattern[p] == '?' || pattern[p] == input[s])) {
      p++;
      s++;
    } else if (p < pattern.length && pattern[p] == '*') {
      star = p;
      mark = s;
      p++;
    } else if (star != -1) {
      p = star + 1;
      s = ++mark;
    } else {
      return false;
    }
  }
  while (p < pattern.length && pattern[p] == '*') {
    p++;
  }
  return p == pattern.length;
}
