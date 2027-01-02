import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:path/path.dart' as p;

import 'config.dart';
import 'config_store.dart';
import 'support/scope_filter.dart';

/// The process-wide [ConfigStore] shared by every pqt_dart rule.
///
/// Rules are instantiated once per analysis-server session but see many
/// project roots; the store caches per root and invalidates on file changes.
final ConfigStore sharedConfigStore = ConfigStore();

/// The settings for the library behind [context], with the error if they cannot
/// be used. Outside of a package, the defaults apply.
ConfigResult pqtConfigResultFor(RuleContext context, {ConfigStore? store}) {
  final rootPath = context.package?.root.path;
  return rootPath == null
      ? ConfigResult(config: PqtConfig.defaults())
      : (store ?? sharedConfigStore).load(rootPath);
}

/// The settings for the library behind [context]. Errors in them are left to
/// the rule for that.
PqtConfig pqtConfigFor(RuleContext context) =>
    pqtConfigResultFor(context).config;

/// Whether the library behind [context] is in the scope of [config]. The file
/// that defines it decides for its parts as well.
bool fileInScope(RuleContext context, PqtConfig config) => isFileInScopePaths(
  context.definingUnit.file.path,
  context.package?.root.path,
  config,
);

/// Whether the file at [filePath] is in the scope of [config]: one of `paths`
/// matches it, if there are any, and none of `exclude` does (see
/// [scopeMatches]). Patterns are for paths in the package at [rootPath], or for
/// whole ones without a package.
bool isFileInScopePaths(String filePath, String? rootPath, PqtConfig config) {
  final relative = rootPath == null
      ? filePath
      : p.relative(filePath, from: rootPath);

  /// Whether a pattern matches the file.
  bool matches(
    /// One of the settings.
    String pattern,
  ) => scopeMatches(pattern, relative.replaceAll(r'\', '/'));
  return (config.paths.isEmpty || config.paths.any(matches)) &&
      !config.exclude.any(matches);
}

/// Top-level folders of a package that hold its tests.
const List<String> _testFolders = <String>[
  'test',
  'integration_test',
  'test_driver',
];

/// Whether the library behind [context] is a test or a helper of tests: it is
/// in one of the package's test folders.
bool isTestFile(RuleContext context) {
  final rootPath = context.package?.root.path;
  if (rootPath == null) return false;
  final path = p.relative(context.definingUnit.file.path, from: rootPath);
  return _testFolders.contains(p.split(path).first);
}
