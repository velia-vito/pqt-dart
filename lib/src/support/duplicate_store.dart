import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;

import 'fingerprint.dart';

/// The on-disk fingerprint cache for one project root.
///
/// Layout: `<root>/.pqt-cache/entries/<hash>.json` — one small JSON entry
/// per file (gitignored; PLAN section 2). Per-file entries keep rewrites
/// small: rewriting one whole-project file per analyzed file would blow
/// the PLAN section 7 budget on large projects. An entry stores the file
/// path, the `min_tokens` the fingerprint was computed with, the content
/// hash, the file stat (mtime + size), and the k-gram fingerprints.
///
/// Lifecycle (mirrors the config store): lazy load once per root per
/// session; every load rescans stale entries — stat mismatch re-reads the
/// file, and a content-hash mismatch or a `min_tokens` change triggers
/// parse-only re-tokenization via `parseString` ("only changed files
/// re-tokenized", PLAN section 2). Missing/deleted files drop their
/// entries; corrupt entry files are deleted (self-heal). Write failures
/// (locked target, read-only directory) degrade to in-memory-only:
/// diagnostics stay correct, persistence is best-effort.
class DuplicateStore {
  /// The cache directory name at the project root.
  static const String cacheDirName = '.pqt-cache';

  /// The entry directory name inside [cacheDirName].
  static const String entriesDirName = 'entries';

  final String rootPath;

  final Map<String, _Entry> _entries = {};
  final Map<int, int> _index = {};
  bool _loaded = false;
  int _loadedMinTokens = 0;

  /// Creates a store for the project rooted at [rootPath].
  DuplicateStore(this.rootPath);

  Directory get _cacheDir => Directory(p.join(rootPath, cacheDirName));

  Directory get _entriesDir =>
      Directory(p.join(_cacheDir.path, entriesDirName));

  /// Loads once per root per session; reloads when [minTokens] changes
  /// (fingerprints are k-gram hashes: a different k invalidates them).
  ///
  /// Rescans stale entries. [exceptPath] skips the rescan of the file the
  /// caller is about to refresh via [recordFile] — that file's tokens are
  /// already in hand from the analyzer, so rescanning it would double the
  /// parse work.
  void ensureLoaded({required int minTokens, String? exceptPath}) {
    if (_loaded && _loadedMinTokens == minTokens) return;
    _loaded = true;
    _loadedMinTokens = minTokens;
    _entries.clear();
    _index.clear();
    _loadEntries(minTokens, exceptPath);
  }

  /// Records [tokens] as the fingerprint of [path] under [minTokens].
  ///
  /// [content], when provided, keys the unchanged-file check: an entry
  /// with the same content hash and `min_tokens` is a no-op (no rewrite).
  /// Without [content] the check degrades to "always rewrite" (safe
  /// default). Index updates are in-memory and always applied; the
  /// on-disk write is best-effort (failures degrade, never throw).
  void recordFile({
    required String path,
    required List<SourceToken> tokens,
    required int minTokens,
    String? content,
  }) {
    if (!_loaded) ensureLoaded(minTokens: minTokens, exceptPath: path);
    final contentHash = content == null ? null : stableHash(content);
    final existing = _entries[path];
    if (existing != null &&
        contentHash != null &&
        existing.contentHash == contentHash &&
        existing.minTokens == minTokens) {
      return; // unchanged content: nothing to do
    }
    final grams = computeGrams(tokens, minTokens);
    _removeFromIndex(existing?.grams);
    _addToIndex(grams);
    final entry = _Entry(
      path: path,
      minTokens: minTokens,
      contentHash: contentHash,
      mtimeMs: _mtimeMs(path),
      size: _size(path),
      grams: grams,
    );
    _entries[path] = entry;
    _writeEntry(entry);
  }

  /// The number of recorded files whose fingerprints include [gram].
  ///
  /// A file counts once even when it contains [gram] multiple times —
  /// in-file repeats are the duplication rule's own-count business, not
  /// the store's.
  int fileCountFor(int gram) => _index[gram] ?? 0;

  // Cache problems must never crash analysis: degradation is intentional.
  // ignore: pqt_dart/pqt_swallowed_errors
  void _loadEntries(int minTokens, String? exceptPath) {
    if (!_entriesDir.existsSync()) return;
    final List<File> files;
    try {
      files = _entriesDir.listSync().whereType<File>().toList();
    } on FileSystemException {
      return; // unreadable directory: degrade to empty
    }
    for (final file in files) {
      _Entry? entry;
      try {
        entry = _Entry.tryParse(file.readAsStringSync());
      } catch (_) {
        entry = null;
      }
      if (entry == null) {
        _deleteQuietly(file); // corrupt: self-heal
        continue;
      }
      if (!File(entry.path).existsSync()) {
        _deleteQuietly(file); // deleted: drop the orphan
        continue;
      }
      if (entry.path == exceptPath) {
        // The caller refreshes this file via recordFile.
        _entries[entry.path] = entry;
        continue;
      }
      if (entry.minTokens != minTokens) {
        final rescanned = _rescan(entry.path, minTokens);
        if (rescanned != null) {
          _entries[entry.path] = rescanned;
        }
        continue;
      }
      final mtime = _mtimeMs(entry.path);
      final size = _size(entry.path);
      if (mtime != null &&
          size != null &&
          mtime == entry.mtimeMs &&
          size == entry.size) {
        // Stat matches: trust the cache.
        _entries[entry.path] = entry;
        continue;
      }
      // Stat differs (or is unavailable): verify by content hash.
      final content = _readQuietly(entry.path);
      if (content == null) {
        _deleteQuietly(file); // unreadable: drop
        continue;
      }
      if (stableHash(content) == entry.contentHash) {
        // Same content, new stat (e.g. a touch): refresh the stat only.
        final refreshed = entry.withStat(mtime, size);
        _entries[entry.path] = refreshed;
        _writeEntry(refreshed);
      } else {
        final rescanned = _rescan(entry.path, minTokens, content: content);
        if (rescanned != null) {
          _entries[entry.path] = rescanned;
        } else {
          _deleteQuietly(file); // unparseable: drop
        }
      }
    }
    // Build the index from surviving entries.
    for (final entry in _entries.values) {
      _addToIndex(entry.grams);
    }
  }

  /// Re-tokenizes [path] (parse-only) under [minTokens]; returns null
  /// (and leaves the caller to drop the entry) when unreadable or
  /// unparseable.
  _Entry? _rescan(String path, int minTokens, {String? content}) {
    final text = content ?? _readQuietly(path);
    if (text == null) return null;
    final tokens = _parse(text, path);
    if (tokens == null) return null;
    return _Entry(
      path: path,
      minTokens: minTokens,
      contentHash: stableHash(text),
      mtimeMs: _mtimeMs(path),
      size: _size(path),
      grams: computeGrams(tokens, minTokens),
    );
  }

  // Unparseable content degrades to null (the caller treats it as "no
  // fingerprint"): never crash the analysis.
  // ignore: pqt_dart/pqt_swallowed_errors
  static List<SourceToken>? _parse(String content, String path) {
    try {
      final result = parseString(
        content: content,
        path: path,
        // Broken input must not crash the plugin: parse-only recovery
        // keeps the token chain sane (family precedent).
        throwIfDiagnostics: false,
      );
      return extractTokens(result.unit);
    } catch (_) {
      return null;
    }
  }

  void _addToIndex(List<int> grams) {
    for (final g in grams.toSet()) {
      _index[g] = (_index[g] ?? 0) + 1;
    }
  }

  void _removeFromIndex(List<int>? grams) {
    if (grams == null) return;
    for (final g in grams.toSet()) {
      final count = _index[g]! - 1;
      if (count <= 0) {
        _index.remove(g);
      } else {
        _index[g] = count;
      }
    }
  }

  File _entryFileFor(String path) {
    return File(p.join(_entriesDir.path, '${_pathHash(path)}.json'));
  }

  /// Hash-based entry file name: safe for paths with spaces, unicode, `#`
  /// and friends (PLAN section 7). The entry's real path lives inside the
  /// JSON. A 64-bit collision would overwrite one entry with another —
  /// astronomically unlikely and self-healing (both files re-record when
  /// next analyzed).
  static String _pathHash(String path) {
    // canonicalize: absolute + normalized separators, no filesystem
    // access. Case-only renames leave an orphan entry that the
    // load-time existence check drops.
    return stableHash(p.canonicalize(path)).toUnsigned(64).toRadixString(16);
  }

  // A locked/read-only cache target degrades to in-memory-only (the old
  // entry survives; the next load converges via rescan).
  // ignore: pqt_dart/pqt_swallowed_errors
  void _writeEntry(_Entry entry) {
    final file = _entryFileFor(entry.path);
    final tmp = File('${file.path}.tmp');
    try {
      file.parent.createSync(recursive: true);
      tmp.writeAsStringSync(jsonEncode(entry.toJson()));
      // tmp+rename: readers see the old or the new entry, never a partial
      // one (probe-verified on Windows). A locked target throws — caught
      // below; the old entry survives and the next load converges via
      // rescan.
      tmp.renameSync(file.path);
    } catch (_) {
      // Locked / read-only / ...: degrade to in-memory-only.
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {
        // Nothing sane to do.
      }
    }
  }

  static int? _mtimeMs(String path) {
    try {
      return File(path).lastModifiedSync().millisecondsSinceEpoch;
    } on FileSystemException {
      return null;
    }
  }

  static int? _size(String path) {
    try {
      return File(path).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  static String? _readQuietly(String path) {
    try {
      // Explicit UTF-8 with lenient decoding: non-UTF8 bytes (PLAN
      // section 7) become replacement characters instead of throwing;
      // the fingerprint stays deterministic.
      return utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return null;
    }
  }

  // Best-effort delete: the self-heal is opportunistic.
  // ignore: pqt_dart/pqt_swallowed_errors
  static void _deleteQuietly(File file) {
    try {
      file.deleteSync();
    } on FileSystemException {
      // Nothing sane to do.
    }
  }
}

/// Process-wide stores, one per project root (mirrors the config store).
final Map<String, DuplicateStore> _duplicateStores = {};

/// Returns the [DuplicateStore] for [rootPath], creating it on first use.
DuplicateStore duplicateStoreFor(String rootPath) =>
    _duplicateStores.putIfAbsent(rootPath, () => DuplicateStore(rootPath));

/// One file's fingerprint record, as stored in `.pqt-cache/entries/`.
class _Entry {
  final String path;
  final int minTokens;
  final int? contentHash;
  final int? mtimeMs;
  final int? size;
  final List<int> grams;

  _Entry({
    required this.path,
    required this.minTokens,
    required this.contentHash,
    required this.mtimeMs,
    required this.size,
    required this.grams,
  });

  /// Parses an entry file; returns null when the JSON is corrupt or a
  /// field has the wrong shape (self-heal: the caller deletes the file).
  static _Entry? tryParse(String jsonText) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map<String, dynamic>) return null;
      final path = decoded['path'];
      final minTokens = decoded['minTokens'];
      final contentHash = decoded['contentHash'];
      final mtimeMs = decoded['mtimeMs'];
      final size = decoded['size'];
      final grams = decoded['grams'];
      if (path is! String || path.isEmpty) return null;
      if (minTokens is! int || minTokens < 1) return null;
      if (contentHash != null && contentHash is! int) return null;
      if (mtimeMs != null && mtimeMs is! int) return null;
      if (size != null && size is! int) return null;
      if (grams is! List) return null;
      for (final g in grams) {
        if (g is! int) return null;
      }
      return _Entry(
        path: path,
        minTokens: minTokens,
        contentHash: contentHash as int?,
        mtimeMs: mtimeMs as int?,
        size: size as int?,
        grams: grams.cast<int>(),
      );
    } on Exception {
      return null;
    }
  }

  Map<String, Object?> toJson() => {
    'path': path,
    'minTokens': minTokens,
    'contentHash': contentHash,
    'mtimeMs': mtimeMs,
    'size': size,
    'grams': grams,
  };

  _Entry withStat(int? mtimeMs, int? size) => _Entry(
    path: path,
    minTokens: minTokens,
    contentHash: contentHash,
    mtimeMs: mtimeMs,
    size: size,
    grams: grams,
  );
}
