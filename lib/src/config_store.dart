import 'dart:io';

import 'package:path/path.dart' as p;

import 'config.dart';

/// The outcome of loading one project's `pqt_dart.yaml`.
class ConfigResult {
  /// The usable configuration: parsed from the file, or the defaults when
  /// the file is missing or broken.
  final PqtConfig config;

  /// A human-readable error when the config file exists but cannot be used,
  /// otherwise `null`.
  final String? errorMessage;

  /// Creates a result carrying [config] and an optional [errorMessage].
  ConfigResult({required this.config, this.errorMessage});
}

/// Loads and caches `pqt_dart.yaml` files, one entry per project root.
///
/// Caching is keyed on the config file's mtime and size, so unchanged files
/// are never re-read or re-parsed. A broken file yields the defaults plus an
/// error message; fixing the file is picked up on the next load.
class ConfigStore {
  /// The file name looked for in every project root.
  static const String configFileName = 'pqt_dart.yaml';

  final Map<String, _CacheEntry> _cache = {};

  /// Loads the configuration for the project rooted at [rootPath].
  ///
  /// A missing config file is normal and yields defaults without an error.
  /// A missing or unreadable root yields defaults without caching.
  ConfigResult load(String rootPath) {
    final file = File(p.join(rootPath, configFileName));
    if (!file.existsSync()) {
      return ConfigResult(config: PqtConfig.defaults());
    }

    final DateTime modified;
    final int size;
    try {
      modified = file.lastModifiedSync();
      size = file.lengthSync();
    } on FileSystemException {
      return ConfigResult(config: PqtConfig.defaults());
    }

    final cached = _cache[rootPath];
    if (cached != null && cached.modified == modified && cached.size == size) {
      return cached.result;
    }

    try {
      final text = file.readAsStringSync();
      final result = ConfigResult(
        config: PqtConfig.parseYaml(text, origin: file.path),
      );
      _cache[rootPath] = _CacheEntry(modified, size, result);
      return result;
    } on PqtConfigException catch (e) {
      final result = ConfigResult(
        config: PqtConfig.defaults(),
        errorMessage: e.message,
      );
      _cache[rootPath] = _CacheEntry(modified, size, result);
      return result;
    } on FileSystemException catch (e) {
      final result = ConfigResult(
        config: PqtConfig.defaults(),
        errorMessage: 'Could not read $configFileName: ${e.message}',
      );
      _cache[rootPath] = _CacheEntry(modified, size, result);
      return result;
    }
  }
}

class _CacheEntry {
  final DateTime modified;
  final int size;
  final ConfigResult result;

  _CacheEntry(this.modified, this.size, this.result);
}
