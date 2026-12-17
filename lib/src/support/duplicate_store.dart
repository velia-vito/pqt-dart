import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;

import 'fingerprint.dart';

/// Scope predicate for store loads: true when the [String] argument —
/// an absolute file path — sits inside the caller's current scope
/// (`paths` / `exclude`); see [DuplicateStore.ensureLoaded].
///
/// A typedef rather than an inline function type: the analyzer does not
/// associate doc comments with inline function-typed parameters, so the
/// doc_comment gate could never be satisfied on such a parameter
/// (family precedent: `_AwaitSink`, `_CatchSink`).
typedef InScopePredicate = bool Function(String);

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

  /// Loaded fingerprint entries, keyed by [_canonicalKey] of the file
  /// path (case-folded on Windows: `Lib/A.dart` and `lib/a.dart` are
  /// one file there, so they share one entry).
  final Map<String, _Entry> _entries = {};

  /// Inverted index: k-gram hash → number of files containing it.
  final Map<int, int> _index = {};

  /// Whether this session has loaded the store at least once.
  bool _loaded = false;

  /// The `min_tokens` the current load used; a change forces a reload.
  int _loadedMinTokens = 0;

  /// Creates a store for the project rooted at [rootPath].
  DuplicateStore(this.rootPath);

  /// The cache directory at the project root.
  Directory get _cacheDir => Directory(p.join(rootPath, cacheDirName));

  /// The entry directory inside [cacheDirName].
  Directory get _entriesDir =>
      Directory(p.join(_cacheDir.path, entriesDirName));

  /// Loads once per root per session; reloads when [minTokens] changes
  /// (fingerprints are k-gram hashes: a different k invalidates them).
  ///
  /// Rescans stale entries. [exceptPath] skips the rescan of the file the
  /// caller is about to refresh via [recordFile] — that file's tokens are
  /// already in hand from the analyzer, so rescanning it would double the
  /// parse work.
  ///
  /// [inScope], when supplied, is consulted per loaded entry: an entry
  /// whose file sits outside the caller's current scope (`paths` /
  /// `exclude`) is dropped from memory AND deleted from disk — a file
  /// re-entering the scope re-tokenizes on the next analyze.
  void ensureLoaded({
    required int minTokens,
    String? exceptPath,
    InScopePredicate? inScope,
  }) {
    if (_loaded && _loadedMinTokens == minTokens) return;
    _loaded = true;
    _loadedMinTokens = minTokens;
    _entries.clear();
    _index.clear();
    _loadEntries(minTokens, exceptPath, inScope);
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
    final key = _canonicalKey(path);
    final existing = _entries[key];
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
    _entries[key] = entry;
    _writeEntry(entry);
  }

  /// Evicts [path]: drops its in-memory entry (and its index counts)
  /// and deletes the entry file from disk.
  ///
  /// The duplication rule calls this when a file's token count falls
  /// below `min_tokens` (T8 wiring): without eviction a stale
  /// fingerprint would keep counting toward cross-file matches after
  /// the file stopped being fingerprinted. Evicting an unrecorded path
  /// is a no-op beyond the idempotent disk delete.
  void evictFile(
    /// File path to evict from the store.
    String path,
  ) {
    final key = _canonicalKey(path);
    final existing = _entries.remove(key);
    if (existing != null) _removeFromIndex(existing.grams);
    _deleteQuietly(_entryFileFor(path));
  }

  /// The number of recorded files whose fingerprints include [gram].
  ///
  /// A file counts once even when it contains [gram] multiple times —
  /// in-file repeats are the duplication rule's own-count business, not
  /// the store's.
  int fileCountFor(int gram) => _index[gram] ?? 0;

  /// The paths of the recorded files whose fingerprints include [gram].
  ///
  /// The counterpart-file side of [fileCountFor]: WHICH files hold [gram]
  /// (not how many), for the duplication rule's cross-file region context
  /// (T8 wiring). A linear scan of the loaded entries: this is the
  /// message-rendering path — one query per distinct cross-file gram at
  /// report time — so the cost is immaterial and the store keeps its
  /// single-index shape (the inverted index counts; it does not name).
  Set<String> filesFor(int gram) => {
    for (final entry in _entries.values)
      if (entry.grams.contains(gram)) entry.path,
  };

  // Cache problems must never crash analysis: degradation is intentional.
  // ignore: pqt_dart/pqt_swallowed_errors
  /// Loads every entry file from disk, self-healing as it goes: corrupt
  /// or orphaned entries are dropped, stat mismatches are verified by
  /// content hash, and a changed `minTokens` re-tokenizes the file.
  void _loadEntries(
    /// The k-gram size fingerprints must match.
    int minTokens,

    /// Path whose rescan the caller handles itself (see [ensureLoaded]).
    String? exceptPath,

    /// Scope filter for loaded entries; null keeps everything
    /// (see [ensureLoaded]).
    InScopePredicate? inScope,
  ) {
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
      if (inScope != null && !inScope(entry.path)) {
        _deleteQuietly(file); // out of scope: drop
        continue;
      }
      if (exceptPath != null &&
          _canonicalKey(entry.path) == _canonicalKey(exceptPath)) {
        // The caller refreshes this file via recordFile.
        _entries[_canonicalKey(entry.path)] = entry;
        continue;
      }
      if (entry.minTokens != minTokens) {
        final rescanned = _rescan(entry.path, minTokens);
        if (rescanned != null) {
          _entries[_canonicalKey(entry.path)] = rescanned;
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
        _entries[_canonicalKey(entry.path)] = entry;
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
        _entries[_canonicalKey(entry.path)] = refreshed;
        _writeEntry(refreshed);
      } else {
        final rescanned = _rescan(entry.path, minTokens, content: content);
        if (rescanned != null) {
          _entries[_canonicalKey(entry.path)] = rescanned;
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
  _Entry? _rescan(
    /// File to re-tokenize from disk.
    String path,

    /// The k-gram size for the fresh fingerprints.
    int minTokens, {

    /// Pre-read content; skips the disk read when supplied.
    String? content,
  }) {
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
  /// Tokenizes [content] for duplicate detection; [path] only names the
  /// parse target. Unparseable content returns null (see above).
  static List<SourceToken>? _parse(
    /// Source text to tokenize.
    String content,

    /// Path the content came from; used for parse diagnostics only.
    String path,
  ) {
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

  /// Adds [grams] to the index; each distinct gram counts one file.
  void _addToIndex(
    /// k-grams of the entry being indexed.
    List<int> grams,
  ) {
    for (final g in grams.toSet()) {
      _index[g] = (_index[g] ?? 0) + 1;
    }
  }

  /// Removes [grams] from the index, dropping counts that reach zero.
  void _removeFromIndex(
    /// k-grams of the removed entry; null skips the removal.
    List<int>? grams,
  ) {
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

  /// The entry file for [path] under `.pqt-cache/entries/`.
  File _entryFileFor(
    /// File path whose entry file is wanted.
    String path,
  ) {
    return File(p.join(_entriesDir.path, '${_pathHash(path)}.json'));
  }

  /// Canonical map key / hash input for [path]: absolute, normalized
  /// separators, and (on Windows) case-folded, so `Lib/A.dart` and
  /// `lib/a.dart` — the SAME file on a case-insensitive filesystem —
  /// share one entry. `p.canonicalize` preserves case, hence the
  /// explicit fold.
  static String _canonicalKey(
    /// File path to canonicalize.
    String path,
  ) {
    final canonical = p.canonicalize(path);
    return Platform.isWindows ? canonical.toLowerCase() : canonical;
  }

  /// Hash-based entry file name: safe for paths with spaces, unicode, `#`
  /// and friends (PLAN section 7). The entry's real path lives inside the
  /// JSON. 63 bits (16 hex digits): a collision would overwrite one
  /// entry with another — astronomically unlikely and self-healing
  /// (both files re-record when next analyzed).
  static String _pathHash(
    /// File path to canonicalize and hash.
    String path,
  ) =>
      stableHash(_canonicalKey(path))
          .toUnsigned(63)
          .toRadixString(16)
          .padLeft(16, '0');

  // A locked/read-only cache target degrades to in-memory-only (the old
  // entry survives; the next load converges via rescan).
  // ignore: pqt_dart/pqt_swallowed_errors
  /// Atomically persists [entry]; on failure degrades to in-memory-only
  /// (see above).
  void _writeEntry(
    /// Entry to persist to disk.
    _Entry entry,
  ) {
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

  /// Last modified time of [path] in epoch ms; null if stat failed.
  static int? _mtimeMs(
    /// File path to stat.
    String path,
  ) {
    try {
      return File(path).lastModifiedSync().millisecondsSinceEpoch;
    } on FileSystemException {
      return null;
    }
  }

  /// Byte length of [path]; null if stat failed.
  static int? _size(
    /// File path to stat.
    String path,
  ) {
    try {
      return File(path).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Reads [path] as lenient UTF-8 text; null on filesystem errors.
  static String? _readQuietly(
    /// File path to read.
    String path,
  ) {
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
  /// Best-effort deletes [file]; failures are ignored.
  static void _deleteQuietly(
    /// File to delete.
    File file,
  ) {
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
  /// Absolute file path this fingerprint describes.
  final String path;

  /// Minimum token count used when computing [grams].
  final int minTokens;

  /// Hash of the file content; null if the file was unreadable.
  final int? contentHash;

  /// Last modified time in epoch ms; null if unavailable.
  final int? mtimeMs;

  /// Byte length of the file; null if unavailable.
  final int? size;

  /// k-grams of the file's tokens at [minTokens].
  final List<int> grams;

  /// Builds an entry from one file's fingerprint fields.
  _Entry({
    /// Absolute file path this fingerprint describes.
    required this.path,

    /// Minimum token count used when computing [grams].
    required this.minTokens,

    /// Hash of the file content; null if the file was unreadable.
    required this.contentHash,

    /// Last modified time in epoch ms; null if unavailable.
    required this.mtimeMs,

    /// Byte length of the file; null if unavailable.
    required this.size,

    /// k-grams of the file's tokens at [minTokens].
    required this.grams,
  });

  /// Parses an entry file; returns null when the JSON is corrupt or a
  /// field has the wrong shape (self-heal: the caller deletes the file).
  static _Entry? tryParse(
    /// Raw JSON text of an entry file.
    String jsonText,
  ) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map<String, dynamic>) return null;
      // Version gate (G1/P3): entries written before the fingerprint
      // format bumped are ignored -- the caller deletes them and the
      // file re-records under the current format.
      if (decoded['formatVersion'] != fingerprintFormatVersion) return null;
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

  /// The entry's fields as a JSON-encodable map. The format version is
  /// written alongside the fields so the parser can version-gate.
  Map<String, Object?> toJson() => {
    'formatVersion': fingerprintFormatVersion,
    'path': path,
    'minTokens': minTokens,
    'contentHash': contentHash,
    'mtimeMs': mtimeMs,
    'size': size,
    'grams': grams,
  };

  /// A copy of this entry with refreshed stat fields.
  _Entry withStat(
    /// New last modified time in epoch ms; null if stat failed.
    int? mtimeMs,

    /// New byte length; null if stat failed.
    int? size,
  ) => _Entry(
    path: path,
    minTokens: minTokens,
    contentHash: contentHash,
    mtimeMs: mtimeMs,
    size: size,
    grams: grams,
  );
}
