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

/// Resolves the full [ConfigResult] that applies to the unit behind
/// [context] — the usable configuration plus any config-file error.
///
/// The config file is looked up in the analyzed package's root
/// (`pqt_dart.yaml`). When the context carries no package — for example
/// outside any package — the defaults apply, without an error.
ConfigResult pqtConfigResultFor(RuleContext context, {ConfigStore? store}) {
  final rootPath = context.package?.root.path;
  if (rootPath == null) {
    return ConfigResult(config: PqtConfig.defaults());
  }
  return (store ?? sharedConfigStore).load(rootPath);
}

/// Resolves the [PqtConfig] that applies to the unit behind [context].
///
/// The config file is looked up in the analyzed package's root
/// (`pqt_dart.yaml`). When the context carries no package — for example in
/// unit tests running on virtual file systems — the defaults apply.
///
/// Config errors are dropped here; [ConfigErrorRule] surfaces them as
/// diagnostics via [pqtConfigResultFor].
PqtConfig pqtConfigFor(RuleContext context, {ConfigStore? store}) =>
    pqtConfigResultFor(context, store: store).config;

/// Whether the library behind [context] is in the scope selected by the
/// config's `paths`/`exclude` patterns (DECISION 2026-12-15, NOTES.md).
///
/// Scope is decided by the library's DEFINING file ([RuleContext.
/// definingUnit] — non-null while node processors are being registered):
/// parts and augmentations follow their defining unit. Patterns are
/// matched against the file's path RELATIVE to the analyzed package's
/// root, slash-normalized; see [scopeMatches] for the pattern semantics.
/// Empty pattern lists (the default) select every file; when the context
/// carries no package, the file's full path is matched instead.
bool fileInScope(RuleContext context, PqtConfig config) {
  final paths = config.paths;
  final exclude = config.exclude;
  if (paths.isEmpty && exclude.isEmpty) return true;
  final file = context.definingUnit.file;
  final rootPath = context.package?.root.path;
  final relative = rootPath == null
      ? file.path
      : p.relative(file.path, from: rootPath);
  final slashPath = relative.replaceAll(r'\', '/');
  if (paths.isNotEmpty &&
      !paths.any((pattern) => scopeMatches(pattern, slashPath))) {
    return false;
  }
  return !exclude.any((pattern) => scopeMatches(pattern, slashPath));
}
