import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:path/path.dart' as p;

import '../config.dart';
import '../pqt_config_access.dart';
import 'ast_tree.dart';

/// A gate that is open for the library at hand: who reports, the settings, the
/// limit, and where the code is.
typedef Gate = ({
  PqtGateRule rule,
  PqtConfig config,
  int limit,
  RuleContext context,
});

/// Measures one file and reports what is over the limit.
typedef UnitCheck = void Function(Gate gate, CompilationUnit unit);

/// Base of all gates. It reads the settings and hands every file in scope to a
/// check, unless the gate is disabled.
class PqtGateRule extends AnalysisRule {
  /// Key of the gate in the settings.
  final String gate;

  /// What the rule reports.
  final LintCode lint;

  /// Settings that replace those of the analyzed package, for tests.
  final PqtConfig? config;

  /// Measures a file.
  final UnitCheck check;

  /// Whether test files are not measured.
  final bool skipsTests;

  /// Creates a rule for one gate.
  PqtGateRule(
    this.gate,
    this.lint, {
    required super.description,
    required this.check,
    this.config,
    this.skipsTests = false,
  }) : super(name: lint.lowerCaseName);

  @override
  DiagnosticCode get diagnosticCode => lint;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = this.config ?? pqtConfigFor(context);
    if (!config.isEnabled(gate) || !fileInScope(context, config)) return;
    if (skipsTests && isTestFile(context)) return;
    final open = (
      rule: this,
      config: config,
      limit: config.limit(gate) ?? 0,
      context: context,
    );
    registry.addCompilationUnit(this, UnitVisitor((unit) => check(open, unit)));
  }
}

/// Calls a function for each file.
class UnitVisitor extends SimpleAstVisitor<void> {
  /// What to call.
  final void Function(CompilationUnit unit) onUnit;

  /// Creates a visitor that calls [onUnit].
  UnitVisitor(this.onUnit);

  @override
  void visitCompilationUnit(CompilationUnit node) => onUnit(node);
}

/// Reports [arguments] at [name], or at the whole [node] if it has no name.
void reportAtName(
  Gate gate,
  AstNode node,
  Token? name,
  List<Object> arguments,
) {
  if (name != null && !name.isSynthetic) {
    gate.rule.reportAtToken(name, arguments: arguments);
  } else {
    gate.rule.reportAtNode(node, arguments: arguments);
  }
}

/// Reports a file whose [value] is over the limit at its first code token, or
/// at [fallback] if there is no code.
void reportFileWhenOver(
  Gate gate,
  CompilationUnit unit,
  int value, {
  Token? fallback,
}) {
  final anchor = unit.codeTokens.firstOrNull ?? fallback;
  if (value <= gate.limit || anchor == null) return;
  gate.rule.reportAtToken(
    anchor,
    arguments: [fileNameFor(gate.context), value, gate.limit],
  );
}

/// Reports a file with more comments that pass [matches] than allowed.
void checkComments(
  Gate gate,
  CompilationUnit unit,
  bool Function(String comment) matches,
) {
  final found = [
    for (final comment in _commentsIn(unit))
      if (matches(comment.lexeme)) comment,
  ];
  reportFileWhenOver(gate, unit, found.length, fallback: found.firstOrNull);
}

/// All comments of [unit]. They hang off the token behind them.
Iterable<Token> _commentsIn(
  /// The file to search.
  CompilationUnit unit,
) sync* {
  Token? token = unit.beginToken;
  while (token != null) {
    Token? comment = token.precedingComments;
    for (; comment != null; comment = comment.next) {
      yield comment;
    }
    token = token.isEof ? null : token.next;
  }
}

/// Name of the file at hand, for messages.
String fileNameFor(RuleContext context) {
  final path = context.currentUnit?.file.path ?? context.definingUnit.file.path;
  return path.isEmpty ? 'File' : p.basename(path);
}
