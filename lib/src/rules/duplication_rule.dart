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
    final rootPath = context.package?.root.path;
    registry.addCompilationUnit(
      this,
      _Visitor(
        this,
        config.duplicationLimitPercent,
        config.duplicationMinTokens,
        store,
        context,
        // Scope predicate for the store load (T8 wiring): entries
        // outside the project's current paths/exclude scope are dropped
        // on load; the default (empty) config keeps every file.
        (filePath) => isFileInScopePaths(filePath, rootPath, config),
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

  /// Scope predicate for the store load: consulted per loaded entry, an
  /// entry outside the project's current `paths`/`exclude` scope is
  /// dropped from memory AND disk (T8 wiring — see
  /// [DuplicateStore.ensureLoaded]).
  final InScopePredicate inScope;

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

    /// Scope predicate for the store load (see [inScope]).
    this.inScope,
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
    final DuplicateStore? store = this.store;
    final String? path = context.currentUnit?.file.path;
    // A clone of at least minTokens tokens cannot exist in a smaller
    // file. Drop any stale fingerprint for it first (T8 wiring —
    // [DuplicateStore.evictFile]): without eviction the old entry would
    // keep counting toward cross-file matches after the file stopped
    // being fingerprinted.
    if (total < minTokens) {
      if (store != null && path != null) store.evictFile(path);
      return;
    }

    final grams = computeGrams(tokens, minTokens);
    final ownCounts = <int, int>{};
    for (final g in grams) {
      ownCounts[g] = (ownCounts[g] ?? 0) + 1;
    }

    // Record this file's fingerprint (tokens are already in hand from the
    // analyzer — no re-parse) and refresh the store BEFORE querying, so
    // the file's own grams are in the index: fileCount >= 2 then means
    // "another file also has this gram". The load applies the project's
    // current scope (T8 wiring — [inScope]).
    if (store != null && path != null) {
      store.ensureLoaded(
        minTokens: minTokens,
        exceptPath: path,
        inScope: inScope,
      );
      store.recordFile(
        path: path,
        tokens: tokens,
        minTokens: minTokens,
        content: context.currentUnit?.content,
      );
    }

    // A window is a clone when another file has the same gram (cross-file)
    // or the file repeats it (in-file copy-paste). Cross-file windows are
    // tracked separately: they alone name counterpart files in the
    // region entries (see [_counterpartNames]).
    final duplicatedWindow = List<bool>.filled(grams.length, false);
    final crossFileWindow = List<bool>.filled(grams.length, false);
    for (var i = 0; i < grams.length; i++) {
      final crossFile = (store?.fileCountFor(grams[i]) ?? 0) >= 2;
      crossFileWindow[i] = crossFile;
      duplicatedWindow[i] = crossFile || (ownCounts[grams[i]] ?? 0) >= 2;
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
        _duplicatedRegions(
          node,
          tokens,
          cover,
          grams: grams,
          crossFileWindow: crossFileWindow,
          store: store,
          ownPath: path,
        ),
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
/// [_regionCap] are listed, the rest counted. Cross-file regions append
/// `; also in <files>` — the counterpart file names of the region's
/// k-gram windows (see [_counterpartNames]); in-file-only regions carry
/// no suffix (their message form is unchanged).
String _duplicatedRegions(
  /// The unit whose declarations own the regions.
  CompilationUnit node,

  /// The file's tokens, in source order.
  List<SourceToken> tokens,

  /// The clone-coverage difference array over [tokens] (a positive
  /// running sum marks a duplicated token).
  List<int> cover, {

  /// The file's k-gram hashes, in source order (window i covers the
  /// tokens starting at index i).
  required List<int> grams,

  /// Per-window cross-file flag (parallel to [grams]): true when another
  /// recorded file also has the gram.
  required List<bool> crossFileWindow,

  /// The fingerprint store resolving counterpart names, or null
  /// (in-file matching only — no region ever names a counterpart).
  required DuplicateStore? store,

  /// The analyzed file's own path, excluded from the counterpart names.
  required String? ownPath,
}) {
  final lineInfo = node.lineInfo;
  final spans = _functionSpans(node, lineInfo);
  final entries = _attributeRegions(spans, tokens, cover, lineInfo);
  final counterparts = _counterpartNames(
    spans,
    tokens,
    grams,
    crossFileWindow,
    store,
    ownPath,
  );
  entries.sort((
    /// The first region entry being ordered.
    (int, String, int, int) a,

    /// The second region entry being ordered.
    (int, String, int, int) b,
  ) {
    final byFirstLine = a.$3.compareTo(b.$3);
    return byFirstLine != 0 ? byFirstLine : a.$4.compareTo(b.$4);
  });
  final rendered = <String>[];
  for (final entry in entries.take(_regionCap)) {
    rendered.add(_formatRegion(entry, counterparts));
  }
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

  /// The file's tokens, in source order (window i starts at token i).
  List<SourceToken> tokens,

  /// The file's k-gram hashes, in source order.
  List<int> grams,

  /// Per-window cross-file flag (parallel to [grams]).
  List<bool> crossFileWindow,

  /// The fingerprint store holding the counterpart entries, or null.
  DuplicateStore? store,

  /// The analyzed file's own path, excluded from the names.
  String? ownPath,
) {
  if (store == null) return const <int, List<String>>{};
  // Owner key -> union of counterpart paths over its attributed grams.
  final perOwner = <int, Set<String>>{};
  // One filesFor scan per distinct gram, memoized: a gram can head
  // several windows.
  final resolved = <int, List<String>>{};
  for (var i = 0; i < grams.length; i++) {
    if (!crossFileWindow[i]) continue;
    final owner = _innermostSpanIndex(spans, tokens[i].offset);
    var paths = resolved[grams[i]];
    if (paths == null) {
      paths = [
        for (final path in store.filesFor(grams[i]))
          if (path != ownPath) _relativeName(path, store.rootPath),
      ]..sort();
      resolved[grams[i]] = paths;
    }
    (perOwner[owner] ??= <String>{}).addAll(paths);
  }
  return {
    for (final entry in perOwner.entries)
      entry.key: _capNames(entry.value.toList()..sort()),
  };
}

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
