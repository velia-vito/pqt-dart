/// Whether a `paths` or `exclude` [pattern] of the settings matches a file, by
/// its path in the package with `/` between the folders.
///
/// Without `*` and `?`, a pattern stands for a file or a whole folder: `lib`
/// matches everything in `lib/`, but nothing in `libx/`. Otherwise it has to
/// match the whole path, where `**` is any number of folders, `*` any part of a
/// name and `?` one letter: `**/*.g.dart` matches `a.g.dart` and
/// `lib/gen/a.g.dart`. Upper and lower case differ. Slashes that are doubled or
/// at an end do not matter, and neither does `./`.
bool scopeMatches(String pattern, String slashPath) {
  final parts = _partsOf(pattern.replaceAll(r'\', '/'));
  if (parts.isEmpty) return false;
  final isGlob = pattern.contains(RegExp('[*?]'));
  final path = _partsOf(slashPath).map((part) => '$part/').join();
  final wanted = parts.map(_expressionFor).join();
  return path.startsWith(RegExp(isGlob ? '$wanted\$' : wanted));
}

/// The folders and the file in [path].
Iterable<String> _partsOf(
  /// A path or pattern with `/` in it.
  String path,
) => path.split('/').where((part) => part.isNotEmpty && part != '.');

/// A regular expression for one [part] of a pattern and the slash behind it.
String _expressionFor(
  /// A name, possibly with wildcards.
  String part,
) => part == '**'
    ? '(?:[^/]+/)*'
    : '${RegExp.escape(part).replaceAll(r'\*', '[^/]*').replaceAll(r'\?', '[^/]')}/';
