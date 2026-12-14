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
/// segments (from trailing/duplicate slashes) are ignored.
bool scopeMatches(String pattern, String slashPath) {
  final normalized = pattern.replaceAll(r'\', '/');
  final patternSegments = _segments(normalized);
  if (patternSegments.isEmpty) return false;
  final pathSegments = _segments(slashPath);
  if (!normalized.contains('*') && !normalized.contains('?')) {
    return _matchesPrefix(patternSegments, pathSegments);
  }
  return _matchesGlob(patternSegments, pathSegments, 0, 0);
}

List<String> _segments(String path) =>
    path.split('/').where((segment) => segment.isNotEmpty).toList();

bool _matchesPrefix(List<String> pattern, List<String> path) {
  if (pattern.length > path.length) return false;
  for (var i = 0; i < pattern.length; i++) {
    if (pattern[i] != path[i]) return false;
  }
  return true;
}

/// Segment-wise glob match starting at [patternIndex]/[pathIndex].
bool _matchesGlob(List<String> pattern, List<String> path, int pi, int si) {
  while (pi < pattern.length && si < path.length) {
    if (pattern[pi] == '**') {
      // Consume zero or more path segments, then retry the tail.
      for (var skip = si; skip <= path.length; skip++) {
        if (_matchesGlob(pattern, path, pi + 1, skip)) return true;
      }
      return false;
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

/// Single-segment wildcard match: `*` = any run of characters, `?` =
/// exactly one character. Iterative with star backtracking.
bool _matchesSegment(String pattern, String input) {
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
