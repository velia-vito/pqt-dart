import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/source_range.dart';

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
    'File has {0}% duplicated tokens, exceeding the limit of {1}%.',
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
  /// exceeds [limitPercent].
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
      arguments: [percent.toStringAsFixed(1), limitPercent.toString()],
    );
  }
}
