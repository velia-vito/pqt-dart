import 'package:analyzer/analysis_rule/rule_context.dart';

import 'config.dart';
import 'config_store.dart';

/// The process-wide [ConfigStore] shared by every pqt_dart rule.
///
/// Rules are instantiated once per analysis-server session but see many
/// project roots; the store caches per root and invalidates on file changes.
final ConfigStore sharedConfigStore = ConfigStore();

/// Resolves the [PqtConfig] that applies to the unit behind [context].
///
/// The config file is looked up in the analyzed package's root
/// (`pqt_dart.yaml`). When the context carries no package — for example in
/// unit tests running on virtual file systems — the defaults apply.
PqtConfig pqtConfigFor(RuleContext context, {ConfigStore? store}) {
  final rootPath = context.package?.root.path;
  if (rootPath == null) return PqtConfig.defaults();
  return (store ?? sharedConfigStore).load(rootPath).config;
}
