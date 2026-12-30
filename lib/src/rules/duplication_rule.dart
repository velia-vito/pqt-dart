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
/// Measurement:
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
/// * What matches is the same control flow, or the same straight-line code
///   with consistently renamed identifiers (see [computeGrams]). Code that
///   Dart, a supertype or a framework dictates is never compared (see
///   [isIgnoredWindow]): only duplication that can be removed counts.
/// * The share = duplicated tokens / total tokens * 100; reported once
///   per file at the first duplicated token.
/// * The report names the analyzed file and groups the duplicated
///   regions by the functions containing them (`top level` for tokens
///   outside any function), listing at most five regions — an inline
///   editor diagnostic must stay readable. Cross-file regions name the
///   counterpart files (`; also in other.dart`); in-file-only regions
///   carry no suffix.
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
    final rootPath = store?.rootPath ?? context.package?.root.path;
    final scan = _Scan(
      rule: this,
      config: config,
      store: store,
      context: context,
      inScope: (
        /// Absolute file path tested against configured scope paths.
        String filePath,
      ) => isFileInScopePaths(filePath, rootPath, config),
    );
    registry.addCompilationUnit(this, _Visitor(scan));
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

/// Bundles configuration and context for one duplication scan.
class _Scan {
  /// The reporting rule instance.
  final DuplicationRule rule;

  /// The active gate configuration supplying limits.
  final PqtConfig config;

  /// The fingerprint store for cross-file matching, or null.
  final DuplicateStore? store;

  /// The analysis context locating the current unit.
  final RuleContext context;

  /// Scope predicate consulted when loading store entries.
  final InScopePredicate inScope;

  /// Configured duplicated-token ceiling in percent.
  num get limitPercent => config.duplicationLimitPercent;

  /// Configured k-gram window size in tokens.
  int get minTokens => config.duplicationMinTokens;

  /// Creates the scan parameters.
  _Scan({
    /// The reporting rule instance.
    required this.rule,

    /// The active gate configuration supplying limits.
    required this.config,

    /// The fingerprint store for cross-file matching, or null.
    required this.store,

    /// The analysis context locating the current unit.
    required this.context,

    /// Scope predicate consulted when loading store entries.
    required this.inScope,
  });
}

/// Computed token, window, and coverage arrays for one unit.
class _ScanData {
  /// Extracted tokens in source order.
  final List<SourceToken> tokens;

  /// K-gram hashes aligned with [tokens].
  final List<int> grams;

  /// Whether each window matches another recorded file.
  final List<bool> crossFileWindow;

  /// Difference array marking tokens covered by clone windows.
  final List<int> cover;

  /// Analyzed file path, or null when unavailable.
  final String? ownPath;

  /// Bundles per-unit duplication arrays.
  _ScanData({
    /// Extracted tokens in source order.
    required this.tokens,

    /// K-gram hashes aligned with [tokens].
    required this.grams,

    /// Whether each window matches another recorded file.
    required this.crossFileWindow,

    /// Difference array marking tokens covered by clone windows.
    required this.cover,

    /// Analyzed file path, or null when unavailable.
    required this.ownPath,
  });
}

/// Hashes every k-gram window of a file and reports the duplicated-token
/// share when it exceeds the configured limit.
class _Visitor extends SimpleAstVisitor<void> {
  /// Shared scan configuration and state.
  final _Scan _scan;

  /// Creates the visitor for one file's analysis.
  _Visitor(
    /// Shared scan configuration and state.
    this._scan,
  );

  /// Scans the compilation unit for duplicated token windows.
  @override
  void visitCompilationUnit(
    /// The file being analyzed.
    CompilationUnit node,
  ) {
    final tokens = extractTokens(node);
    final path = _scan.context.currentUnit?.file.path;
    final store = _scan.store;
    if (tokens.length < _scan.minTokens) {
      if (store != null && path != null) store.evictFile(path);
      return;
    }
    final grams = computeGrams(tokens, _scan.minTokens);
    _recordUnit(_scan, tokens, path);
    final (duplicatedWindow, crossFileWindow) = _classifyWindows(
      tokens,
      grams,
      _scan.minTokens,
      store,
    );
    final cover = _buildCoverage(
      tokens.length,
      duplicatedWindow,
      _scan.minTokens,
    );
    final data = _ScanData(
      tokens: tokens,
      grams: grams,
      crossFileWindow: crossFileWindow,
      cover: cover,
      ownPath: path,
    );
    _reportIfOver(_scan, node, data);
  }
}

/// Loads scoped store entries and records [tokens] for [path].
void _recordUnit(
  /// Active scan configuration.
  _Scan scan,

  /// Extracted tokens of the unit.
  List<SourceToken> tokens,

  /// File path of the unit, if known.
  String? path,
) {
  final store = scan.store;
  if (store == null || path == null) return;
  store.ensureLoaded(
    minTokens: scan.minTokens,
    exceptPath: path,
    inScope: scan.inScope,
  );
  store.recordFile(
    path: path,
    tokens: tokens,
    minTokens: scan.minTokens,
    content: scan.context.currentUnit?.content,
  );
}

/// Classifies each k-gram window as duplicated and/or cross-file,
/// skipping imposed and uniform ones ([isIgnoredWindow]).
(List<bool>, List<bool>) _classifyWindows(
  /// Extracted tokens of the unit.
  List<SourceToken> tokens,

  /// K-gram hashes of the unit.
  List<int> grams,

  /// K-gram window size in tokens.
  int minTokens,

  /// Optional fingerprint store for cross-file counts.
  DuplicateStore? store,
) {
  final ownCounts = <int, int>{};
  final ignored = List<bool>.generate(
    grams.length,
    (i) => isIgnoredWindow(tokens, i, minTokens),
  );
  for (var i = 0; i < grams.length; i++) {
    if (ignored[i]) continue;
    final g = grams[i];
    ownCounts[g] = (ownCounts[g] ?? 0) + 1;
  }
  final duplicated = List<bool>.filled(grams.length, false);
  final crossFile = List<bool>.filled(grams.length, false);
  for (var i = 0; i < grams.length; i++) {
    if (ignored[i]) continue;
    final isCross = (store?.fileCountFor(grams[i]) ?? 0) >= 2;
    crossFile[i] = isCross;
    duplicated[i] = isCross || (ownCounts[grams[i]] ?? 0) >= 2;
  }
  return (duplicated, crossFile);
}

/// Builds a difference array marking tokens covered by clone windows.
List<int> _buildCoverage(
  /// Total token count in the unit.
  int total,

  /// Per-window clone flags.
  List<bool> duplicatedWindow,

  /// K-gram window size.
  int minTokens,
) {
  final cover = List<int>.filled(total + 1, 0);
  for (var i = 0; i < duplicatedWindow.length; i++) {
    if (!duplicatedWindow[i]) continue;
    cover[i] += 1;
    cover[i + minTokens] -= 1;
  }
  return cover;
}

/// Computes the duplicated token count and first duplicated token range.
(int, int, int) _summarizeCoverage(
  /// Extracted tokens of the unit.
  List<SourceToken> tokens,

  /// Clone-coverage difference array.
  List<int> cover,
) {
  var running = 0;
  var duplicated = 0;
  var firstOffset = -1;
  var firstLength = 0;
  for (var i = 0; i < tokens.length; i++) {
    running += cover[i];
    if (running > 0) {
      duplicated++;
      if (firstOffset < 0) {
        firstOffset = tokens[i].offset;
        firstLength = tokens[i].length;
      }
    }
  }
  return (duplicated, firstOffset, firstLength);
}

/// Multiplier converting a ratio in `[0, 1]` to a percentage.
const int _percentMultiplier = 100;

/// Reports the unit when its duplicated-token share exceeds the limit.
void _reportIfOver(
  /// Active scan configuration.
  _Scan scan,

  /// Compilation unit being reported.
  CompilationUnit node,

  /// Per-unit duplication arrays.
  _ScanData data,
) {
  final (duplicated, firstOffset, firstLength) = _summarizeCoverage(
    data.tokens,
    data.cover,
  );
  final percent = duplicated / data.tokens.length * _percentMultiplier;
  if (percent <= scan.limitPercent) return;
  scan.rule.reportAtSourceRange(
    SourceRange(firstOffset, firstLength),
    arguments: [
      _fileNameFor(scan.context),
      percent.toStringAsFixed(1),
      scan.limitPercent.toString(),
      _duplicatedRegions(node, data, scan.store),
    ],
  );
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
/// [_regionCap] are listed, the rest counted. Cross-file regions append
/// `; also in <files>` — the counterpart file names of the region's
/// k-gram windows (see [_counterpartNames]); in-file-only regions carry
/// no suffix (their message form is unchanged).
String _duplicatedRegions(
  /// The unit whose declarations own the regions.
  CompilationUnit node,

  /// Per-unit duplication arrays.
  _ScanData data,

  /// The fingerprint store resolving counterpart names, or null.
  DuplicateStore? store,
) {
  final lineInfo = node.lineInfo;
  final spans = _functionSpans(node, lineInfo);
  final entries = _attributeRegions(spans, data.tokens, data.cover, lineInfo);
  final counterparts = _counterpartNames(spans, data, store);
  return _renderRegions(entries, counterparts);
}

/// Sorts [entries] by line span and formats up to [_regionCap] of them.
String _renderRegions(
  /// Region entries `(owner, label, firstLine, lastLine)`.
  List<(int, String, int, int)> entries,

  /// Owner-keyed counterpart file names for cross-file regions.
  Map<int, List<String>> counterparts,
) {
  entries.sort((
    /// The first region entry being ordered.
    (int, String, int, int) a,

    /// The second region entry being ordered.
    (int, String, int, int) b,
  ) {
    final byFirstLine = a.$3.compareTo(b.$3);
    return byFirstLine != 0 ? byFirstLine : a.$4.compareTo(b.$4);
  });
  final rendered = [
    for (final entry in entries.take(_regionCap))
      _formatRegion(entry, counterparts),
  ];
  final listed = rendered.join(', ');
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
/// containing it and returns one `(owner, label, first line, last line)`
/// entry per owning span — owner being the span's index in [spans], or
/// -1 for the `top level` bucket — plus a `top level` entry for tokens
/// outside any span. The owner key lets the region renderer match
/// counterpart names back to their entry (labels can collide across
/// same-named methods). Tokens arrive in source order, so the first
/// line recorded for an owner is its minimum and the last its maximum.
List<(int, String, int, int)> _attributeRegions(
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
          ? (entry.key, 'top level', entry.value.$1, entry.value.$2)
          : (entry.key, spans[entry.key].label, entry.value.$1, entry.value.$2),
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
/// when the region spans a single line; a cross-file region appends
/// `; also in <names>` from [counterparts] (owner-keyed — see
/// [_counterpartNames]); an entry without counterparts (in-file-only)
/// keeps its plain form.
String _formatRegion(
  /// One region: (owner key, label, first duplicated line, last
  /// duplicated line).
  (int, String, int, int) entry,

  /// Owner-keyed counterpart file names for cross-file regions.
  Map<int, List<String>> counterparts,
) {
  final (int owner, String label, int first, int last) = entry;
  final span = first == last ? 'line $first' : 'lines $first-$last';
  final names = counterparts[owner];
  final suffix = names == null || names.isEmpty
      ? ''
      : '; also in ${names.join(', ')}';
  return '$label ($span$suffix)';
}

/// Resolves the counterpart file names per region owner: every
/// cross-file window is attributed to the innermost function span
/// containing its FIRST token, and the counterpart paths of that
/// window's gram are unioned into the owner's set. A window straddling
/// two functions therefore attributes to the first — the suffix is
/// extraction context, not a precision claim. The analyzed file's own
/// path ([ownPath]) is excluded; names are relativized against the
/// store root ([_relativeName]), sorted for determinism and capped at
/// [_regionCap] with a `(+n more)` marker (mirroring the region cap:
/// the message is an inline editor diagnostic). [store] null — or no
/// cross-file window — yields an empty map: no region names a
/// counterpart.
Map<int, List<String>> _counterpartNames(
  /// The declaration spans, sorted by ascending start offset.
  List<_FunctionSpan> spans,

  /// Per-unit duplication arrays.
  _ScanData data,

  /// The fingerprint store holding the counterpart entries, or null.
  DuplicateStore? store,
) {
  if (store == null) return const <int, List<String>>{};
  final perOwner = _collectOwnerCounterparts(spans, data, store);
  return {
    for (final entry in perOwner.entries)
      entry.key: _capNames(entry.value.toList()..sort()),
  };
}

/// Groups counterpart file paths by the owner of each cross-file window.
Map<int, Set<String>> _collectOwnerCounterparts(
  /// The declaration spans, sorted by ascending start offset.
  List<_FunctionSpan> spans,

  /// Per-unit duplication arrays.
  _ScanData data,

  /// The fingerprint store holding counterpart entries.
  DuplicateStore store,
) {
  final perOwner = <int, Set<String>>{};
  final resolved = <int, List<String>>{};
  for (var i = 0; i < data.grams.length; i++) {
    if (!data.crossFileWindow[i]) continue;
    final gram = data.grams[i];
    final owner = _innermostSpanIndex(spans, data.tokens[i].offset);
    final paths = resolved.putIfAbsent(
      gram,
      () => _resolveCounterparts(store, gram, data.ownPath),
    );
    (perOwner[owner] ??= <String>{}).addAll(paths);
  }
  return perOwner;
}

/// Lists sorted relative counterpart file names for [gram], excluding [ownPath].
List<String> _resolveCounterparts(
  /// Fingerprint store holding recorded files.
  DuplicateStore store,

  /// K-gram hash being looked up.
  int gram,

  /// Analyzed file path to exclude.
  String? ownPath,
) => [
  for (final path in store.filesFor(gram))
    if (path != ownPath) _relativeName(path, store.rootPath),
]..sort();

/// Caps a sorted counterpart-name list at [_regionCap] for display,
/// appending a `(+n more)` marker when names were dropped — mirroring
/// the region cap's rationale: the message is an inline editor
/// diagnostic.
List<String> _capNames(
  /// The owner's sorted counterpart file names.
  List<String> sortedNames,
) {
  final shown = sortedNames.take(_regionCap).toList();
  final extra = sortedNames.length - shown.length;
  if (extra > 0) shown.add('(+$extra more)');
  return shown;
}

/// The message-readable form of a counterpart [path]: relative to the
/// store root when both live under it (`other.dart`), the raw path
/// otherwise — a relativization failure (cross-drive entries, say)
/// degrades to the full path, never throws.
String _relativeName(
  /// The counterpart file's recorded path.
  String path,

  /// The store's project root.
  String rootPath,
) {
  try {
    return p.relative(path, from: rootPath);
  } on p.PathException {
    return path;
  }
}
