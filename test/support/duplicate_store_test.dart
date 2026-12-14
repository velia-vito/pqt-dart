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
}
