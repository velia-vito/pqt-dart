import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'fingerprint.dart';
import 'scope_filter.dart';

/// Whether the file at a path is in the scope of the settings.
typedef InScopePredicate = bool Function(String path);

/// What is known about one file: its [comparableGrams] for a length, and its
/// state when they were computed.
typedef _Entry = ({
  String path,
  int minTokens,
  int? contentHash,
  int? mtimeMs,
  int? size,
  List<int> grams,
});

/// Knows the fingerprints of all files of a package, to find code that several
/// of them have.
///
/// They are kept in `.pqt-cache/entries/` at the root, one file for each, so
/// that only changed files are read again. A file counts as unchanged when its
/// time and size are the same, or else its content. Entries of deleted files,
/// of files out of scope, and damaged ones are dropped. If nothing can be
/// written there, everything works from memory.
class DuplicateStore {
  /// Root of the package.
  final String rootPath;

  /// What is known, by [_keyOf] the file.
  final Map<String, _Entry> _entries = {};

  /// In how many files each gram is.
  final Map<int, int> _counts = {};

  /// The length that [_entries] are for, or 0 if nothing is loaded.
  int _minTokens = 0;

  /// Whether the package was searched for files without an entry.
  bool _isComplete = false;

  /// When stale entries were last looked for.
  DateTime _prunedAt = DateTime.now();

  /// Creates a store for the package at [rootPath].
  DuplicateStore(this.rootPath);

  /// Loads what is known, once per session and [minTokens], and with [inScope]
  /// also reads the files in scope that are not known yet.
  ///
  /// The file at [exceptPath] is not read: the caller is about to record it.
  /// Later calls look for stale entries from time to time, and always with
  /// [forcePrune].
  void ensureLoaded({
    required int minTokens,
    String? exceptPath,
    InScopePredicate? inScope,
    bool forcePrune = false,
  }) {
    final except = exceptPath == null ? null : _keyOf(exceptPath);
    final now = DateTime.now();
    if (_minTokens != minTokens) {
      _minTokens = minTokens;
      _isComplete = false;
      _prunedAt = now;
      _entries.clear();
      _counts.clear();
      _entryFiles(rootPath).forEach((file) => _restore(file, except, inScope));
    } else if (forcePrune || now.difference(_prunedAt) >= _pruneInterval) {
      _prunedAt = now;
      _entries.values
          .map((entry) => entry.path)
          .where((path) => !_isWanted(path, inScope))
          .toList()
          .forEach(evictFile);
    }
    if (inScope == null || _isComplete) return;
    _isComplete = true;
    _dartFilesIn(rootPath)
        .where((path) => _keyOf(path) != except && inScope(path))
        .where((path) => !_entries.containsKey(_keyOf(path)))
        .map((path) => _scan(path, minTokens))
        .nonNulls
        .where((entry) => entry.grams.isNotEmpty)
        .forEach(_keep);
  }

  /// Takes over what [file] of the cache says, if it still holds, or reads the
  /// source again. Without a use for it, [file] is deleted.
  void _restore(
    /// A file of the cache.
    File file,

    /// Key of the source that is not to be read.
    String? except,

    /// Which sources are wanted.
    InScopePredicate? inScope,
  ) {
    final entry = _decode(_quietly(file.readAsStringSync) ?? '');
    if (entry == null || !_isWanted(entry.path, inScope)) {
      _quietly(file.deleteSync);
      return;
    }
    final isCurrent = entry.minTokens == _minTokens;
    if (_keyOf(entry.path) == except || isCurrent && _isUntouched(entry)) {
      _keep(entry, isNew: false);
      return;
    }
    final updated = _refresh(entry, _minTokens);
    updated == null ? _quietly(file.deleteSync) : _keep(updated);
  }

  /// Records the analyzed file at [path] with its [tokens]. Nothing happens if
  /// its [content] is known.
  void recordFile({
    required String path,
    required List<SourceToken> tokens,
    required int minTokens,
    String? content,
  }) {
    if (_minTokens == 0) ensureLoaded(minTokens: minTokens, exceptPath: path);
    final known = _entries[_keyOf(path)];
    if (known != null &&
        content != null &&
        known.minTokens == minTokens &&
        known.contentHash == stableHash(content)) {
      return;
    }
    final grams = comparableGrams(tokens, minTokens);
    _keep(_entryOf(path, content, minTokens, grams));
  }

  /// Forgets the file at [path], in memory and in the cache.
  void evictFile(String path) {
    _count(_entries.remove(_keyOf(path)), -1);
    _quietly(_entryFile(rootPath, path).deleteSync);
  }

  /// In how many files [gram] is.
  int fileCountFor(int gram) => _counts[gram] ?? 0;

  /// Paths of the files that [gram] is in.
  Set<String> filesFor(int gram) => {
    for (final entry in _entries.values)
      if (entry.grams.contains(gram)) entry.path,
  };

  /// Puts [entry] in the place of an older one, and into the cache if it
  /// [isNew].
  void _keep(
    /// What is known now.
    _Entry entry, {

    /// Whether the cache does not have it yet.
    bool isNew = true,
  }) {
    final key = _keyOf(entry.path);
    _count(_entries[key], -1);
    _count(entry, 1);
    _entries[key] = entry;
    if (isNew) _save(_entryFile(rootPath, entry.path), entry);
  }

  /// Adds [change] to the number of files for each gram of [entry].
  void _count(
    /// The entry that comes or goes.
    _Entry? entry,

    /// 1 or -1.
    int change,
  ) {
    for (final gram in {...?entry?.grams}) {
      final count = fileCountFor(gram) + change;
      count > 0 ? _counts[gram] = count : _counts.remove(gram);
    }
  }
}

/// The store of each package, by its root.
final Map<String, DuplicateStore> _stores = {};

/// The store for the package at [rootPath], the same one for all rules.
DuplicateStore duplicateStoreFor(String rootPath) =>
    _stores.putIfAbsent(rootPath, () => DuplicateStore(rootPath));

/// How often a store looks for stale entries.
const Duration _pruneInterval = Duration(seconds: 5);

/// Folders that are not searched for sources.
const Set<String> _skippedFolders = <String>{
  '.dart_tool',
  '.pqt-cache',
  '.git',
  '.worktrees',
  'build',
};

/// Calls [access], and returns null if the file system refuses.
T? _quietly<T>(
  /// Reads, writes or deletes something.
  T Function() access,
) {
  try {
    return access();
  } on FileSystemException {
    return null;
  }
}

/// Whether the source at [path] exists and is in scope.
bool _isWanted(
  /// Path of a source.
  String path,

  /// The scope, if it matters.
  InScopePredicate? inScope,
) => File(path).existsSync() && (inScope == null || inScope(path));

/// Whether the source of [entry] has the same time and size as back then.
bool _isUntouched(
  /// What is known about it.
  _Entry entry,
) {
  final (mtimeMs, size) = _stateOf(entry.path);
  return mtimeMs != null && mtimeMs == entry.mtimeMs && size == entry.size;
}

/// A name for the file at [path] that is the same however it is written.
String _keyOf(
  /// Path of a source.
  String path,
) {
  final canonical = p.canonicalize(path);
  return Platform.isWindows ? canonical.toLowerCase() : canonical;
}

/// The files of the cache of the package at [rootPath].
List<File> _entryFiles(
  /// Root of the package.
  String rootPath,
) =>
    _quietly(
      () =>
          _entryFile(rootPath, '').parent.listSync().whereType<File>().toList(),
    ) ??
    const [];

/// The file of the cache for the source at [path].
File _entryFile(
  /// Root of the package.
  String rootPath,

  /// Path of the source.
  String path,
) {
  const hex = (bits: 63, radix: 16, digits: 16);
  final hash = stableHash(_keyOf(path))
      .toUnsigned(hex.bits)
      .toRadixString(hex.radix);
  final name = '${hash.padLeft(hex.digits, '0')}.json';
  return File(p.join(rootPath, '.pqt-cache', 'entries', name));
}

/// Paths of the sources of the package at [rootPath], without those that the
/// analyzer is told to leave out.
List<String> _dartFilesIn(
  /// Root of the package.
  String rootPath,
) {
  final excluded = _analyzerExcludes(rootPath);
  return [
    for (final path in _walk(Directory(rootPath)))
      if (!excluded.any(
        (pattern) => scopeMatches(
          pattern,
          p.relative(path, from: rootPath).replaceAll(r'\', '/'),
        ),
      ))
        path,
  ];
}

/// Paths of the sources in [folder] and below, but not in other packages.
Iterable<String> _walk(
  /// The folder to search.
  Directory folder,
) sync* {
  final found = _quietly(() => folder.listSync(followLinks: false));
  for (final entity in found ?? const <FileSystemEntity>[]) {
    if (entity is File && entity.path.endsWith('.dart')) yield entity.path;
    if (entity is Directory &&
        !_skippedFolders.contains(p.basename(entity.path)) &&
        !File(p.join(entity.path, 'pubspec.yaml')).existsSync()) {
      yield* _walk(entity);
    }
  }
}

/// The patterns under `analyzer: exclude:` in `analysis_options.yaml`.
List<String> _analyzerExcludes(
  /// Root of the package.
  String rootPath,
) {
  final content = _contentOf(p.join(rootPath, 'analysis_options.yaml'));
  try {
    if (loadYaml(content ?? '') case {
      'analyzer': {'exclude': final List<Object?> patterns},
    }) {
      return patterns.whereType<String>().toList();
    }
  } on YamlException {
    // The analyzer reports it.
  }
  return const [];
}

/// The text of the file at [path]. Bytes that are no text are replaced, so that
/// the fingerprint is the same every time.
String? _contentOf(
  /// Path of a file.
  String path,
) => _quietly(
  () => utf8.decode(File(path).readAsBytesSync(), allowMalformed: true),
);

/// When the file at [path] was changed, and its size.
(int?, int?) _stateOf(
  /// Path of a source.
  String path,
) {
  final file = File(path);
  return (
    _quietly(file.lastModifiedSync)?.millisecondsSinceEpoch,
    _quietly(file.lengthSync),
  );
}

/// The entry for the source at [path] as it is now.
_Entry _entryOf(
  /// Path of the source.
  String path,

  /// Its text, if it is known.
  String? content,

  /// The length that [grams] are for.
  int minTokens,

  /// Its fingerprints.
  List<int> grams,
) {
  final (mtimeMs, size) = _stateOf(path);
  return (
    path: path,
    minTokens: minTokens,
    contentHash: content == null ? null : stableHash(content),
    mtimeMs: mtimeMs,
    size: size,
    grams: grams,
  );
}

/// Brings [entry] up to date. If only the time of the source has changed, its
/// fingerprints still hold.
_Entry? _refresh(
  /// What was known.
  _Entry entry,

  /// The length to have fingerprints for.
  int minTokens,
) {
  final content = _contentOf(entry.path);
  if (content == null) return null;
  return entry.minTokens == minTokens &&
          entry.contentHash == stableHash(content)
      ? _entryOf(entry.path, content, minTokens, entry.grams)
      : _scan(entry.path, minTokens, content);
}

/// Reads the source at [path]. Mistakes in it do not matter.
_Entry? _scan(
  /// Path of the source.
  String path,

  /// The length to compute fingerprints for.
  int minTokens, [

  /// Its text, if it is known.
  String? known,
]) {
  final content = known ?? _contentOf(path);
  if (content == null) return null;
  final parsed = parseString(
    content: content,
    path: path,
    throwIfDiagnostics: false,
  );
  final grams = comparableGrams(extractTokens(parsed.unit), minTokens);
  return _entryOf(path, content, minTokens, grams);
}

/// Writes [entry] to [file]. It is renamed at the end, so that nobody reads half
/// of it.
void _save(
  /// A file of the cache.
  File file,

  /// What to write.
  _Entry entry,
) {
  final draft = File('${file.path}.tmp');
  final saved = _quietly(() {
    file.parent.createSync(recursive: true);
    draft.writeAsStringSync(
      jsonEncode({
        'formatVersion': fingerprintFormatVersion,
        'path': entry.path,
        'minTokens': entry.minTokens,
        'contentHash': entry.contentHash,
        'mtimeMs': entry.mtimeMs,
        'size': entry.size,
        'grams': entry.grams,
      }),
    );
    return draft.renameSync(file.path);
  });
  if (saved == null) _quietly(draft.deleteSync);
}

/// Reads what [_save] has written. Returns null for anything else, and for what
/// another version has written.
_Entry? _decode(
  /// Content of a file of the cache.
  String json,
) {
  try {
    if (jsonDecode(json)
        case {
          'formatVersion': fingerprintFormatVersion,
          'path': final String path,
          'minTokens': final int minTokens,
          'contentHash': final int? contentHash,
          'mtimeMs': final int? mtimeMs,
          'size': final int? size,
          'grams': final List<Object?> grams,
        }
        when path.isNotEmpty && grams.every((gram) => gram is int)) {
      return (
        path: path,
        minTokens: minTokens,
        contentHash: contentHash,
        mtimeMs: mtimeMs,
        size: size,
        grams: grams.cast<int>(),
      );
    }
  } on FormatException {
    // Damaged: the caller deletes it.
  }
  return null;
}
