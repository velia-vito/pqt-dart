import 'package:yaml/yaml.dart';

/// Raised for every invalid pqt_dart config source (malformed, unknown
/// gate/key, out-of-range value): `pqt_dart.yaml` or the `pqt_dart:` section
/// of `analysis_options.yaml` (see ConfigStore). The [message] names the
/// offending key and location so config errors can surface as diagnostics
/// (plugins cannot print).
class PqtConfigException implements Exception {
  final String message;

  PqtConfigException(this.message);

  @override
  String toString() => 'PqtConfigException: $message';
}

/// Parsed, validated view of the pqt_dart config at the analyzed project
/// root — either `pqt_dart.yaml` or the `pqt_dart:` section of
/// `analysis_options.yaml` (see ConfigStore for precedence).
///
/// Schema (top-level keys `paths`, `exclude`, `gates`):
///
/// ```yaml
/// paths:            # optional; scope selectors (default: all files)
///   - lib
/// exclude:          # optional; applied after paths
///   - '**/*.g.dart'
/// gates:
///   cognitive:      # numeric gates accept: enabled, limit (positive int)
///     limit: 20
///   doc_comment:    # accepts: enabled, check_private (bool)
///     check_private: false
///   duplication:    # accepts: enabled, limit_percent ([0,100]), min_tokens (int >= 2)
///     limit_percent: 2.5
///     min_tokens: 70
/// ```
///
/// Gate keys omit the `pqt_` prefix (rule codes keep it:
/// `// ignore: pqt_dart/<rule_code>`). Partial overrides merge onto defaults.
///
/// `paths`/`exclude` select the files the gates apply to: a wildcard-free
/// pattern is a segment-boundary path prefix (`lib` selects `lib/**` but
/// never `libx/`); a pattern containing `*` or `?` is a segment-wise glob
/// (`**` spans segments, `*`/`?` stay inside one). Patterns match the
/// path relative to the project root (case-sensitive); a library is in
/// scope when its DEFINING file matches — parts follow their defining
/// unit. In scope = selected by `paths` (when non-empty) AND not excluded.
///
/// Numeric gates fire when the metric EXCEEDS the limit — except
/// `maintainability_index`, where a high index is good and the gate fires
/// BELOW the limit (default 40; validated to [1, 100] — the index itself
/// runs from 0 to 100, so a higher limit could never fire).
/// `await_in_loop`, `flag_arguments` and `swallowed_errors` additionally
/// accept `limit: 0` (fire on any occurrence); every other numeric gate
/// requires a positive limit.
class PqtConfig {
  /// Every known gate name.
  static const Set<String> gateNames = <String>{
    'cognitive',
    'coupling',
    'cyclomatic_complexity',
    'argument_count',
    'statement_count',
    'halstead_volume',
    'call_nesting',
    'nesting',
    'doc_comment',
    'sloc',
    'class_sloc',
    'maintainability_index',
    'class_cohesion',
    'response_for_class',
    'flag_arguments',
    'debt_markers',
    'ignore_budget',
    'magic_numbers',
    'await_in_loop',
    'sync_in_async',
    'unawaited_dependency',
    'swallowed_errors',
    'duplication',
  };

  /// The normalized config parts, stored as-is; every instance method
  /// reads this one field, keeping the class a single cohesive component
  /// (the parsing machinery lives in top-level functions below).
  final _ConfigParts _data;

  /// Builds a config from normalized parts.
  ///
  /// Private: the only callers are [defaults] and [_Accumulator.build]
  /// (reached through [parseYaml] and [parseDocument]), which pass
  /// immutable or freshly-created collections. Callers must not pass
  /// mutable ones — the config stores them as-is.
  PqtConfig._(
    /// The normalized parts, stored as-is.
    _ConfigParts parts,
  ) : _data = parts;

  /// The documented defaults: every gate enabled, limits per the gate table,
  /// `checkPrivateDocs` true, duplication 5.0% / 50 tokens, empty paths.
  factory PqtConfig.defaults() {
    return PqtConfig._((
      paths: const <String>[],
      exclude: const <String>[],
      enabled: {for (final gate in gateNames) gate: true},
      limits: Map<String, int>.of(_defaultLimits),
      checkPrivateDocs: true,
      duplicationLimitPercent: _defaultDuplicationLimitPercent,
      duplicationMinTokens: _defaultDuplicationMinTokens,
      ignoreBudgetPqtOnly: true,
      positionalLimits: const <String, int>{},
      namedLimits: const <String, int>{},
    ));
  }

  /// Parses `pqt_dart.yaml` content. Empty/absent content yields defaults.
  ///
  /// [origin] names the source in error messages (e.g. the config file path).
  /// Throws [PqtConfigException] on any violation.
  factory PqtConfig.parseYaml(String source, {String? origin}) {
    final where = origin ?? 'pqt_dart.yaml';
    return _parseDocument(_loadYaml(source, where), where);
  }

  /// Parses an already-extracted config document: the top-level mapping of
  /// `pqt_dart.yaml`, or the `pqt_dart:` section of `analysis_options.yaml`
  /// (see ConfigStore). `null` — absent or empty content — yields defaults.
  ///
  /// [where] names the source in error messages. Throws
  /// [PqtConfigException] on any violation.
  static PqtConfig parseDocument(dynamic doc, {required String where}) =>
      _parseDocument(doc, where);

  /// Prefixes selecting the files this config applies to (default: all).
  List<String> get paths => _data.paths;

  /// Prefixes/patterns excluded after [paths].
  List<String> get exclude => _data.exclude;

  /// Whether gate [gate] is enabled. Throws [ArgumentError] if unknown.
  bool isEnabled(String gate) {
    _requireKnownGate(gate);
    return _data.enabled[gate]!;
  }

  /// The integer limit of gate [gate]; `null` for gates without one
  /// (`doc_comment`, `duplication`). Throws [ArgumentError] if unknown.
  int? limit(String gate) {
    _requireKnownGate(gate);
    return _data.limits[gate];
  }

  /// Duplicated-token share ceiling (percent, [0, 100]); default 5.0.
  num get duplicationLimitPercent => _data.duplicationLimitPercent;

  /// Minimum token count for a duplicated-block report; default 50,
  /// validated to be at least 2 (a 1-token window is degenerate).
  int get duplicationMinTokens => _data.duplicationMinTokens;

  /// Whether private/local named functions require doc comments.
  bool get checkPrivateDocs => _data.checkPrivateDocs;

  /// Whether `ignore_budget` counts only `pqt_dart` suppressions.
  bool get ignoreBudgetPqtOnly => _data.ignoreBudgetPqtOnly;

  /// Optional positional-parameter limit override for [gate]
  /// (`argument_count` or `flag_arguments`).
  int? positionalLimit(String gate) {
    _requireKnownGate(gate);
    return _data.positionalLimits[gate];
  }

  /// Optional named-parameter limit override for [gate]
  /// (`argument_count` or `flag_arguments`).
  int? namedLimit(String gate) {
    _requireKnownGate(gate);
    return _data.namedLimits[gate];
  }
}

/// Mutable parse accumulator: starts from the defaults, receives validated
/// values from the top-level parse helpers, builds the final config.
class _Accumulator {
  /// Scope prefixes selecting the files the gates apply to.
  List<String> paths;

  /// Patterns excluded after paths.
  List<String> exclude;

  /// Whether private/local named functions require doc comments.
  bool checkPrivateDocs;

  /// Whether `ignore_budget` counts only `pqt_dart` suppressions.
  bool ignoreBudgetPqtOnly;

  /// Duplicated-token share ceiling (percent).
  num duplicationLimitPercent;

  /// Minimum token count for a duplicated-block report.
  int duplicationMinTokens;

  /// Per-gate enabled flags; mutable while parsing.
  final Map<String, bool> enabled;

  /// Per-gate integer limits; mutable while parsing.
  final Map<String, int> limits;

  /// Optional positional-parameter limit overrides per gate.
  final Map<String, int> positionalLimits;

  /// Optional named-parameter limit overrides per gate.
  final Map<String, int> namedLimits;

  /// Seeds every field from [defaults]; maps are copied so the defaults
  /// stay untouched.
  _Accumulator(
    /// The config whose values seed the accumulator.
    PqtConfig defaults,
  ) : paths = defaults._data.paths,
      exclude = defaults._data.exclude,
      enabled = Map<String, bool>.of(defaults._data.enabled),
      limits = Map<String, int>.of(defaults._data.limits),
      positionalLimits = Map<String, int>.of(defaults._data.positionalLimits),
      namedLimits = Map<String, int>.of(defaults._data.namedLimits),
      checkPrivateDocs = defaults._data.checkPrivateDocs,
      ignoreBudgetPqtOnly = defaults._data.ignoreBudgetPqtOnly,
      duplicationLimitPercent = defaults._data.duplicationLimitPercent,
      duplicationMinTokens = defaults._data.duplicationMinTokens;

  /// Freezes the accumulated values into an immutable [PqtConfig].
  PqtConfig build() => PqtConfig._((
    paths: paths,
    exclude: exclude,
    enabled: enabled,
    limits: limits,
    checkPrivateDocs: checkPrivateDocs,
    ignoreBudgetPqtOnly: ignoreBudgetPqtOnly,
    duplicationLimitPercent: duplicationLimitPercent,
    duplicationMinTokens: duplicationMinTokens,
    positionalLimits: positionalLimits,
    namedLimits: namedLimits,
  ));
}

/// One gate spec's validated values (null = key not present).
class _GateValues {
  /// Validated `enabled` value (null = key absent).
  bool? enabled;

  /// Validated integer limit (null = key absent).
  int? limit;

  /// Validated `check_private` value (null = key absent).
  bool? checkPrivate;

  /// Validated `limit_percent` value (null = key absent).
  num? percent;

  /// Validated `min_tokens` value (null = key absent).
  int? minTokens;

  /// Validated `positional_limit` value (null = key absent).
  int? positionalLimit;

  /// Validated `named_limit` value (null = key absent).
  int? namedLimit;

  /// Validated `pqt_only` value for `ignore_budget` (null = key absent).
  bool? pqtOnly;
}

/// Normalized config parts stored as-is by [PqtConfig._]: callers pass
/// immutable or freshly-created collections — the config stores them
/// unchanged. All seven fields are required by the record type: a
/// partial literal is a compile error.
typedef _ConfigParts = ({
  List<String> paths,
  List<String> exclude,
  Map<String, bool> enabled,
  Map<String, int> limits,
  bool checkPrivateDocs,
  bool ignoreBudgetPqtOnly,
  num duplicationLimitPercent,
  int duplicationMinTokens,
  Map<String, int> positionalLimits,
  Map<String, int> namedLimits,
});

/// Default integer limit per gate, keyed by gate name.
///
/// Every value is evidence-backed; the full citation list lives in the
/// README ("Default rationale" section). Per-gate sources:
///
/// - `cognitive` 15 — SonarSource S3776; G. Ann Campbell: borrowed 10 from
///   cyclomatic complexity, found it "noisy", landed on 15 empirically
///   (25 for C/C++). sonarsource.com/docs/CognitiveComplexity.pdf;
///   community.sonarsource.com/t/s3776-reason-for-the-current-default-value-of-15/127103
/// - `coupling` 10 — Microsoft Learn code-metrics quoting Shatnawi 2010
///   (citation key S2010): "These threshold values … are CBO = 9"; 10 is
///   the nearest published round value.
///   learn.microsoft.com/en-us/visualstudio/code-quality/code-metrics-class-coupling
/// - `cyclomatic_complexity` 10 — McCabe 1976; NASA/PROMISE and ICAI 2026
///   tables both use 10 (strict end of the published 10–20 spread;
///   JetBrains guidance: subjective, team-dependent).
///   publikacio.uni-eszterhazy.hu/9437/1/ICAI2026-pp81-95.pdf
/// - `argument_count` 5 — ICAI 2026 table: general threshold 5. Rice,
///   Aftandilian, Jaspan, Johnston, Pradel & Arroyo-Paredes (OOPSLA 2017,
///   "Detecting Argument Selection Defects") report a marked rise in
///   defects past five arguments, directly supporting 5. Stricter anchors
///   exist (ESLint max-params 3).
///   research.google/pubs/detecting-argument-selection-defects
/// - `statement_count` 40 — NO published per-function standard exists.
///   Nearest anchor: ESLint max-statements default 10
///   (eslint.org/docs/latest/rules/max-statements). 40 is a deliberate
///   loose pathology alarm, not a style target.
/// - `halstead_volume` 1000 — NASA GSFC error-projection study treats
///   Halstead volume above its critical level as error-prone
///   (ntrs.nasa.gov citation 19820068864); NASA ISM table ≈1170.
/// - `call_nesting` 4 — Linux kernel style §1 allows ≤3 levels; Zolo and
///   common lint defaults sit at 4.
///   github.com/torvalds/linux/blob/master/Documentation/process/coding-style.rst
/// - `nesting` 4 — ESLint max-depth default 4; Zolo default 4 (published
///   band 3–5); Torvalds stricter at 3.
///   eslint.org/docs/latest/rules/max-depth
/// - `sloc` 1000 — deliberate monster-file tripwire. Stricter published
///   defaults exist (oxlint max-lines 300; DCM 60).
///   oxc.rs/docs/guide/usage/linter/rules/eslint/max-lines
/// - `maintainability_index` 40 — Coleman et al. (IEEE Computer 1994)
///   bands 85/65 on the 0–171 scale rescale to ≈50/38; Microsoft's
///   rescaled floor is 20. 40 sits between the rescaled yellow floor and
///   green. ecs.csun.edu/~rlingard/comp589/ColemanPaper.pdf
/// - `class_cohesion` 2 — LCOM4 (Hitz & Montazeri 1995); ICAI 2026 gives
///   general threshold 1 (student 4). 2 = pragmatic middle: fires once a
///   class splits into ≥2 further components.
/// - `response_for_class` 50 — Chidamber & Kemerer 1994 definition;
///   Embold's component-level default is 50 (DCM uses a stricter 40).
///   docs.embold.io/metrics
/// - `flag_arguments` 1 — Fowler "Flag Argument" (qualitative: avoid
///   flags); Dart lint avoid_positional_boolean_parameters. No numeric
///   standard; limit 0 is available (zero-allowed gate) as the strictest
///   stance. martinfowler.com/bliki/FlagArgument.html
/// - `debt_markers` 10 — NO canonical per-file cap exists. Observed
///   worst-case file density ≈9 markers (microsoft/testfx#8053); 10
///   leaves headroom over the worst observed file.
/// - `await_in_loop` 0 — sequential awaits of independent work serialize
///   latency (kjk, Essential Dart — Performance). Zero-allowed gate:
///   strictest stance, "any await-in-loop merits a look".
/// - `swallowed_errors` 0 — Dart lint empty_catches and clang-tidy
///   bugprone-empty-catch both flag empty catches. Zero-allowed gate:
///   strictest stance.
const Map<String, int> _defaultLimits = <String, int>{
  'cognitive': 15,
  'coupling': 10,
  'cyclomatic_complexity': 10,
  'argument_count': 5,
  'statement_count': 40,
  'halstead_volume': 1000,
  'call_nesting': 4,
  'nesting': 4,
  'sloc': 1000,
  // No single published per-class line standard; 300 matches oxlint's
  // max-lines default as a pragmatic god-class alarm.
  'class_sloc': 300,
  'maintainability_index': 40,
  'class_cohesion': 2,
  'response_for_class': 50,
  'flag_arguments': 1,
  'debt_markers': 10,
  // Zero-allowed: discourage inline suppressions (pqt_only: true by default).
  'ignore_budget': 0,
  // Zero-allowed: flag unnamed non-trivial numeric literals inside functions.
  'magic_numbers': 0,
  'await_in_loop': 0,
  // Zero-allowed: blocking sync dart:io inside async blocks the event loop.
  'sync_in_async': 0,
  // Zero-allowed: unawaited Future in sync code or before dependent state.
  'unawaited_dependency': 0,
  'swallowed_errors': 0,
};

/// Gates whose limit may be zero: they fire when the count EXCEEDS the
/// limit, so 0 means "fire on any occurrence". Every other numeric gate
/// requires a positive limit.
const Set<String> _zeroAllowedGates = <String>{
  'await_in_loop',
  'sync_in_async',
  'unawaited_dependency',
  'ignore_budget',
  'magic_numbers',
  'flag_arguments',
  'swallowed_errors',
};

/// Maximum valid value for percentage-based limits (`limit_percent`).
const num _maxPercent = 100;

/// Maximum valid value for `maintainability_index.limit`.
const int _maxMaintainabilityIndex = 100;

/// Default ceiling for the duplicated-token share, in percent.
///
/// 5.0% is the strict end of the published typical band: clones research
/// reports 5–15% duplicated share (cqse.eu "Practical Guide to Code
/// Clones") and ~7.2% of LOC in OSS Java (Roy & Cordy, WCRE 2008).
/// Appropriate strictness for a gate rather than a survey.
const num _defaultDuplicationLimitPercent = 5.0;

/// Default minimum token count for a duplicated-block report.
///
/// 50 tokens is mid-range of the clone-detection literature: corpus
/// studies use minimum clone sizes of 30–100 tokens
/// (arXiv:2006.15682).
const int _defaultDuplicationMinTokens = 50;

/// Spec keys every numeric gate accepts.
const List<String> _numericSpecKeys = <String>['enabled', 'limit'];

/// Spec keys for the gates that accept more than the numeric pair.
const Map<String, List<String>> _gateAllowedKeys = <String, List<String>>{
  'doc_comment': <String>['enabled', 'check_private'],
  'duplication': <String>['enabled', 'limit_percent', 'min_tokens'],
  'ignore_budget': <String>['enabled', 'limit', 'pqt_only'],
  'argument_count': <String>[
    'enabled',
    'limit',
    'positional_limit',
    'named_limit',
  ],
  'flag_arguments': <String>[
    'enabled',
    'limit',
    'positional_limit',
    'named_limit',
  ],
};

/// Parses an already-extracted config document: the top-level mapping of
/// `pqt_dart.yaml`, or the `pqt_dart:` section of `analysis_options.yaml`
/// (see ConfigStore). `null` — absent or empty content — yields defaults.
///
/// [where] names the source in error messages. Throws
/// [PqtConfigException] on any violation.
PqtConfig _parseDocument(
  /// The parsed root mapping; null yields defaults.
  dynamic doc,

  /// Source name used in error messages.
  String where,
) {
  if (doc == null) return PqtConfig.defaults();
  if (doc is! Map) {
    throw PqtConfigException('top level of $where must be a mapping');
  }
  final acc = _Accumulator(PqtConfig.defaults());
  for (final entry in doc.entries) {
    final key = '${entry.key}';
    switch (key) {
      case 'paths':
        acc.paths = _stringList(entry.value, 'paths', where);
      case 'exclude':
        acc.exclude = _stringList(entry.value, 'exclude', where);
      case 'gates':
        _parseGates(entry.value, where, acc);
      default:
        throw PqtConfigException(
          'unknown top-level key "$key" in $where '
          '(expected "paths", "exclude", or "gates")',
        );
    }
  }
  return acc.build();
}

/// Parses [source] as YAML, translating a [YamlException] into a
/// [PqtConfigException]. [where] names the source in the message.
dynamic _loadYaml(
  /// The raw YAML text to parse.
  String source,

  /// Source name used in error messages.
  String where,
) {
  try {
    return loadYaml(source);
  } on YamlException catch (e) {
    throw PqtConfigException('malformed YAML in $where: ${e.message}');
  }
}

/// Handles `gates:` — a null value skips (defaults kept), a non-mapping
/// throws.
void _parseGates(
  /// The raw `gates:` value to validate.
  dynamic gates,

  /// Source name used in error messages.
  String where,

  /// Accumulator receiving the validated values.
  _Accumulator acc,
) {
  if (gates == null) return;
  if (gates is! Map) {
    throw PqtConfigException('gates in $where must be a mapping');
  }
  for (final gateEntry in gates.entries) {
    final gate = '${gateEntry.key}';
    if (!PqtConfig.gateNames.contains(gate)) {
      throw PqtConfigException(
        'unknown gate "$gate" in $where '
        '(known gates: ${PqtConfig.gateNames.join(', ')})',
      );
    }
    _applyGateSpec(gate, gateEntry.value, where, acc);
  }
}

/// Validates one gate's spec map and applies its values to [acc]. A null
/// spec skips the gate (defaults kept).
void _applyGateSpec(
  /// The gate name being configured.
  String gate,

  /// The gate's raw spec map; null skips the gate.
  dynamic spec,

  /// Source name used in error messages.
  String where,

  /// Accumulator receiving the validated values.
  _Accumulator acc,
) {
  if (spec == null) return;
  if (spec is! Map) {
    throw PqtConfigException('gates.$gate in $where must be a mapping');
  }
  final allowedKeys = _gateAllowedKeys[gate] ?? _numericSpecKeys;
  final values = _GateValues();
  for (final specEntry in spec.entries) {
    final specKey = '${specEntry.key}';
    if (!allowedKeys.contains(specKey)) {
      throw PqtConfigException(
        'unknown key "$specKey" under gates.$gate in $where '
        '(allowed: ${allowedKeys.join(', ')})',
      );
    }
    _applySpecKey(gate, specKey, specEntry.value, where, values);
  }
  _commitGateValues(gate, acc, values);
}

/// Applies the present entries of [values] to [acc] under [gate]; absent
/// keys keep their default.
void _commitGateValues(
  /// The gate the values belong to.
  String gate,

  /// Accumulator receiving the validated values.
  _Accumulator acc,

  /// Collector for the parsed values.
  _GateValues values,
) {
  final enabled = values.enabled;
  final limit = values.limit;
  final posLimit = values.positionalLimit;
  final namedLimit = values.namedLimit;
  if (enabled != null) acc.enabled[gate] = enabled;
  if (limit != null) acc.limits[gate] = limit;
  if (posLimit != null) acc.positionalLimits[gate] = posLimit;
  if (namedLimit != null) acc.namedLimits[gate] = namedLimit;
  acc.checkPrivateDocs = values.checkPrivate ?? acc.checkPrivateDocs;
  acc.ignoreBudgetPqtOnly = values.pqtOnly ?? acc.ignoreBudgetPqtOnly;
  acc.duplicationLimitPercent = values.percent ?? acc.duplicationLimitPercent;
  acc.duplicationMinTokens = values.minTokens ?? acc.duplicationMinTokens;
}

/// Parses one spec entry's value for [gate] into [values]. The spec key
/// is already validated against the gate's allowed keys by the caller.
void _applySpecKey(
  /// The gate name owning the spec key.
  String gate,

  /// The spec key being parsed (already validated).
  String specKey,

  /// The raw value assigned to the spec key.
  dynamic value,

  /// Source name used in error messages.
  String where,

  /// Collector for the parsed value.
  _GateValues values,
) {
  switch (specKey) {
    case 'enabled':
      values.enabled = _requireBool(value, 'gates.$gate.enabled', where);
    case 'check_private':
      values.checkPrivate = _requireBool(
        value,
        'gates.$gate.check_private',
        where,
      );
    case 'pqt_only':
      values.pqtOnly = _requireBool(value, 'gates.$gate.pqt_only', where);
    case 'limit_percent':
      values.percent = _percent(value, where);
    case 'min_tokens':
      values.minTokens = _minTokensInt(value, where);
    case 'limit':
    case 'positional_limit':
    case 'named_limit':
      _applyLimitKey(gate, specKey, value, where, values);
  }
}

/// Validates [value] as a boolean for config key path [key].
bool _requireBool(
  /// The raw YAML value.
  dynamic value,

  /// Key path used in error messages.
  String key,

  /// Source name used in error messages.
  String where,
) {
  if (value is! bool) {
    throw PqtConfigException('$key in $where must be a bool');
  }
  return value;
}

/// Validates and stores `limit`, `positional_limit`, or `named_limit`.
void _applyLimitKey(
  /// The gate name owning the spec key.
  String gate,

  /// One of `limit`, `positional_limit`, or `named_limit`.
  String specKey,

  /// The raw YAML value.
  dynamic value,

  /// Source name used in error messages.
  String where,

  /// Collector receiving the parsed integer limit.
  _GateValues values,
) {
  if (specKey == 'limit' && gate == 'maintainability_index') {
    values.limit = _maintainabilityLimit(value, where);
    return;
  }
  final key = 'gates.$gate.$specKey';
  final parsed = _zeroAllowedGates.contains(gate)
      ? _nonNegativeInt(value, key, where)
      : _positiveInt(value, key, where);
  switch (specKey) {
    case 'limit':
      values.limit = parsed;
    case 'positional_limit':
      values.positionalLimit = parsed;
    case 'named_limit':
      values.namedLimit = parsed;
  }
}

/// Validates [value] as the string list for top-level key [key]; a null
/// value yields an empty list. [where] names the source in messages.
List<String> _stringList(
  /// The raw value of the key.
  dynamic value,

  /// The top-level key name (`paths` or `exclude`).
  String key,

  /// Source name used in error messages.
  String where,
) {
  if (value == null) return const <String>[];
  if (value is! List) {
    throw PqtConfigException('$key in $where must be a list of strings');
  }
  for (final element in value) {
    if (element is! String) {
      throw PqtConfigException('$key in $where must be a list of strings');
    }
  }
  return List.unmodifiable(value.cast<String>());
}

/// Validates [value] as an integer greater than zero for key path
/// [key]. [where] names the source in messages.
int _positiveInt(
  /// The raw value to validate.
  dynamic value,

  /// Key path used in the error message.
  String key,

  /// Source name used in error messages.
  String where,
) {
  if (value is! int || value <= 0) {
    throw PqtConfigException('$key in $where must be a positive integer');
  }
  return value;
}

/// Validates [value] as an integer greater than or equal to zero for
/// key path [key]. [where] names the source in messages.
int _nonNegativeInt(
  /// The raw value to validate.
  dynamic value,

  /// Key path used in the error message.
  String key,

  /// Source name used in error messages.
  String where,
) {
  if (value is! int || value < 0) {
    throw PqtConfigException(
      '$key in $where must be zero or a positive integer',
    );
  }
  return value;
}

/// Validates [value] as a duplication limit percent between 0 and 100.
/// [where] names the source in messages.
num _percent(
  /// The raw value to validate.
  dynamic value,

  /// Source name used in error messages.
  String where,
) {
  if (value is! num) {
    throw PqtConfigException(
      'gates.duplication.limit_percent in $where must be a number',
    );
  }
  if (value < 0 || value > _maxPercent) {
    throw PqtConfigException(
      'gates.duplication.limit_percent in $where must be within [0, 100] '
      '(got $value)',
    );
  }
  return value;
}

/// Validates the maintainability-index limit: a positive integer no
/// greater than 100. The index runs from 0 to 100 and the gate fires
/// BELOW the limit, so a limit above 100 could never fire (T8-B3).
int _maintainabilityLimit(
  /// The raw value to validate.
  dynamic value,

  /// Source name used in error messages.
  String where,
) {
  if (value is! int || value <= 0) {
    throw PqtConfigException(
      'gates.maintainability_index.limit in $where must be a positive '
      'integer',
    );
  }
  if (value > _maxMaintainabilityIndex) {
    throw PqtConfigException(
      'gates.maintainability_index.limit in $where must be at most 100 '
      '(the index runs from 0 to 100; got $value)',
    );
  }
  return value;
}

/// Validates `duplication.min_tokens`: an integer of at least 2. The
/// value is the fingerprint's k-gram window size; a 1-token window would
/// make every token shared between two files a "duplicate", so 1 is
/// degenerate (T8-B3 floor — master plan asked "min_tokens: 1 sane?").
int _minTokensInt(
  /// The raw value to validate.
  dynamic value,

  /// Source name used in error messages.
  String where,
) {
  if (value is! int || value < 2) {
    throw PqtConfigException(
      'gates.duplication.min_tokens in $where must be at least 2 '
      '(a 1-token window makes every shared token a duplicate)',
    );
  }
  return value;
}

/// Throws [ArgumentError] unless [gate] is a known gate name.
void _requireKnownGate(
  /// The gate name to check.
  String gate,
) {
  if (!PqtConfig.gateNames.contains(gate)) {
    throw ArgumentError.value(
      gate,
      'gate',
      'unknown pqt_dart gate; known gates: ${PqtConfig.gateNames.join(', ')}',
    );
  }
}
