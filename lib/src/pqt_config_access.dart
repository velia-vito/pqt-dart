import 'package:analyzer/analysis_rule/rule_context.dart';

import 'config.dart';
import 'config_store.dart';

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
