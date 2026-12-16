import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'config.dart';

/// The outcome of loading one project's pqt_dart configuration.
class ConfigResult {
  /// The usable configuration: parsed from a config source, or the defaults
  /// when the source is missing or broken.
  final PqtConfig config;

  /// A human-readable error when a config source exists but cannot be used,
  /// otherwise `null`.
  final String? errorMessage;

  /// Creates a result carrying [config] and an optional [errorMessage].
  ConfigResult({required this.config, this.errorMessage});
}

/// A file's cache-observable state: last-modified time and size, or `null`
/// when the file is absent.
typedef _FileState = (DateTime modified, int size)?;

/// Loads and caches pqt_dart configurations, one entry per project root.
///
/// Two sources are recognized, in order of precedence:
///
/// 1. `pqt_dart.yaml` at the project root — the dedicated config file.
/// 2. the top-level `pqt_dart:` section of `analysis_options.yaml` at the
///    project root — the same schema as the dedicated file.
///
/// The dedicated file wins when it exists; the section is then ignored.
/// Only root files are read: a `pqt_dart` section inside an `include:`-ed
/// file is NOT resolved.
///
/// Caching is keyed on both files' mtime and size, so unchanged sources are
/// never re-read or re-parsed. A broken source yields the defaults plus an
/// error message; fixing the source is picked up on the next load.
class ConfigStore {
  /// The file name looked for in every project root (dedicated config file).
  static const String configFileName = 'pqt_dart.yaml';

  /// The file name looked for in every project root; hosts the
  /// [configSectionName] section.
  static const String analysisOptionsFileName = 'analysis_options.yaml';

  /// The top-level key of the pqt_dart config section inside
  /// [analysisOptionsFileName]. The analyzer ignores unknown top-level
  /// sections, so it coexists with the `plugins:` wiring.
  static const String configSectionName = 'pqt_dart';

  /// Cached load results keyed by project root path.
  final Map<String, _CacheEntry> _cache = {};

  /// Loads the configuration for the project rooted at [rootPath].
  ///
  /// A missing config source is normal and yields defaults without an error.
  /// A missing or unreadable root yields defaults without caching.
  ConfigResult load(String rootPath) {
    final yamlFile = File(p.join(rootPath, configFileName));
    final aoFile = File(p.join(rootPath, analysisOptionsFileName));

    final _FileState yamlState;
    final _FileState aoState;
    try {
      yamlState = _stateOf(yamlFile);
      aoState = _stateOf(aoFile);
    } on FileSystemException {
      return ConfigResult(config: PqtConfig.defaults());
    }

    final cached = _cache[rootPath];
    if (cached != null &&
        cached.yamlState == yamlState &&
        cached.aoState == aoState) {
      return cached.result;
    }

    final ConfigResult result;
    if (yamlState != null) {
      result = _loadDedicatedFile(yamlFile);
    } else if (aoState != null) {
      result = _loadAnalysisOptionsSection(aoFile);
    } else {
      result = ConfigResult(config: PqtConfig.defaults());
    }
    _cache[rootPath] = _CacheEntry(yamlState, aoState, result);
    return result;
  }
}

/// The file's cache state, or `null` when it is absent. A
/// [FileSystemException] propagates to the caller (unreadable root).
_FileState _stateOf(
  /// The file whose cache state to read.
  File file,
) {
  if (!file.existsSync()) return null;
  return (file.lastModifiedSync(), file.lengthSync());
}

/// Parses the dedicated `pqt_dart.yaml` [file]. A broken file yields the
/// defaults plus an error message.
ConfigResult _loadDedicatedFile(
  /// The `pqt_dart.yaml` file to read and parse.
  File file,
) {
  try {
    final text = file.readAsStringSync();
    return ConfigResult(config: PqtConfig.parseYaml(text, origin: file.path));
  } on PqtConfigException catch (e) {
    return _configError(e.message);
  } on FileSystemException catch (e) {
    return _configError(
      'Could not read ${ConfigStore.configFileName}: ${e.message}',
    );
  }
}

/// The defaults paired with [message] as the error — the shape every
/// broken-config outcome takes.
ConfigResult _configError(
  /// The error message paired with the defaults.
  String message,
) => ConfigResult(config: PqtConfig.defaults(), errorMessage: message);

/// Extracts and parses the `pqt_dart:` section of the
/// `analysis_options.yaml` [file]. An absent section — or an absent file —
/// yields defaults without an error; an unreadable, unparseable or invalid
/// one yields the defaults plus an error message.
ConfigResult _loadAnalysisOptionsSection(
  /// The `analysis_options.yaml` file to scan for the section.
  File file,
) {
  final String text;
  try {
    text = file.readAsStringSync();
  } on FileSystemException catch (e) {
    return _configError(
      'Could not read ${ConfigStore.analysisOptionsFileName}: '
      '${e.message}',
    );
  }

  final dynamic doc;
  try {
    doc = loadYaml(text);
  } on YamlException catch (e) {
    return _configError(
      'Could not parse ${ConfigStore.analysisOptionsFileName}: '
      '${e.message}',
    );
  }
  return _parseOptionsDoc(doc);
}

/// Validates and parses the root mapping of `analysis_options.yaml`:
/// absent/empty content and a missing `pqt_dart` section yield defaults
/// without an error; anything invalid yields defaults plus a message.
ConfigResult _parseOptionsDoc(
  /// The parsed root content (null = absent or empty file).
  dynamic doc,
) {
  if (doc == null) return ConfigResult(config: PqtConfig.defaults());
  if (doc is! Map) {
    return _configError(
      'top level of ${ConfigStore.analysisOptionsFileName} '
      'must be a mapping',
    );
  }
  final section = _findConfigSection(doc);
  if (section == null) return ConfigResult(config: PqtConfig.defaults());
  try {
    return ConfigResult(
      config: PqtConfig.parseDocument(
        section,
        where:
            '${ConfigStore.analysisOptionsFileName} '
            '(${ConfigStore.configSectionName} section)',
      ),
    );
  } on PqtConfigException catch (e) {
    return _configError(e.message);
  }
}

/// The `pqt_dart:` section value, or `null` when absent. Keys are
/// stringified while scanning: YAML map keys are scalars, and this mirrors
/// PqtConfig.parseDocument's key handling.
dynamic _findConfigSection(
  /// The root mapping of `analysis_options.yaml`.
  Map<dynamic, dynamic> doc,
) {
  for (final entry in doc.entries) {
    if ('${entry.key}' == ConfigStore.configSectionName) return entry.value;
  }
  return null;
}

/// One project root's cached load state: both files' observable states and
/// the result they produced.
class _CacheEntry {
  /// Last-modified time and size of `pqt_dart.yaml`, or `null` if absent.
  final _FileState yamlState;

  /// Last-modified time and size of `analysis_options.yaml`, or `null` if
  /// absent.
  final _FileState aoState;

  /// The configuration result those file states produced.
  final ConfigResult result;

  /// Records the observed file states and the result they produced.
  _CacheEntry(
    /// State of `pqt_dart.yaml` when loaded.
    this.yamlState,

    /// State of `analysis_options.yaml` when loaded.
    this.aoState,

    /// The cached configuration result.
    this.result,
  );
}
