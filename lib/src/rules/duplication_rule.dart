import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:path/path.dart' as p;

import '../config.dart';
import '../pqt_config_access.dart';
import '../support/duplicate_store.dart';
import '../support/fingerprint.dart';

/// Reports files whose duplicated-token share exceeds the configured
/// limit (`duplication.limit_percent`, default 5.0 — the gate fires when
/// the share EXCEEDS the limit).
///
/// Measurement (PLAN section 2; probe-verified, NOTES.md):
///
/// * The file is tokenized into the analyzer's non-comment, non-EOF token
///   chain (comments hang off `precedingComments` and never enter the
///   chain; EOF's empty lexeme would act as a constant matching across
///   every file, so it is excluded).
/// * Every window of `duplication.min_tokens` consecutive tokens (k-gram,
///   default 50) is hashed (FNV-1a 64-bit, per-token then fixed-width
///   fold — boundary-safe, no crypto dependency). Clones shorter than
///   min_tokens are invisible by design (idiom noise).
/// * A window is a CLONE when another recorded file has the same gram
///   (cross-file matching through the `.pqt-cache/` store at the project
///   root — only changed files are re-tokenized, parse-only) or the file
///   repeats the gram itself (in-file copy-paste). A token is duplicated
///   when any window covering it is a clone.
/// * The share = duplicated tokens / total tokens * 100; reported once
///   per file at the first duplicated token.
/// * The report names the analyzed file and groups the duplicated
///   regions by the functions containing them (`top level` for tokens
///   outside any function), listing at most five regions — an inline
///   editor diagnostic must stay readable.
///
/// Interpretation note: "global duplicated-token share" (PLAN §2) is read
/// as the FILE's share of tokens whose clones are matched GLOBALLY (across
/// the project's fingerprints) — diagnostics stay file-local and
/// actionable, consistent with every other gate. Without a package root
/// (unit outside any package) there is no store: in-file duplication is
/// still counted, cross-file matching is unavailable.
///
/// The store is process-wide per project root (mirrors the config store);
/// cache corruption self-heals (see [DuplicateStore]).
class DuplicationRule extends AnalysisRule {
  /// The diagnostic code reported by this rule.
  static const LintCode code = LintCode(
    'pqt_duplication',
    '{0} has {1}% duplicated tokens (limit {2}%). Duplicated regions: {3}',
    correctionMessage:
        'Extract the duplicated token sequences into a shared function, '
        'constant, or widget.',
    severity: DiagnosticSeverity.WARNING,
  );

  /// Injected configuration, or null to consult `pqt_dart.yaml` at
  /// analysis time (tests only).
  final PqtConfig? _config;

  /// Injected duplicate store, or null to use the process-wide store for
  /// the analyzed package root (tests only).
  final DuplicateStore? _store;

  /// Creates the rule.
  ///
  /// When the optional [config] argument is omitted, the project's
  /// `pqt_dart.yaml` is consulted at analysis time; when the optional
  /// [store] argument is omitted, the process-wide store for the analyzed
  /// package root is used. Both arguments exist for tests. The arguments
  /// are positional so the private fields can use initializing formals.
  DuplicationRule([
    /// Injected configuration, or null to consult `pqt_dart.yaml` at
    /// analysis time (tests only).
    this._config,

    /// Injected duplicate store, or null to use the process-wide store
    /// for the analyzed package root (tests only).
    this._store,
  ]) : super(
         name: 'pqt_duplication',
         description: 'Duplicated-token share per file.',
       );

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final config = _config ?? pqtConfigFor(context);
    if (!config.isEnabled('duplication') || !fileInScope(context, config)) {
      return;
    }
    final store = _store ?? _storeFor(context);
    registry.addCompilationUnit(
      this,
      _Visitor(
        this,
        config.duplicationLimitPercent,
        config.duplicationMinTokens,
        store,
        context,
      ),
    );
  }

  /// The process-wide store for the analyzed package root, or null when
  /// the unit lives outside any package (no cross-file matching).
  static DuplicateStore? _storeFor(
    /// The analysis context used to locate the package root.
    RuleContext context,
  ) {
    final rootPath = context.package?.root.path;
    if (rootPath == null) return null;
    return duplicateStoreFor(rootPath);
  }
}

/// Hashes every [minTokens]-token window of a file and reports the file's
/// duplicated-token share once it exceeds the configured limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// The rule instance whose diagnostics are reported.
  final DuplicationRule rule;

  /// The configured limit; the gate fires when the share EXCEEDS it.
  final num limitPercent;

  /// The k-gram window size; clones shorter than this are invisible.
  final int minTokens;

  /// The process-wide fingerprint store for cross-file matching, or null
  /// when the unit lives outside any package (in-file matching only).
  final DuplicateStore? store;

  /// The analysis context used to locate source positions.
  final RuleContext context;

  /// Creates the visitor for one file's analysis.
  _Visitor(
    /// The rule instance whose diagnostics are reported.
    this.rule,

    /// The configured limit in percent.
    this.limitPercent,

    /// The k-gram window size in tokens.
    this.minTokens,

    /// The fingerprint store for cross-file matching, or null for
    /// in-file matching only.
    this.store,

    /// The analysis context used to locate source positions.
    this.context,
  );

  /// Gates this file: hashes its token windows, marks the tokens covered
  /// by a clone window, and reports once when the duplicated-token share
  /// exceeds [limitPercent]. The report names the file and groups the
  /// duplicated regions by their enclosing functions; the share, the
  /// anchor and the firing condition are the measurement above,
  /// untouched.
  @override
  void visitCompilationUnit(
    /// The file being analyzed.
    CompilationUnit node,
  ) {
    final tokens = extractTokens(node);
    final total = tokens.length;
    // A clone of at least minTokens tokens cannot exist in a smaller file.
    if (total < minTokens) return;

    final grams = computeGrams(tokens, minTokens);
    final ownCounts = <int, int>{};
    for (final g in grams) {
      ownCounts[g] = (ownCounts[g] ?? 0) + 1;
    }

    // Record this file's fingerprint (tokens are already in hand from the
    // analyzer — no re-parse) and refresh the store BEFORE querying, so
    // the file's own grams are in the index: fileCount >= 2 then means
    // "another file also has this gram".
    final DuplicateStore? store = this.store;
    if (store != null) {
      final unit = context.currentUnit;
      final path = unit?.file.path;
      if (path != null) {
        store.ensureLoaded(minTokens: minTokens, exceptPath: path);
        store.recordFile(
          path: path,
          tokens: tokens,
          minTokens: minTokens,
          content: unit?.content,
        );
      }
    }

    // A window is a clone when another file has the same gram (cross-file)
    // or the file repeats it (in-file copy-paste).
    final duplicatedWindow = List<bool>.filled(grams.length, false);
    for (var i = 0; i < grams.length; i++) {
      duplicatedWindow[i] =
          (store?.fileCountFor(grams[i]) ?? 0) >= 2 ||
          (ownCounts[grams[i]] ?? 0) >= 2;
    }

    // Propagate window flags to tokens: a token is duplicated when any
    // window covering it is a clone (difference array, O(n)).
    final cover = List<int>.filled(total + 1, 0);
    for (var i = 0; i < grams.length; i++) {
      if (!duplicatedWindow[i]) continue;
      cover[i] += 1;
      cover[i + minTokens] -= 1;
    }
    var running = 0;
    var duplicated = 0;
    var firstOffset = -1;
    var firstLength = 0;
    for (var i = 0; i < total; i++) {
      running += cover[i];
      if (running > 0) {
        duplicated++;
        if (firstOffset < 0) {
          firstOffset = tokens[i].offset;
          firstLength = tokens[i].length;
        }
      }
    }

    final percent = duplicated / total * 100;
    if (percent <= limitPercent) return;
    rule.reportAtSourceRange(
      SourceRange(firstOffset, firstLength),
      arguments: [
        _fileNameFor(context),
        percent.toStringAsFixed(1),
        limitPercent.toString(),
        _duplicatedRegions(node, tokens, cover),
      ],
    );
  }
}

/// The message name for the file being analyzed: the visited unit's
/// basename (the path [fileInScope] scopes by), or `File` when no path
/// is available.
String _fileNameFor(
  /// The analysis context locating the visited unit.
  RuleContext context,
) {
  final path = context.currentUnit?.file.path ?? context.definingUnit.file.path;
  return path.isEmpty ? 'File' : p.basename(path);
}

/// The maximum number of duplicated regions listed in the message.
///
/// Rationale: the message is an inline editor diagnostic — an unbounded
/// region list is unreadable on heavily duplicated files, and the five
/// earliest regions (by first duplicated line) are where the extraction
/// work starts; the remaining regions are counted (` (+n more)`), not
/// listed.
const int _regionCap = 5;

/// One function-like declaration's source span, used to attribute
/// duplicated tokens to the function that contains them.
class _FunctionSpan {
  /// The message label of the declaration: its name, or a positional
  /// label when it has none (e.g. an unnamed constructor).
  final String label;

  /// The offset of the declaration's first token.
  final int start;

  /// The offset just past the declaration's last token.
  final int end;

  /// Creates a span record.
  _FunctionSpan(
    /// The message label of the declaration (see [label]).
    this.label,

    /// The offset of the declaration's first token (see [start]).
    this.start,

    /// The offset just past the declaration's last token (see [end]).
    this.end,
  );
}

/// Renders the file's duplicated tokens as a readable region list: one
/// `label (lines a-b)` entry per function-like declaration containing
/// duplicated tokens (a/b = the first/last duplicated line inside it),
/// plus a `top level` entry for duplicated tokens outside any function.
/// Entries are ordered by their first duplicated line; at most
/// [_regionCap] are listed, the rest counted.
String _duplicatedRegions(
  /// The unit whose declarations own the regions.
  CompilationUnit node,

  /// The file's tokens, in source order.
  List<SourceToken> tokens,

  /// The clone-coverage difference array over [tokens] (a positive
  /// running sum marks a duplicated token).
  List<int> cover,
) {
  final lineInfo = node.lineInfo;
  final spans = _functionSpans(node, lineInfo);
  final entries = _attributeRegions(spans, tokens, cover, lineInfo);
  entries.sort((
    /// The first region entry being ordered.
    (String, int, int) a,

    /// The second region entry being ordered.
    (String, int, int) b,
  ) {
    final byFirstLine = a.$2.compareTo(b.$2);
    return byFirstLine != 0 ? byFirstLine : a.$3.compareTo(b.$3);
  });
  final listed = entries.take(_regionCap).map(_formatRegion).join(', ');
  final overflow = entries.length - _regionCap;
  return overflow > 0 ? '$listed (+$overflow more)' : listed;
}

/// Collects the source spans of every function, method and constructor
/// declaration in [node]'s subtree, sorted by ascending start offset.
///
/// Nested local functions are collected as their own spans: the span
/// family is laminar (a nested declaration is fully contained in its
/// enclosing ones), which is what makes the innermost-containment
/// lookup in [_innermostSpanIndex] exact.
List<_FunctionSpan> _functionSpans(
  /// The unit whose declarations are collected.
  CompilationUnit node,

  /// Position source for the positional fallback labels.
  LineInfo lineInfo,
) {
  final spans = <_FunctionSpan>[];

  /// Recursively records [current]'s span when it is function-like,
  /// then walks its subtree.
  void collect(
    /// The node whose subtree is walked.
    AstNode current,
  ) {
    final label = _functionLabel(current, lineInfo);
    if (label != null) {
      spans.add(_FunctionSpan(label, current.offset, current.end));
    }
    for (final child in current.childEntities.whereType<AstNode>()) {
      collect(child);
    }
  }

  collect(node);
  spans.sort(
    (
      /// The earlier span being ordered.
      _FunctionSpan a,

      /// The later span being ordered.
      _FunctionSpan b,
    ) => a.start.compareTo(b.start),
  );
  return spans;
}

/// The message label for [node] when it is a function, method or
/// constructor declaration: the declaration's name, or — when it has
/// no non-synthetic name (in practice: an unnamed constructor) — a
/// positional label. `null` for every other node.
String? _functionLabel(
  /// The node to classify.
  AstNode node,

  /// Position source for the positional fallback label.
  LineInfo lineInfo,
) {
  if (node is FunctionDeclaration) {
    return _labelFor(node.name, 'function', node, lineInfo);
  }
  if (node is MethodDeclaration) {
    return _labelFor(node.name, 'method', node, lineInfo);
  }
  if (node is ConstructorDeclaration) {
    return _labelFor(node.name, 'constructor', node, lineInfo);
  }
  return null;
}

/// Renders one function-like declaration's label: its [name] when the
/// token is real (non-synthetic), else the positional `kind at line N`
/// fallback anchored at [node]'s first line.
String _labelFor(
  /// The declaration's name token, or `null` for an unnamed
  /// constructor.
  Token? name,

  /// The positional fallback's kind word (`function`, `method`,
  /// `constructor`).
  String kind,

  /// The declaration whose first line anchors the positional label.
  AstNode node,

  /// Position source mapping offsets to line numbers.
  LineInfo lineInfo,
) {
  if (name != null && !name.isSynthetic) return name.lexeme;
  return '$kind at line ${lineInfo.getLocation(node.offset).lineNumber}';
}

/// Attributes every duplicated token to the innermost function span
/// containing it and returns one `(label, first line, last line)` entry
/// per owning span, plus a `top level` entry for tokens outside any
/// span. Tokens arrive in source order, so the first line recorded for
/// an owner is its minimum and the last its maximum.
List<(String, int, int)> _attributeRegions(
  /// The declaration spans, sorted by ascending start offset.
  List<_FunctionSpan> spans,

  /// The file's tokens, in source order.
  List<SourceToken> tokens,

  /// The clone-coverage difference array over [tokens].
  List<int> cover,

  /// Position source mapping token offsets to line numbers.
  LineInfo lineInfo,
) {
  /// Owner key -> (first, last) duplicated line; the -1 key is the
  /// top-level bucket (tokens outside every span).
  final ownerLines = <int, (int, int)>{};
  var running = 0;
  for (var i = 0; i < tokens.length; i++) {
    running += cover[i];
    if (running <= 0) continue;
    final offset = tokens[i].offset;
    _recordDuplicated(
      ownerLines,
      spans,
      offset,
      lineInfo.getLocation(offset).lineNumber,
    );
  }
  return [
    for (final entry in ownerLines.entries)
      entry.key < 0
          ? ('top level', entry.value.$1, entry.value.$2)
          : (spans[entry.key].label, entry.value.$1, entry.value.$2),
  ];
}

/// Records one duplicated token's line under its owner in [ownerLines]:
/// the innermost span containing [offset], or the -1 top-level bucket.
/// Tokens arrive in source order, so the first line stored for an owner
/// is its minimum and the last its maximum.
void _recordDuplicated(
  /// The owner-key -> (first, last) line accumulator (-1 = top level).
  Map<int, (int, int)> ownerLines,

  /// The declaration spans, sorted by ascending start offset.
  List<_FunctionSpan> spans,

  /// The duplicated token's offset.
  int offset,

  /// The duplicated token's line number.
  int line,
) {
  final owner = _innermostSpanIndex(spans, offset);
  final existing = ownerLines[owner];
  ownerLines[owner] = (existing?.$1 ?? line, line);
}

/// The index into [spans] (sorted by ascending start) of the innermost
/// span containing [offset], or -1 when no span contains it.
///
/// The spans form a laminar family, so among the spans containing
/// [offset] the one with the greatest start is the innermost; the
/// backward scan from the last span starting at or before [offset]
/// finds it (spans that ended before [offset] are skipped).
int _innermostSpanIndex(
  /// The declaration spans, sorted by ascending start offset.
  List<_FunctionSpan> spans,

  /// The token offset to attribute.
  int offset,
) {
  var lo = 0;
  var hi = spans.length - 1;
  var candidate = -1;
  while (lo <= hi) {
    final mid = lo + (hi - lo) ~/ 2;
    if (spans[mid].start <= offset) {
      candidate = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  for (var i = candidate; i >= 0; i--) {
    if (offset < spans[i].end) return i;
  }
  return -1;
}

/// Renders one region entry as `label (lines a-b)`, or `label (line a)`
/// when the region spans a single line.
String _formatRegion(
  /// One region: (label, first duplicated line, last duplicated line).
  (String, int, int) entry,
) {
  final (String label, int first, int last) = entry;
  final span = first == last ? 'line $first' : 'lines $first-$last';
  return '$label ($span)';
}
