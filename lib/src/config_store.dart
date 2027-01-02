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

  /// What was loaded for each project root, and the state of both files then.
  final Map<String, (_FileState, _FileState, ConfigResult)> _cache = {};

  /// Loads the configuration for the project rooted at [rootPath].
  ///
  /// A missing config source is normal and yields defaults without an error.
  /// A missing or unreadable root yields defaults without caching.
  ConfigResult load(String rootPath) {
    final dedicated = File(p.join(rootPath, configFileName));
    final options = File(p.join(rootPath, analysisOptionsFileName));
    final _FileState dedicatedState;
    final _FileState optionsState;
    try {
      dedicatedState = _stateOf(dedicated);
      optionsState = _stateOf(options);
    } on FileSystemException {
      return ConfigResult(config: PqtConfig.defaults());
    }
    if (_cache[rootPath] case (final before, final optionsBefore, final result)
        when before == dedicatedState && optionsBefore == optionsState) {
      return result;
    }
    final result = switch ((dedicatedState, optionsState)) {
      (_?, _) => _read(
        configFileName,
        () => PqtConfig.parseYaml(
          dedicated.readAsStringSync(),
          origin: dedicated.path,
        ),
      ),
      (_, _?) => _read(analysisOptionsFileName, () => _sectionIn(options)),
      _ => ConfigResult(config: PqtConfig.defaults()),
    };
    _cache[rootPath] = (dedicatedState, optionsState, result);
    return result;
  }
}

/// When [file] was changed and how large it is, or null if it does not exist.
_FileState _stateOf(
  /// The file to look at.
  File file,
) => file.existsSync() ? (file.lastModifiedSync(), file.lengthSync()) : null;

/// Reads the settings in `analysis_options.yaml`.
PqtConfig _sectionIn(
  /// The file to read.
  File file,
) {
  final doc = loadYaml(file.readAsStringSync());
  if (doc == null) return PqtConfig.defaults();
  if (doc is! Map) {
    throw PqtConfigException(
      'top level of ${ConfigStore.analysisOptionsFileName} must be a mapping',
    );
  }
  return PqtConfig.parseDocument(
    doc[ConfigStore.configSectionName],
    where:
        '${ConfigStore.analysisOptionsFileName} '
        '(${ConfigStore.configSectionName} section)',
  );
}

/// Calls [read], and returns the defaults with a message if that fails.
ConfigResult _read(
  /// Name of the file, for messages.
  String fileName,

  /// Reads and checks the settings.
  PqtConfig Function() read,
) {
  final String message;
  try {
    return ConfigResult(config: read());
  } on PqtConfigException catch (e) {
    message = e.message;
  } on FileSystemException catch (e) {
    message = 'Could not read $fileName: ${e.message}';
  } on YamlException catch (e) {
    message = 'Could not parse $fileName: ${e.message}';
  }
  return ConfigResult(config: PqtConfig.defaults(), errorMessage: message);
}
