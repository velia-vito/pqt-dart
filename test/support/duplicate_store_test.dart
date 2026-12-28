import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;
import 'package:pqt_dart/src/support/duplicate_store.dart';
import 'package:pqt_dart/src/support/fingerprint.dart';
import 'package:test/test.dart';

/// Parses [content] and returns its fingerprint-relevant tokens.
List<SourceToken> tokensOf(String content) => extractTokens(
  parseString(content: content, throwIfDiagnostics: false).unit,
);

/// A 6-token file (`void a ( ) { }`).
const aContent = 'void a() {}';

/// Contains every k=3 window of [aContent] plus unique leading windows.
const bContent = 'void z() { void a() {} }';

/// Token-disjoint AND size-disjoint from [aContent] (change detection must
/// not lean on mtime granularity alone).
const cContent = 'int q = 9999;';

void main() {
  late Directory tempRoot;
  late DuplicateStore store;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('pqt_dup_store_test');
    store = DuplicateStore(tempRoot.path);
  });

  tearDown(() {
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
  });

  String pathIn(String name) => p.join(tempRoot.path, name);

  Directory entryDir() =>
      Directory(p.join(tempRoot.path, '.pqt-cache', 'entries'));

  List<File> entryFiles() => entryDir().listSync().whereType<File>().toList();

  test('record + reload round-trip', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    final tokens = tokensOf(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokens,
      minTokens: 3,
      content: aContent,
    );
    // The entry landed on disk.
    expect(entryDir().existsSync(), isTrue);
    expect(entryFiles(), hasLength(1));
    // A fresh store sees the fingerprint.
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    final grams = computeGrams(tokens, 3);
    expect(grams, isNotEmpty);
    for (final g in grams.toSet()) {
      expect(reloaded.fileCountFor(g), 1);
    }
  });

  test('shared grams count both files; unique grams count one', () {
    final pathA = pathIn('a.dart');
    final pathB = pathIn('b.dart');
    File(pathA).writeAsStringSync(aContent);
    File(pathB).writeAsStringSync(bContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    store.recordFile(
      path: pathB,
      tokens: tokensOf(bContent),
      minTokens: 3,
      content: bContent,
    );
    final gramsA = computeGrams(tokensOf(aContent), 3);
    final gramsB = computeGrams(tokensOf(bContent), 3);
    // Every a.dart window occurs in b.dart too.
    for (final g in gramsA.toSet()) {
      expect(store.fileCountFor(g), 2, reason: 'shared gram counts both files');
    }
    // b.dart's leading windows are unique to it.
    final uniqueB = gramsB.where((g) => !gramsA.contains(g)).toSet();
    expect(uniqueB, isNotEmpty);
    for (final g in uniqueB) {
      expect(store.fileCountFor(g), 1);
    }
    // Repeated grams within ONE file count that file once (b.dart contains
    // `( ) {` twice).
    expect(store.fileCountFor(computeGrams(tokensOf(bContent), 3)[2]), 2);
  });

  test('changed content is rescanned on load', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final oldGrams = computeGrams(tokensOf(aContent), 3).toSet();
    // Change the file on disk (token-disjoint content).
    File(path).writeAsStringSync(cContent);
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    for (final g in oldGrams) {
      expect(reloaded.fileCountFor(g), 0, reason: 'stale gram dropped');
    }
    for (final g in computeGrams(tokensOf(cContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 1);
    }
  });

  test('corrupt entry file self-heals (deleted, run stays sane)', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(entryFiles(), hasLength(1));
    entryFiles().single.writeAsStringSync('{not json');
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3); // must not throw
    for (final g in computeGrams(tokensOf(aContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 0);
    }
    // The corrupt file was deleted (self-heal).
    expect(entryFiles(), isEmpty);
  });

  test('missing cache directory is created on first record', () {
    expect(
      Directory(p.join(tempRoot.path, '.pqt-cache')).existsSync(),
      isFalse,
    );
    store.ensureLoaded(minTokens: 3); // no-op, no crash
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(entryDir().existsSync(), isTrue);
  });

  test('locked entry file degrades gracefully (in-memory stays correct)', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final handle = entryFiles().single.openSync();
    try {
      // Record a changed file: the entry write fails (locked target).
      File(path).writeAsStringSync(cContent);
      store.recordFile(
        path: path,
        tokens: tokensOf(cContent),
        minTokens: 3,
        content: cContent,
      );
      // The in-memory index reflects the new content.
      for (final g in computeGrams(tokensOf(cContent), 3).toSet()) {
        expect(store.fileCountFor(g), 1);
      }
    } finally {
      handle.closeSync();
    }
    // After the lock releases, a fresh load rescans from disk and
    // converges to the on-disk content.
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    for (final g in computeGrams(tokensOf(cContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 1);
    }
  });

  test('unchanged file is not rewritten', () async {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final entry = entryFiles().single;
    final before = entry.lastModifiedSync();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(
      entry.lastModifiedSync(),
      before,
      reason: 'no rewrite for unchanged content',
    );
  });

  test('min_tokens change triggers fingerprint recompute on load', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 5);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 5,
      content: aContent,
    );
    // aContent has 6 tokens: k=5 gives 2 windows.
    final oldGrams = computeGrams(tokensOf(aContent), 5);
    expect(oldGrams, hasLength(2));
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 2); // different k -> stale -> rescan
    for (final g in oldGrams) {
      expect(reloaded.fileCountFor(g), 0, reason: 'k=5 grams dropped');
    }
    for (final g in computeGrams(tokensOf(aContent), 2).toSet()) {
      expect(reloaded.fileCountFor(g), 1);
    }
  });

  test('paths with spaces and unicode work', () {
    final dir = Directory(pathIn('lib ünï'))..createSync();
    final path = p.join(dir.path, 'file #1.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    for (final g in computeGrams(tokensOf(aContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 1);
    }
  });

  test('deleted file drops its entry on load', () {
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    File(path).deleteSync();
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    for (final g in computeGrams(tokensOf(aContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 0);
    }
    // The orphan entry was deleted.
    expect(entryFiles(), isEmpty);
  });

  test('directive tokens are excluded from fingerprints', () {
    // G1/P2: import lines are scope plumbing, not code shape. Two files
    // with IDENTICAL bodies but DIFFERENT imports must fingerprint
    // identically -- every gram of either file counts both files.
    const body = 'void shared() { sink(1); }\n';
    const contentA = "import 'dart:math';\n$body";
    const contentB = "import 'dart:io';\n$body";
    final pathA = pathIn('a.dart');
    final pathB = pathIn('b.dart');
    File(pathA).writeAsStringSync(contentA);
    File(pathB).writeAsStringSync(contentB);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(contentA),
      minTokens: 3,
      content: contentA,
    );
    store.recordFile(
      path: pathB,
      tokens: tokensOf(contentB),
      minTokens: 3,
      content: contentB,
    );
    final gramsA = computeGrams(tokensOf(contentA), 3);
    expect(gramsA, isNotEmpty);
    for (final g in gramsA.toSet()) {
      expect(
        store.fileCountFor(g),
        2,
        reason: 'bodies match once the directive ranges drop out',
      );
    }
  });

  test('identical directive-only files record no grams', () {
    // G1/P2: a file whose entire content is one import directive has NO
    // fingerprint tokens -- identical import blocks alone must not
    // register as shared duplication.
    const only = "import 'dart:math';\n";
    final pathA = pathIn('a.dart');
    final pathB = pathIn('b.dart');
    File(pathA).writeAsStringSync(only);
    File(pathB).writeAsStringSync(only);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(only),
      minTokens: 3,
      content: only,
    );
    store.recordFile(
      path: pathB,
      tokens: tokensOf(only),
      minTokens: 3,
      content: only,
    );
    expect(entryFiles(), hasLength(2));
    for (final file in entryFiles()) {
      final decoded = jsonDecode(file.readAsStringSync());
      expect(
        (decoded as Map<String, Object?>)['grams'],
        isEmpty,
        reason: 'directive-only file has no tokens, hence no grams',
      );
    }
  });

  test('pre-version-2 entries are ignored and self-heal', () {
    // G1/P3: a format-1 entry (no formatVersion field) must be dropped
    // on load -- ignored, not crashed -- so stale-schema grams never
    // mix with the normalized fingerprints.
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final entry = entryFiles().single;
    final decoded =
        jsonDecode(entry.readAsStringSync()) as Map<String, Object?>;
    decoded.remove('formatVersion');
    entry.writeAsStringSync(jsonEncode(decoded));
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3); // must not throw
    for (final g in computeGrams(tokensOf(aContent), 3).toSet()) {
      expect(reloaded.fileCountFor(g), 0, reason: 'stale-format entry dropped');
    }
    expect(entryFiles(), isEmpty, reason: 'self-healed');
  });

  test('evictFile drops the entry from memory and disk', () {
    // G1/P4: the duplication rule evicts files that fall below
    // min_tokens (T8 wiring); the stale fingerprint must stop counting
    // immediately -- in memory AND on disk.
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(entryFiles(), hasLength(1));
    final grams = computeGrams(tokensOf(aContent), 3).toSet();
    expect(store.fileCountFor(grams.first), 1);
    store.evictFile(path);
    for (final g in grams) {
      expect(store.fileCountFor(g), 0, reason: 'evicted gram dropped');
    }
    expect(entryFiles(), isEmpty, reason: 'entry file deleted');
    // Evicting an unrecorded path is a no-op beyond the disk delete.
    store.evictFile(pathIn('never.dart'));
    // Re-recording after eviction works.
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(entryFiles(), hasLength(1));
    expect(store.fileCountFor(grams.first), 1);
  });

  test('ensureLoaded inScope drops out-of-scope entries (memory and disk)', () {
    // G1/P4: T8 wires the config scope filter through inScope; an
    // entry outside the current scope must be deleted, not merely
    // skipped, so a re-entering file re-tokenizes fresh.
    final pathA = pathIn('a.dart');
    final pathB = pathIn('b.dart');
    File(pathA).writeAsStringSync(aContent);
    File(pathB).writeAsStringSync(bContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    store.recordFile(
      path: pathB,
      tokens: tokensOf(bContent),
      minTokens: 3,
      content: bContent,
    );
    expect(entryFiles(), hasLength(2));
    // A fresh store loads with a scope that keeps only a.dart.
    final scoped = DuplicateStore(tempRoot.path);
    scoped.ensureLoaded(
      minTokens: 3,
      inScope: (abs) => p.basename(abs) == 'a.dart',
    );
    final gramsA = computeGrams(tokensOf(aContent), 3).toSet();
    final gramsB = computeGrams(tokensOf(bContent), 3).toSet();
    final uniqueB = gramsB.where((g) => !gramsA.contains(g)).toSet();
    expect(uniqueB, isNotEmpty);
    for (final g in gramsA) {
      expect(scoped.fileCountFor(g), 1, reason: 'in-scope entry loaded');
    }
    for (final g in uniqueB) {
      expect(scoped.fileCountFor(g), 0, reason: 'out-of-scope entry dropped');
    }
    expect(entryFiles(), hasLength(1), reason: 'orphan entry file deleted');
  });

  test('case-differing paths share one entry on Windows', () {
    // G1/P4: the canonical key folds case on Windows (the filesystem
    // is case-insensitive there), so `A.dart` and `a.dart` -- the SAME
    // file -- map to one entry; eviction by either spelling evicts.
    final upper = pathIn('A.dart');
    final lower = pathIn('a.dart');
    File(upper).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: upper,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    if (Platform.isWindows) {
      // Same file, different spelling: the unchanged-content no-op
      // check must recognize the existing entry (no second rewrite).
      store.recordFile(
        path: lower,
        tokens: tokensOf(aContent),
        minTokens: 3,
        content: aContent,
      );
      expect(entryFiles(), hasLength(1), reason: 'one canonical entry');
      store.evictFile(lower);
      expect(entryFiles(), isEmpty, reason: 'evict by any spelling');
      expect(store.fileCountFor(computeGrams(tokensOf(aContent), 3).first), 0);
    } else {
      // Case-sensitive filesystem: distinct files, distinct entries.
      File(lower).writeAsStringSync(aContent);
      store.recordFile(
        path: lower,
        tokens: tokensOf(aContent),
        minTokens: 3,
        content: aContent,
      );
      expect(entryFiles(), hasLength(2));
    }
  });

  test('entry file names are 16-digit lowercase hex', () {
    // G1/P4: _pathHash emits stableHash(_canonicalKey(path)) truncated
    // to 63 bits -- always exactly 16 hex digits, zero-padded.
    final path = pathIn('a.dart');
    File(path).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: path,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    expect(entryFiles(), hasLength(1));
    expect(
      p.basename(entryFiles().single.path),
      matches(RegExp(r'^[0-9a-f]{16}\.json$')),
    );
  });

  test('ensureLoaded discovers all in-scope files on a cold cache', () {
    final pathA = pathIn('a.dart');
    final pathB = pathIn('b.dart');
    File(pathA).writeAsStringSync(aContent);
    File(pathB).writeAsStringSync(bContent);
    final cold = DuplicateStore(tempRoot.path);
    cold.ensureLoaded(minTokens: 3, inScope: (_) => true);
    expect(entryFiles(), hasLength(2));
    for (final g in computeGrams(tokensOf(bContent), 3).toSet()) {
      expect(cold.fileCountFor(g), greaterThanOrEqualTo(1));
    }
  });

  test('ensureLoaded evicts deleted files even within the same session', () {
    final pathA = pathIn('a.dart');
    File(pathA).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3, inScope: (_) => true);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final grams = computeGrams(tokensOf(aContent), 3).toSet();
    expect(store.fileCountFor(grams.first), 1);
    File(pathA).deleteSync();
    store.ensureLoaded(minTokens: 3, inScope: (_) => true, forcePrune: true);
    expect(store.fileCountFor(grams.first), 0);
    expect(entryFiles(), isEmpty);
  });

  test('ensureLoaded skips nested packages during discovery', () {
    final top = pathIn('lib/a.dart');
    File(top)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(aContent);
    final nestedPkg = Directory(p.join(tempRoot.path, 'subpkg'))..createSync();
    File(p.join(nestedPkg.path, 'pubspec.yaml')).writeAsStringSync('name: sub');
    final nestedFile = File(p.join(nestedPkg.path, 'lib', 'b.dart'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(bContent);
    final cold = DuplicateStore(tempRoot.path);
    cold.ensureLoaded(minTokens: 3, inScope: (_) => true);
    expect(entryFiles(), hasLength(1));
    final aGrams = computeGrams(tokensOf(aContent), 3).toSet();
    final uniqueBGrams = computeGrams(
      tokensOf(bContent),
      3,
    ).toSet().difference(aGrams);
    expect(uniqueBGrams, isNotEmpty);
    for (final g in uniqueBGrams) {
      expect(cold.fileCountFor(g), 0, reason: nestedFile.path);
    }
  });

  test('ensureLoaded respects analyzer exclude patterns', () {
    File(p.join(tempRoot.path, 'analysis_options.yaml')).writeAsStringSync('''
analyzer:
  exclude:
    - '**/*.g.dart'
''');
    File(pathIn('a.dart')).writeAsStringSync(aContent);
    File(pathIn('b.g.dart')).writeAsStringSync(bContent);
    final cold = DuplicateStore(tempRoot.path);
    cold.ensureLoaded(minTokens: 3, inScope: (_) => true);
    expect(entryFiles(), hasLength(1));
  });

  test('rescanning a modified file persists the updated entry to disk', () {
    final pathA = pathIn('a.dart');
    File(pathA).writeAsStringSync(aContent);
    store.ensureLoaded(minTokens: 3);
    store.recordFile(
      path: pathA,
      tokens: tokensOf(aContent),
      minTokens: 3,
      content: aContent,
    );
    final updated = '$bContent int extra = 42;';
    File(pathA).writeAsStringSync(updated);
    final reloaded = DuplicateStore(tempRoot.path);
    reloaded.ensureLoaded(minTokens: 3);
    final decoded = jsonDecode(
      entryFiles().single.readAsStringSync(),
    ) as Map<String, Object?>;
    expect(decoded['contentHash'], stableHash(updated));
  });
}
