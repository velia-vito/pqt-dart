import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'fingerprint.dart';
import 'scope_filter.dart';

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
///
/// Every path/stat/IO primitive the store needs is a top-level private
/// function (P4): the class itself holds only the state-owning members
/// (the entry map, the inverted index, the load flag), so its cohesion
/// graph stays a single component.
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

  /// Whether full-project in-scope discovery has run for this load.
  bool _fullScanDone = false;

  /// Timestamp of the last deleted/out-of-scope prune sweep.
  DateTime? _lastPrune;

  /// Minimum interval between same-session full prune sweeps.
  static const Duration _pruneInterval = Duration(seconds: 5);

  /// The `min_tokens` the current load used; a change forces a reload.
  int _loadedMinTokens = 0;

  /// Creates a store for the project rooted at [rootPath].
  DuplicateStore(this.rootPath);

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
    bool forcePrune = false,
  }) {
    if (_loaded && _loadedMinTokens == minTokens) {
      _pruneIfDue(inScope, force: forcePrune);
      if (inScope != null && !_fullScanDone) {
        _fullScanDone = true;
        _scanMissingProjectFiles(minTokens, exceptPath, inScope);
        _index.clear();
        _applyEntriesToIndex();
      }
      return;
    }
    _loaded = true;
    _fullScanDone = inScope != null;
    _loadedMinTokens = minTokens;
    _lastPrune = DateTime.now();
    _entries.clear();
    _index.clear();
    _loadEntries(minTokens, exceptPath, inScope);
    if (inScope != null) {
      _scanMissingProjectFiles(minTokens, exceptPath, inScope);
    }
    _applyEntriesToIndex();
  }

  /// Throttled prune sweep so analyzing large projects stays linear rather
  /// than checking every cached file on disk per analyzed file.
  void _pruneIfDue(
    /// Active scope predicate, or null to check existence only.
    InScopePredicate? inScope, {

    /// When true, bypasses [_pruneInterval] and prunes immediately.
    bool force = false,
  }) {
    final now = DateTime.now();
    final last = _lastPrune;
    if (!force && last != null && now.difference(last) < _pruneInterval) {
      return;
    }
    _lastPrune = now;
    _pruneDeletedOrOutOfScope(inScope);
  }

  /// Drops any loaded entry whose file no longer exists on disk or moved
  /// outside [inScope] (prevents renamed/deleted files from matching).
  void _pruneDeletedOrOutOfScope(
    /// Active scope predicate, or null to check existence only.
    InScopePredicate? inScope,
  ) {
    final stalePaths = <String>[
      for (final entry in _entries.values)
        if (!File(entry.path).existsSync() ||
            (inScope != null && !inScope(entry.path)))
          entry.path,
    ];
    for (final path in stalePaths) {
      evictFile(path);
    }
  }

  /// Discovers all in-scope `.dart` files under [rootPath] that are not
  /// yet in [_entries] (and not [exceptPath]), parses them, and persists
  /// their entries so cold and warm runs produce identical results
  /// regardless of analysis order.
  void _scanMissingProjectFiles(
    /// The k-gram window size in tokens.
    int minTokens,

    /// File path skipped because the caller records it directly.
    String? exceptPath,

    /// Scope predicate selecting project `.dart` files to index.
    InScopePredicate inScope,
  ) {
    final exceptKey = exceptPath == null ? null : _canonicalKey(exceptPath);
    final excluded = _analyzerExcludes(rootPath);
    for (final file in _discoverDartFiles(Directory(rootPath))) {
      if (_isAnalyzerExcluded(file.path, rootPath, excluded)) continue;
      if (!inScope(file.path)) continue;
      final key = _canonicalKey(file.path);
      if (exceptKey != null && key == exceptKey) continue;
      if (_entries.containsKey(key)) continue;
      final rescanned = _rescanEntry(file.path, minTokens);
      if (rescanned != null && rescanned.grams.isNotEmpty) {
        _entries[key] = rescanned;
        _writeEntry(rootPath, rescanned);
      }
    }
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
    final grams = nonRepetitiveGrams(tokens, minTokens);
    _removeFromIndex(existing?.grams);
    _addToIndex(grams);
    final entry = _Entry(
      _EntrySpec(
        path,
        minTokens,
        _FileStat(contentHash, _mtimeMs(path), _size(path)),
        grams,
      ),
    );
    _entries[key] = entry;
    _writeEntry(rootPath, entry);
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
    _deleteQuietly(_entryFileFor(rootPath, path));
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

  // Cache problems must never crash analysis: degradation is intentional
  // (see [_collectFileStates], [_parseEntryFile] and [_writeEntry]).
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
    final dir = _entriesDir(rootPath);
    if (!dir.existsSync()) return;
    for (final file in _collectFileStates(dir)) {
      _applyEntryFile(file, minTokens, exceptPath, inScope);
    }
  }

  /// Applies one entry [file] to the store: parses it, then drops or
  /// keeps it per the self-heal rules — corrupt, orphaned and
  /// out-of-scope files are deleted; the caller's [exceptPath] file is
  /// kept in memory for [recordFile] to refresh; a stale [minTokens] or
  /// a differing stat forces re-verification ([_verifyStored]).
  void _applyEntryFile(
    /// Entry file to apply.
    File file,

    /// The k-gram size fingerprints must match.
    int minTokens,

    /// Path whose rescan the caller handles itself (see [ensureLoaded]).
    String? exceptPath,

    /// Scope filter for loaded entries; null keeps everything.
    InScopePredicate? inScope,
  ) {
    final entry = _parseEntryFile(file);
    if (entry == null) {
      _deleteQuietly(file); // corrupt or unreadable: self-heal
      return;
    }
    if (!File(entry.path).existsSync()) {
      _deleteQuietly(file); // deleted: drop the orphan
      return;
    }
    if (inScope != null && !inScope(entry.path)) {
      _deleteQuietly(file); // out of scope: drop
      return;
    }
    final key = _canonicalKey(entry.path);
    if (exceptPath != null && key == _canonicalKey(exceptPath)) {
      // The caller refreshes this file via recordFile.
      _entries[key] = entry;
      return;
    }
    if (entry.minTokens != minTokens) {
      _rescanStored(entry, minTokens);
      return;
    }
    _verifyStored(entry, file, key, minTokens);
  }

  /// Re-tokenizes [entry]'s file under [minTokens] and stores the fresh
  /// entry; when the rescan fails nothing is stored — the entry file
  /// survives on disk and the next load retries it.
  void _rescanStored(
    /// Entry whose file was recorded under a different `min_tokens`.
    _Entry entry,

    /// The k-gram size fingerprints must match.
    int minTokens,
  ) {
    final rescanned = _rescanEntry(entry.path, minTokens);
    if (rescanned != null) {
      _entries[_canonicalKey(entry.path)] = rescanned;
      _writeEntry(rootPath, rescanned);
    }
  }

  /// Verifies one kept [entry] (whose canonical map key is [key]) under
  /// [minTokens]: a matching stat trusts the cache; a differing stat
  /// verifies by content hash — same content refreshes the stat only,
  /// changed content re-tokenizes (an unparseable file is dropped).
  void _verifyStored(
    /// Entry to verify.
    _Entry entry,

    /// Its entry file on disk (deleted when verification fails).
    File file,

    /// The entry's canonical key in the entry map.
    String key,

    /// The k-gram size fingerprints must match.
    int minTokens,
  ) {
    final mtime = _mtimeMs(entry.path);
    final size = _size(entry.path);
    if (mtime != null &&
        size != null &&
        mtime == entry.mtimeMs &&
        size == entry.size) {
      // Stat matches: trust the cache.
      _entries[key] = entry;
      return;
    }
    // Stat differs (or is unavailable): verify by content hash.
    final content = _readQuietly(entry.path);
    if (content == null) {
      _deleteQuietly(file); // unreadable: drop
      return;
    }
    if (stableHash(content) == entry.contentHash) {
      // Same content, new stat (e.g. a touch): refresh the stat only.
      final refreshed = entry.withStat(mtime, size);
      _entries[key] = refreshed;
      _writeEntry(rootPath, refreshed);
    } else {
      final rescanned = _rescanEntry(entry.path, minTokens, content: content);
      if (rescanned != null) {
        _entries[key] = rescanned;
        _writeEntry(rootPath, rescanned);
      } else {
        _deleteQuietly(file); // unparseable: drop
      }
    }
  }

  /// Builds the inverted index from the surviving entries.
  void _applyEntriesToIndex() {
    for (final entry in _entries.values) {
      _addToIndex(entry.grams);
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
}

/// Process-wide stores, one per project root (mirrors the config store).
final Map<String, DuplicateStore> _duplicateStores = {};

/// Returns the [DuplicateStore] for [rootPath], creating it on first use.
DuplicateStore duplicateStoreFor(String rootPath) =>
    _duplicateStores.putIfAbsent(rootPath, () => DuplicateStore(rootPath));

// ---------------------------------------------------------------------------
// Top-level private helpers (P4).
//
// Every path/stat/IO primitive the store needs lives here as a top-level
// function: each is a pure function of its arguments, so hosting them
// outside the class keeps [DuplicateStore]'s member set state-owning only
// (one cohesion component) and keeps their calls out of the class's
// response set.
// ---------------------------------------------------------------------------

/// The cache directory at the project root [rootPath].
Directory _cacheDir(
  /// Project root the cache directory sits under.
  String rootPath,
) => Directory(p.join(rootPath, DuplicateStore.cacheDirName));

/// The entry directory inside [DuplicateStore.cacheDirName] under
/// [rootPath].
Directory _entriesDir(
  /// Project root the entry directory sits under.
  String rootPath,
) => Directory(p.join(_cacheDir(rootPath).path, DuplicateStore.entriesDirName));

/// The entry file for [path] under `.pqt-cache/entries/`.
File _entryFileFor(
  /// Project root the entry lives under.
  String rootPath,

  /// File path whose entry file is wanted.
  String path,
) {
  return File(p.join(_entriesDir(rootPath).path, '${_pathHash(path)}.json'));
}

/// Lists the entry [File]s under [dir]; an unreadable directory degrades
/// to an empty list — cache problems never crash analysis.
List<File> _collectFileStates(
  /// Entry directory to list.
  Directory dir,
) {
  try {
    return dir.listSync().whereType<File>().toList();
  } on FileSystemException {
    return const <File>[]; // unreadable directory: degrade to empty
  }
}

/// Directory names skipped during full-project `.dart` discovery.
const Set<String> _ignoredDiscoveryDirs = <String>{
  '.dart_tool',
  '.pqt-cache',
  '.git',
  '.worktrees',
  'build',
};

/// Recursively lists `.dart` files under [root], skipping build/cache
/// directories and nested packages (subdirectories with a `pubspec.yaml`);
/// unreadable directories degrade to empty.
List<File> _discoverDartFiles(
  /// Project root directory to scan recursively.
  Directory root,
) {
  final found = <File>[];
  if (!root.existsSync()) return found;

  /// Walks [dir] adding `.dart` files into [found].
  void walk(
    /// Directory currently being enumerated.
    Directory dir,
  ) {
    List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entity in children) {
      if (entity is Directory) {
        if (_shouldSkipDiscoveryDir(entity)) continue;
        walk(entity);
      } else if (entity is File && entity.path.endsWith('.dart')) {
        found.add(entity);
      }
    }
  }

  walk(root);
  found.sort((a, b) => a.path.compareTo(b.path));
  return found;
}

/// Whether [dir] is a cache/build directory or a nested Dart package root.
bool _shouldSkipDiscoveryDir(
  /// Subdirectory under consideration during discovery.
  Directory dir,
) {
  if (_ignoredDiscoveryDirs.contains(p.basename(dir.path))) return true;
  return File(p.join(dir.path, 'pubspec.yaml')).existsSync();
}

/// Reads `analyzer: exclude:` patterns from [rootPath]'s
/// `analysis_options.yaml`, degrading to empty when absent or malformed.
List<String> _analyzerExcludes(
  /// Project root holding `analysis_options.yaml`.
  String rootPath,
) {
  final content = _readQuietly(p.join(rootPath, 'analysis_options.yaml'));
  if (content == null) return const <String>[];
  try {
    final doc = loadYaml(content);
    if (doc is! Map) return const <String>[];
    final analyzer = doc['analyzer'];
    if (analyzer is! Map) return const <String>[];
    final exclude = analyzer['exclude'];
    if (exclude is! List) return const <String>[];
    return [
      for (final entry in exclude)
        if (entry is String) entry,
    ];
  } on Exception {
    return const <String>[];
  }
}

/// Whether [filePath] matches any pattern in [patterns] relative to [rootPath].
bool _isAnalyzerExcluded(
  /// Absolute candidate file path.
  String filePath,

  /// Project root path.
  String rootPath,

  /// Patterns read from `analyzer: exclude:`.
  List<String> patterns,
) {
  if (patterns.isEmpty) return false;
  final rel = p.relative(filePath, from: rootPath).replaceAll(r'\', '/');
  for (final pattern in patterns) {
    if (scopeMatches(pattern, rel)) return true;
  }
  return false;
}

/// Reads and parses one entry [file]; returns null when unreadable or
/// corrupt — the caller treats null as "no fingerprint" and self-heals
/// by deleting the file. Narrowed from the former bare catch: the only
/// throws in reach are FileSystemException and decoding's
/// FormatException (both Exceptions), and [_Entry.tryParse] guards its
/// own decoding.
_Entry? _parseEntryFile(
  /// Entry file to read and parse.
  File file,
) {
  try {
    return _Entry.tryParse(file.readAsStringSync());
  } on Exception {
    return null;
  }
}

/// Atomically persists [entry] for the project rooted at [rootPath]; on
/// failure degrades to in-memory-only: a locked or read-only cache target
/// leaves the old entry in place and the next load converges via rescan.
void _writeEntry(
  /// Project root whose `.pqt-cache` receives the entry.
  String rootPath,

  /// Entry to persist to disk.
  _Entry entry,
) {
  final file = _entryFileFor(rootPath, entry.path);
  final tmp = File('${file.path}.tmp');
  try {
    file.parent.createSync(recursive: true);
    tmp.writeAsStringSync(jsonEncode(entry.toJson()));
    // tmp+rename: readers see the old or the new entry, never a partial
    // one (probe-verified on Windows). A locked target throws — caught
    // below; the old entry survives and the next load converges via
    // rescan.
    tmp.renameSync(file.path);
  } on Exception {
    // Locked / read-only / ...: degrade to in-memory-only. The try body's
    // only throws are the three sync IO calls' FileSystemException (an
    // Exception); jsonEncode cannot throw here — every value is natively
    // encodable and acyclic. The tmp cleanup is itself best-effort.
    _deleteQuietly(tmp);
  }
}

/// Re-tokenizes [path] (parse-only) under [minTokens]; returns null
/// (and leaves the caller to drop the entry) when unreadable or
/// unparseable.
_Entry? _rescanEntry(
  /// File to re-tokenize from disk.
  String path,

  /// The k-gram size for the fresh fingerprints.
  int minTokens, {

  /// Pre-read content; skips the disk read when supplied.
  String? content,
}) {
  final text = content ?? _readQuietly(path);
  if (text == null) return null;
  final tokens = _parseTokens(text, path);
  if (tokens == null) return null;
  return _Entry(
    _EntrySpec(
      path,
      minTokens,
      _FileStat(stableHash(text), _mtimeMs(path), _size(path)),
      nonRepetitiveGrams(tokens, minTokens),
    ),
  );
}

/// Tokenizes [content] for duplicate detection; [path] only names the
/// parse target. Unparseable content returns null (the caller treats it
/// as "no fingerprint"): never crash the analysis.
List<SourceToken>? _parseTokens(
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
  } on Exception {
    return null;
  }
}

/// Canonical map key / hash input for [path]: absolute, normalized
/// separators, and (on Windows) case-folded, so `Lib/A.dart` and
/// `lib/a.dart` — the SAME file on a case-insensitive filesystem —
/// share one entry. `p.canonicalize` preserves case, hence the
/// explicit fold.
String _canonicalKey(
  /// File path to canonicalize.
  String path,
) {
  final canonical = p.canonicalize(path);
  return Platform.isWindows ? canonical.toLowerCase() : canonical;
}

/// Bit width retained when formatting cache entry file names.
const int _pathHashBits = 63;

/// Hexadecimal radix for cache entry file names.
const int _hexRadix = 16;

/// Zero-padded hex width for cache entry file names.
const int _pathHashHexWidth = 16;

/// Hash-based entry file name: safe for paths with spaces, unicode, `#`
/// and friends. The entry's real path lives inside the JSON. 63 bits
/// (16 hex digits) — self-healing if a file ever needs re-recording.
String _pathHash(
  /// File path to canonicalize and hash.
  String path,
) =>
    stableHash(_canonicalKey(path))
        .toUnsigned(_pathHashBits)
        .toRadixString(_hexRadix)
        .padLeft(_pathHashHexWidth, '0');

/// Last modified time of [path] in epoch ms; null if stat failed.
int? _mtimeMs(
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
int? _size(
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
String? _readQuietly(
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

/// Best-effort deletes [file], reporting whether the delete happened;
/// failures are ignored — the self-heal is opportunistic, and the next
/// load converges. A missing file simply throws FileSystemException,
/// which this reports as false.
bool _deleteQuietly(
  /// File to delete.
  File file,
) {
  try {
    file.deleteSync();
    return true;
  } on FileSystemException {
    return false;
  }
}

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

  /// Builds an entry from the bundled fingerprint fields [spec] — the
  /// parameter object that keeps this constructor under the
  /// argument-count limit.
  _Entry(
    /// Bundled fingerprint fields for one file.
    _EntrySpec spec,
  ) : path = spec.path,
      minTokens = spec.minTokens,
      contentHash = spec.stat.contentHash,
      mtimeMs = spec.stat.mtimeMs,
      size = spec.stat.size,
      grams = spec.grams;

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
      final spec = _specFromFields(decoded);
      return spec == null ? null : _Entry(spec);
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
    _EntrySpec(path, minTokens, _FileStat(contentHash, mtimeMs, size), grams),
  );
}

/// The stat/content-state triple of an entry: the values the store's
/// unchanged-file checks compare — the content hash and the file stat.
/// Bundling them keeps the entry builders under the argument-count limit.
class _FileStat {
  /// Hash of the file content; null if the file was unreadable.
  final int? contentHash;

  /// Last modified time in epoch ms; null if unavailable.
  final int? mtimeMs;

  /// Byte length of the file; null if unavailable.
  final int? size;

  /// Bundles the three stat values.
  const _FileStat(
    /// Hash of the file content; null if the file was unreadable.
    this.contentHash,

    /// Last modified time in epoch ms; null if unavailable.
    this.mtimeMs,

    /// Byte length of the file; null if unavailable.
    this.size,
  );
}

/// One file's fingerprint fields bundled into a single value — the
/// parameter object behind [_Entry]'s constructor and every entry
/// builder in the store.
class _EntrySpec {
  /// Absolute file path this fingerprint describes.
  final String path;

  /// Minimum token count used when computing [grams].
  final int minTokens;

  /// The content-hash / stat triple for the unchanged-file checks.
  final _FileStat stat;

  /// k-grams of the file's tokens at [minTokens].
  final List<int> grams;

  /// Bundles the fingerprint fields.
  const _EntrySpec(
    /// Absolute file path this fingerprint describes.
    this.path,

    /// Minimum token count used when computing [grams].
    this.minTokens,

    /// The content-hash / stat triple for the unchanged-file checks.
    this.stat,

    /// k-grams of the file's tokens at [minTokens].
    this.grams,
  );
}

/// Validates the six raw JSON field values of an entry map and bundles
/// the well-shaped ones into an [_EntrySpec]; returns null when ANY
/// field has the wrong shape. The map-shape and version gates are the
/// caller's (see [_Entry.tryParse]).
_EntrySpec? _specFromFields(
  /// Decoded entry JSON (map shape and version already gated).
  Map<String, dynamic> decoded,
) {
  final path = decoded['path'];
  final minTokens = decoded['minTokens'];
  final contentHash = decoded['contentHash'];
  final mtimeMs = decoded['mtimeMs'];
  final size = decoded['size'];
  final grams = decoded['grams'];
  if (path is! String || path.isEmpty) return null;
  if (minTokens is! int || minTokens < 1) return null;
  if (!_nullOrInt(contentHash)) return null;
  if (!_nullOrInt(mtimeMs)) return null;
  if (!_nullOrInt(size)) return null;
  final ints = _intList(grams);
  if (ints == null) return null;
  return _EntrySpec(
    path,
    minTokens,
    _FileStat(contentHash as int?, mtimeMs as int?, size as int?),
    ints,
  );
}

/// True when [value] is null or an [int] — the shape gate for the
/// entry's optional stat fields (null = "unavailable", per the entry
/// format).
bool _nullOrInt(
  /// Raw JSON value to check.
  Object? value,
) => value == null || value is int;

/// [value] as a [List] whose every element is an [int]; null otherwise
/// — the entry format's gram-list shape gate.
List<int>? _intList(
  /// Raw JSON value to check.
  Object? value,
) {
  if (value is! List) return null;
  for (final g in value) {
    if (g is! int) return null;
  }
  return value.cast<int>();
}
