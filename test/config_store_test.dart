import 'dart:io';

import 'package:pqt_dart/src/config_store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late ConfigStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('pqt_config_store');
    store = ConfigStore();
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  String writeConfig(String content) {
    File(p.join(temp.path, ConfigStore.configFileName))
        .writeAsStringSync(content);
    return temp.path;
  }

  test('missing config file yields defaults without error', () {
    final result = store.load(temp.path);
    expect(result.config.limit('cognitive'), 15);
    expect(result.errorMessage, isNull);
  });

  test('valid file is parsed', () {
    final root = writeConfig('gates:\n  nesting:\n    limit: 2\n');
    final result = store.load(root);
    expect(result.config.limit('nesting'), 2);
    expect(result.errorMessage, isNull);
  });

  test('corrupt file yields safe defaults plus an error message', () {
    final root = writeConfig('gates: [unclosed');
    final result = store.load(root);
    expect(result.config.limit('nesting'), 4);
    expect(result.errorMessage, isNotNull);
    expect(result.errorMessage, contains(ConfigStore.configFileName));
  });

  test('results are cached until the file changes on disk', () {
    final root = writeConfig('gates:\n  nesting:\n    limit: 2\n');
    expect(store.load(root).config.limit('nesting'), 2);

    // Overwrite the content but rewind the mtime: the cache must not notice.
    final file = File(p.join(root, ConfigStore.configFileName));
    final old = file.lastModifiedSync();
    file.writeAsStringSync('gates:\n  nesting:\n    limit: 3\n');
    file.setLastModifiedSync(old);
    expect(store.load(root).config.limit('nesting'), 2);

    // Now change it legitimately: the cache must be invalidated. Windows
    // updates file timestamps at clock-tick granularity (~15.6 ms), so a
    // natural rewrite inside the same tick can reuse the cached mtime —
    // set a distinct one explicitly to test the contract deterministically.
    file.writeAsStringSync('gates:\n  nesting:\n    limit: 3\n');
    file.setLastModifiedSync(old.add(const Duration(seconds: 5)));
    expect(store.load(root).config.limit('nesting'), 3);
  });

  test('different roots are cached independently', () {
    final other = Directory.systemTemp.createTempSync('pqt_config_other');
    addTearDown(() => other.deleteSync(recursive: true));
    writeConfig('gates:\n  nesting:\n    limit: 2\n');
    File(p.join(other.path, ConfigStore.configFileName))
        .writeAsStringSync('gates:\n  nesting:\n    limit: 3\n');
    expect(store.load(temp.path).config.limit('nesting'), 2);
    expect(store.load(other.path).config.limit('nesting'), 3);
  });

  test('corrupt config recovers once the file is fixed', () {
    final root = writeConfig('gates: [unclosed');
    expect(store.load(root).errorMessage, isNotNull);
    File(p.join(root, ConfigStore.configFileName))
        .writeAsStringSync('gates:\n  nesting:\n    limit: 9\n');
    final result = store.load(root);
    expect(result.errorMessage, isNull);
    expect(result.config.limit('nesting'), 9);
  });
}
