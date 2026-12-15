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
///   duplication:    # accepts: enabled, limit_percent ([0,100]), min_tokens (positive int)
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
/// BELOW the limit (default 40). `await_in_loop` and `swallowed_errors`
/// additionally accept `limit: 0` (fire on any occurrence); every other
/// numeric gate requires a positive limit.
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
    'maintainability_index',
    'class_cohesion',
    'response_for_class',
    'flag_arguments',
    'debt_markers',
    'await_in_loop',
    'swallowed_errors',
    'duplication',
  };

  /// Default integer limit per gate, keyed by gate name.
  static const _defaultLimits = <String, int>{
    'cognitive': 15,
    'coupling': 10,
    'cyclomatic_complexity': 10,
    'argument_count': 5,
    'statement_count': 40,
    'halstead_volume': 1000,
    'call_nesting': 4,
    'nesting': 4,
    'sloc': 1000,
    'maintainability_index': 40,
    'class_cohesion': 2,
    'response_for_class': 50,
    'flag_arguments': 1,
    'debt_markers': 10,
    'await_in_loop': 0,
    'swallowed_errors': 0,
  };

  /// Gates whose limit may be zero: they fire when the count EXCEEDS the
  /// limit, so 0 means "fire on any occurrence". Every other numeric gate
  /// requires a positive limit.
  static const Set<String> _zeroAllowedGates = <String>{
    'await_in_loop',
    'swallowed_errors',
  };

  /// Default ceiling for the duplicated-token share, in percent.
  static const _defaultDuplicationLimitPercent = 5.0;

  /// Default minimum token count for a duplicated-block report.
  static const _defaultDuplicationMinTokens = 50;

  /// Scope prefixes selecting the files the gates apply to.
  final List<String> _paths;

  /// Patterns excluded after paths.
  final List<String> _exclude;

  /// Per-gate enabled flags, keyed by gate name.
  final Map<String, bool> _enabled;

  /// Per-gate integer limits, keyed by gate name.
  final Map<String, int> _limits;

  /// Whether private/local named functions require doc comments.
  final bool _checkPrivateDocs;

  /// Duplicated-token share ceiling (percent).
  final num _duplicationLimitPercent;

  /// Minimum token count for a duplicated-block report.
  final int _duplicationMinTokens;

  /// Builds a config from normalized parts.
  ///
  /// Private: the only callers are [defaults] and [parseYaml], which both
  /// pass immutable or freshly-created collections. Callers must not pass
  /// mutable ones — the constructor stores them as-is. Named initializing
  /// formals with private fields; call sites use the public names
  /// (`paths:`, `checkPrivateDocs:`, ...).
  PqtConfig._({
    /// Scope prefixes selecting the files the gates apply to.
    required this._paths,

    /// Patterns excluded after paths.
    required this._exclude,

    /// Per-gate enabled flags, keyed by gate name.
    required this._enabled,

    /// Per-gate integer limits, keyed by gate name.
    required this._limits,

    /// Whether private/local named functions require doc comments.
    required this._checkPrivateDocs,

    /// Duplicated-token share ceiling (percent).
    required this._duplicationLimitPercent,

    /// Minimum token count for a duplicated-block report.
    required this._duplicationMinTokens,
  });

  /// The documented defaults: every gate enabled, limits per the gate table,
  /// `checkPrivateDocs` true, duplication 5.0% / 50 tokens, empty paths.
  factory PqtConfig.defaults() {
    return PqtConfig._(
      paths: const <String>[],
      exclude: const <String>[],
      enabled: {for (final gate in gateNames) gate: true},
      limits: Map<String, int>.of(_defaultLimits),
      checkPrivateDocs: true,
      duplicationLimitPercent: _defaultDuplicationLimitPercent,
      duplicationMinTokens: _defaultDuplicationMinTokens,
    );
  }

  /// Parses `pqt_dart.yaml` content. Empty/absent content yields defaults.
  ///
  /// [origin] names the source in error messages (e.g. the config file path).
  /// Throws [PqtConfigException] on any violation.
  factory PqtConfig.parseYaml(String source, {String? origin}) {
    final where = origin ?? 'pqt_dart.yaml';
    return parseDocument(_loadYaml(source, where), where: where);
  }

  /// Parses an already-extracted config document: the top-level mapping of
  /// `pqt_dart.yaml`, or the `pqt_dart:` section of `analysis_options.yaml`
  /// (see ConfigStore). `null` — absent or empty content — yields defaults.
  ///
  /// [where] names the source in error messages. Throws
  /// [PqtConfigException] on any violation.
  static PqtConfig parseDocument(dynamic doc, {required String where}) {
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
  static dynamic _loadYaml(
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
  static void _parseGates(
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
      if (!gateNames.contains(gate)) {
        throw PqtConfigException(
          'unknown gate "$gate" in $where '
          '(known gates: ${gateNames.join(', ')})',
        );
      }
      _applyGateSpec(gate, gateEntry.value, where, acc);
    }
  }

  /// Validates one gate's spec map and applies its values to [acc]. A null
  /// spec skips the gate (defaults kept).
  static void _applyGateSpec(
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
    final allowedKeys = switch (gate) {
      'doc_comment' => const ['enabled', 'check_private'],
      'duplication' => const ['enabled', 'limit_percent', 'min_tokens'],
      _ => const ['enabled', 'limit'],
    };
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
    if (values.enabled != null) acc.enabled[gate] = values.enabled!;
    if (values.limit != null) acc.limits[gate] = values.limit!;
    if (values.checkPrivate != null) {
      acc.checkPrivateDocs = values.checkPrivate!;
    }
    if (values.percent != null) {
      acc.duplicationLimitPercent = values.percent!;
    }
    if (values.minTokens != null) {
      acc.duplicationMinTokens = values.minTokens!;
    }
  }

  /// Parses one spec entry's value for [gate] into [values]. The spec key
  /// is already validated against the gate's allowed keys by the caller.
  static void _applySpecKey(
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
        if (value is! bool) {
          throw PqtConfigException(
            'gates.$gate.enabled in $where must be a bool',
          );
        }
        values.enabled = value;
      case 'limit':
        values.limit = _zeroAllowedGates.contains(gate)
            ? _nonNegativeInt(value, 'gates.$gate.limit', where)
            : _positiveInt(value, 'gates.$gate.limit', where);
      case 'check_private':
        if (value is! bool) {
          throw PqtConfigException(
            'gates.$gate.check_private in $where must be a bool',
          );
        }
        values.checkPrivate = value;
      case 'limit_percent':
        values.percent = _percent(value, where);
      case 'min_tokens':
        values.minTokens = _positiveInt(value, 'gates.$gate.min_tokens', where);
    }
  }

  /// Validates [value] as the string list for top-level key [key]; a null
  /// value yields an empty list. [where] names the source in messages.
  static List<String> _stringList(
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
  static int _positiveInt(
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
  static int _nonNegativeInt(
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
  static num _percent(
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
    if (value < 0 || value > 100) {
      throw PqtConfigException(
        'gates.duplication.limit_percent in $where must be within [0, 100] '
        '(got $value)',
      );
    }
    return value;
  }

  /// Throws [ArgumentError] unless [gate] is a known gate name.
  static void _requireKnownGate(
    /// The gate name to check.
    String gate,
  ) {
    if (!gateNames.contains(gate)) {
      throw ArgumentError.value(
        gate,
        'gate',
        'unknown pqt_dart gate; known gates: ${gateNames.join(', ')}',
      );
    }
  }

  /// Prefixes selecting the files this config applies to (default: all).
  List<String> get paths => _paths;

  /// Prefixes/patterns excluded after [paths].
  List<String> get exclude => _exclude;

  /// Whether gate [gate] is enabled. Throws [ArgumentError] if unknown.
  bool isEnabled(String gate) {
    _requireKnownGate(gate);
    return _enabled[gate]!;
  }

  /// The integer limit of gate [gate]; `null` for gates without one
  /// (`doc_comment`, `duplication`). Throws [ArgumentError] if unknown.
  int? limit(String gate) {
    _requireKnownGate(gate);
    return _limits[gate];
  }

  /// Duplicated-token share ceiling (percent, [0, 100]); default 5.0.
  num get duplicationLimitPercent => _duplicationLimitPercent;

  /// Minimum token count for a duplicated-block report; default 50.
  int get duplicationMinTokens => _duplicationMinTokens;

  /// Whether private/local named functions require doc comments.
  bool get checkPrivateDocs => _checkPrivateDocs;
}

/// Mutable parse accumulator: starts from the defaults, receives validated
/// values from [PqtConfig.parseYaml]'s helpers, builds the final config.
class _Accumulator {
  /// Scope prefixes selecting the files the gates apply to.
  List<String> paths;

  /// Patterns excluded after paths.
  List<String> exclude;

  /// Whether private/local named functions require doc comments.
  bool checkPrivateDocs;

  /// Duplicated-token share ceiling (percent).
  num duplicationLimitPercent;

  /// Minimum token count for a duplicated-block report.
  int duplicationMinTokens;

  /// Per-gate enabled flags; mutable while parsing.
  final Map<String, bool> enabled;

  /// Per-gate integer limits; mutable while parsing.
  final Map<String, int> limits;

  /// Seeds every field from [defaults]; maps are copied so the defaults
  /// stay untouched.
  _Accumulator(
    /// The config whose values seed the accumulator.
    PqtConfig defaults,
  ) : paths = defaults._paths,
      exclude = defaults._exclude,
      checkPrivateDocs = defaults._checkPrivateDocs,
      duplicationLimitPercent = defaults._duplicationLimitPercent,
      duplicationMinTokens = defaults._duplicationMinTokens,
      enabled = Map<String, bool>.of(defaults._enabled),
      limits = Map<String, int>.of(defaults._limits);

  /// Freezes the accumulated values into an immutable [PqtConfig].
  PqtConfig build() => PqtConfig._(
    paths: paths,
    exclude: exclude,
    enabled: enabled,
    limits: limits,
    checkPrivateDocs: checkPrivateDocs,
    duplicationLimitPercent: duplicationLimitPercent,
    duplicationMinTokens: duplicationMinTokens,
  );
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
}
