import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:path/path.dart' as p;

import '../config.dart';
import '../pqt_config_access.dart';
import '../support/ast_tree.dart';
import '../support/duplicate_store.dart';
import '../support/fingerprint.dart';
import '../support/rule_scaffold.dart';

/// Reports files with a larger share of duplicated tokens than the limit
/// (`duplication.limit_percent`, default 5.0).
///
/// Every stretch of `duplication.min_tokens` tokens (default 50) is compared
/// with the rest of the file and, through the [DuplicateStore] of the package,
/// with all other files in scope. What matches is the same control flow, or the
/// same straight-line code with consistently renamed identifiers (see
/// [computeGrams]). Code that Dart, a supertype or a framework dictates is never
/// compared (see [isIgnoredWindow]): only duplication that can be removed
/// counts.
///
/// There is one report per file, at the first duplicated token. It names up to
/// five functions with duplicated code, and the other files that have it too.
class DuplicationRule extends PqtGateRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_duplication',
    '{0} has {1}% duplicated tokens (limit {2}%). Duplicated regions: {3}',
    correctionMessage:
        'Extract the duplicated token sequences into a shared function, '
        'constant, or widget.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Creates the rule. Without [config] and [store], the settings and the store
  /// of the package apply.
  DuplicationRule([PqtConfig? config, DuplicateStore? store])
    : super(
        'duplication',
        code,
        description: 'Duplicated-token share per file.',
        config: config,
        check: (gate, unit) => _checkFile(
          gate,
          unit,
          store ?? _storeOf(gate.context.package?.root.path),
        ),
      );
}

/// The store of the package at [rootPath], if there is one.
DuplicateStore? _storeOf(
  /// Root of the analyzed package.
  String? rootPath,
) => rootPath == null ? null : duplicateStoreFor(rootPath);

/// Reports [unit] when too much of it is duplicated.
void _checkFile(
  /// The open gate.
  Gate gate,

  /// The file to measure.
  CompilationUnit unit,

  /// Knows the other files.
  DuplicateStore? store,
) {
  final config = gate.config;
  final minTokens = config.duplicationMinTokens;
  final tokens = extractTokens(unit);
  final file = gate.context.currentUnit;
  final isShort = tokens.length < minTokens;
  if (store != null && file != null) {
    final path = file.file.path;
    if (isShort) return store.evictFile(path);
    store
      ..ensureLoaded(
        minTokens: minTokens,
        exceptPath: path,
        inScope: (other) => isFileInScopePaths(other, store.rootPath, config),
      )
      ..recordFile(
        path: path,
        tokens: tokens,
        minTokens: minTokens,
        content: file.content,
      );
  }
  if (isShort) return;
  final copies = _copiesIn(tokens, minTokens, store);
  final percent = copies.tokens.length / tokens.length * _percent;
  if (percent <= config.duplicationLimitPercent) return;
  final first = copies.tokens.first;
  gate.rule.reportAtSourceRange(
    SourceRange(first.offset, first.length),
    arguments: [
      fileNameFor(gate.context),
      percent.toStringAsFixed(1),
      '${config.duplicationLimitPercent}',
      _describe(unit, copies, store, file?.file.path),
    ],
  );
}

/// Turns a share into percent.
const int _percent = 100;

/// The duplicated tokens of a file, and the offsets of the stretches that other
/// files have too, with their grams.
typedef _Copies = ({List<SourceToken> tokens, List<(int, int)> shared});

/// Finds what is duplicated in [tokens].
_Copies _copiesIn(
  /// All tokens of the file.
  List<SourceToken> tokens,

  /// Length of a stretch.
  int minTokens,

  /// Knows the other files.
  DuplicateStore? store,
) {
  final grams = computeGrams(tokens, minTokens);
  final compared = [
    for (var i = 0; i < grams.length; i++)
      if (!isIgnoredWindow(tokens, i, minTokens)) i,
  ];
  final counts = <int, int>{};
  for (final i in compared) {
    counts.update(grams[i], (count) => count + 1, ifAbsent: () => 1);
  }
  final copies = (tokens: <SourceToken>[], shared: <(int, int)>[]);
  var next = 0;
  for (final i in compared) {
    final isShared = (store?.fileCountFor(grams[i]) ?? 0) > 1;
    if (isShared) copies.shared.add((tokens[i].offset, grams[i]));
    if (!isShared && counts[grams[i]] == 1) continue;
    for (next = math.max(next, i); next < i + minTokens; next++) {
      copies.tokens.add(tokens[next]);
    }
  }
  return copies;
}

/// A function and where it is in the file.
typedef _Span = ({String label, int start, int end});

/// How many regions are named, and how many files for each.
const int _mostNames = 5;

/// Lists the functions with duplicated code in source order, with their lines
/// and the other files that have it.
String _describe(
  /// The analyzed file.
  CompilationUnit unit,

  /// What is duplicated in it.
  _Copies copies,

  /// Knows the other files.
  DuplicateStore? store,

  /// Path of the analyzed file.
  String? ownPath,
) {
  final spans = _functionsIn(unit);

  /// The innermost function around a place.
  _Span around(
    /// A place in the file.
    int offset,
  ) => spans.lastWhere((it) => it.start <= offset && offset < it.end);

  final lines = <_Span, List<int>>{};
  for (final token in copies.tokens) {
    final line = unit.lineInfo.getLocation(token.offset).lineNumber;
    lines.putIfAbsent(around(token.offset), () => []).add(line);
  }
  final files = <_Span, Set<String>>{};
  final known = <int, Set<String>>{};
  for (final (offset, gram) in copies.shared) {
    final others = known.putIfAbsent(gram, () => store!.filesFor(gram));
    files.putIfAbsent(around(offset), () => {}).addAll(others);
  }
  final regions = lines.entries.toList()
    ..sort((a, b) {
      final byFirst = a.value.first.compareTo(b.value.first);
      return byFirst != 0 ? byFirst : a.value.last.compareTo(b.value.last);
    });
  return _capped([
    for (final MapEntry(key: span, value: List(:first, :last)) in regions)
      '${span.label} (${first == last ? 'line $first' : 'lines $first-$last'}'
          '${_alsoIn(files[span], ownPath, store?.rootPath)})',
  ], ' ');
}

/// Names the files other than [ownPath], relative to the package.
String _alsoIn(
  /// Paths of files with the same code.
  Set<String>? paths,

  /// Path of the analyzed file.
  String? ownPath,

  /// Root of the package.
  String? rootPath,
) {
  final names = [
    for (final path in paths ?? const <String>{})
      if (path != ownPath) p.relative(path, from: rootPath),
  ]..sort();
  return names.isEmpty ? '' : '; also in ${_capped(names, ', ')}';
}

/// Joins the first few [names], and says behind [gap] how many more there are.
String _capped(
  /// What to list.
  List<String> names,

  /// What stands before the number.
  String gap,
) {
  final listed = names.take(_mostNames).join(', ');
  final more = names.length - _mostNames;
  return more > 0 ? '$listed$gap(+$more more)' : listed;
}

/// All functions with a name in [unit], outer ones before those in them. The
/// first stands for everything outside of them.
List<_Span> _functionsIn(
  /// The analyzed file.
  CompilationUnit unit,
) {
  final spans = <_Span>[(label: 'top level', start: 0, end: unit.end + 1)];
  unit.walk((node) {
    final (name, kind) = switch (node) {
      FunctionDeclaration(:final name) => (name, 'function'),
      MethodDeclaration(:final name) => (name, 'method'),
      ConstructorDeclaration(:final name) => (name, 'constructor'),
      _ => (null, null),
    };
    if (kind == null) return;
    final line = unit.lineInfo.getLocation(node.offset).lineNumber;
    final label = name == null || name.isSynthetic
        ? '$kind at line $line'
        : name.lexeme;
    spans.add((label: label, start: node.offset, end: node.end));
  });
  return spans;
}
