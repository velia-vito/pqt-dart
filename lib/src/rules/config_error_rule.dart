import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

import '../config_store.dart';
import '../pqt_config_access.dart';
import '../support/ast_tree.dart';
import '../support/rule_scaffold.dart';

/// Reports settings that cannot be used, so that the defaults do not apply
/// unnoticed. It is no gate and cannot be disabled.
///
/// Each package gets one report per run: the first file that is analyzed keeps
/// it, also when it is analyzed again.
class ConfigErrorRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_config_error',
    'Invalid pqt_dart.yaml; default settings are in effect: {0}',
    correctionMessage: 'Fix the config file, or delete it to use the defaults.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Reads the settings, if it is not the shared one.
  final ConfigStore? store;

  /// The file with the report of each package.
  final Map<String, String> _reportedIn = {};

  /// Creates the rule.
  ConfigErrorRule([this.store])
    : super(
        name: 'pqt_config_error',
        description: 'Unusable pqt_dart.yaml surfaced as a diagnostic.',
      );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) => registry.addCompilationUnit(
    this,
    UnitVisitor((unit) => _check(unit, context)),
  );

  /// Reports the error of the package, if this is the file for it.
  void _check(
    /// The file at hand.
    CompilationUnit unit,

    /// Where it is.
    RuleContext context,
  ) {
    final message = pqtConfigResultFor(context, store: store).errorMessage;
    if (message == null) return;
    final path = context.definingUnit.file.path;
    final package = context.package?.root.path ?? path;
    if (_reportedIn.putIfAbsent(package, () => path) != path) return;
    final anchor = unit.codeTokens.firstOrNull;
    reportAtSourceRange(
      SourceRange(anchor?.offset ?? 0, anchor?.length ?? 0),
      arguments: [message],
    );
  }
}
