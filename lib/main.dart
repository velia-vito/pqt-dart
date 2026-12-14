/// pqt_dart — a Dart analysis server plugin enforcing code-quality gates.
///
/// This file is the plugin entry point required by the analysis server: it
/// must expose a top-level `plugin` variable. See the package README for the
/// gate list and configuration reference.
library;

import 'src/pqt_plugin.dart';

/// The plugin instance loaded by the Dart analysis server.
final plugin = PqtDartPlugin();
