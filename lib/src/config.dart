import 'package:yaml/yaml.dart';

/// Raised for every invalid `pqt_dart.yaml` (malformed, unknown gate/key,
/// out-of-range value). The [message] names the offending key and location so
/// config errors can surface as diagnostics (plugins cannot print).
class PqtConfigException implements Exception {
  final String message;

  PqtConfigException(this.message);

  @override
  String toString() => 'PqtConfigException: $message';
}

/// Parsed, validated view of `pqt_dart.yaml` at the analyzed project root.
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

  static const _defaultDuplicationLimitPercent = 5.0;
  static const _defaultDuplicationMinTokens = 50;

  final List<String> _paths;
  final List<String> _exclude;
  final Map<String, bool> _enabled;
  final Map<String, int> _limits;
  final bool _checkPrivateDocs;
  final num _duplicationLimitPercent;
  final int _duplicationMinTokens;

  /// Builds a config from normalized parts.
  ///
  /// Private: the only callers are [defaults] and [parseYaml], which both
  /// pass immutable or freshly-created collections. Callers must not pass
  /// mutable ones — the constructor stores them as-is. Named initializing
  /// formals with private fields; call sites use the public names
  /// (`paths:`, `checkPrivateDocs:`, ...).
  PqtConfig._({
    required this._paths,
    required this._exclude,
    required this._enabled,
    required this._limits,
    required this._checkPrivateDocs,
    required this._duplicationLimitPercent,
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

    final dynamic doc;
    try {
      doc = loadYaml(source);
    } on YamlException catch (e) {
      throw PqtConfigException('malformed YAML in $where: ${e.message}');
    }

    final defaults = PqtConfig.defaults();
    if (doc == null) return defaults;
    if (doc is! Map) {
      throw PqtConfigException('top level of $where must be a mapping');
    }

    var paths = defaults._paths;
    var exclude = defaults._exclude;
    final enabled = Map<String, bool>.of(defaults._enabled);
    final limits = Map<String, int>.of(defaults._limits);
    var checkPrivateDocs = defaults._checkPrivateDocs;
    var duplicationLimitPercent = defaults._duplicationLimitPercent;
    var duplicationMinTokens = defaults._duplicationMinTokens;

    for (final entry in doc.entries) {
      final key = '${entry.key}';
      switch (key) {
        case 'paths':
          paths = _stringList(entry.value, 'paths', where);
        case 'exclude':
          exclude = _stringList(entry.value, 'exclude', where);
        case 'gates':
          final gates = entry.value;
          if (gates == null) break;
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
            final spec = gateEntry.value;
            if (spec == null) continue;
            if (spec is! Map) {
              throw PqtConfigException(
                'gates.$gate in $where must be a mapping',
              );
            }

            final allowedKeys = switch (gate) {
              'doc_comment' => const ['enabled', 'check_private'],
              'duplication' => const ['enabled', 'limit_percent', 'min_tokens'],
              _ => const ['enabled', 'limit'],
            };

            bool? enabledValue;
            int? limitValue;
            bool? checkPrivateValue;
            num? percentValue;
            int? minTokensValue;

            for (final specEntry in spec.entries) {
              final specKey = '${specEntry.key}';
              if (!allowedKeys.contains(specKey)) {
                throw PqtConfigException(
                  'unknown key "$specKey" under gates.$gate in $where '
                  '(allowed: ${allowedKeys.join(', ')})',
                );
              }
              switch (specKey) {
                case 'enabled':
                  if (specEntry.value is! bool) {
                    throw PqtConfigException(
                      'gates.$gate.enabled in $where must be a bool',
                    );
                  }
                  enabledValue = specEntry.value as bool;
                case 'limit':
                  limitValue = _zeroAllowedGates.contains(gate)
                      ? _nonNegativeInt(
                          specEntry.value,
                          'gates.$gate.limit',
                          where,
                        )
                      : _positiveInt(
                          specEntry.value,
                          'gates.$gate.limit',
                          where,
                        );
                case 'check_private':
                  if (specEntry.value is! bool) {
                    throw PqtConfigException(
                      'gates.$gate.check_private in $where must be a bool',
                    );
                  }
                  checkPrivateValue = specEntry.value as bool;
                case 'limit_percent':
                  percentValue = _percent(specEntry.value, where);
                case 'min_tokens':
                  minTokensValue = _positiveInt(
                    specEntry.value,
                    'gates.$gate.min_tokens',
                    where,
                  );
              }
            }

            if (enabledValue != null) enabled[gate] = enabledValue;
            if (limitValue != null) limits[gate] = limitValue;
            if (checkPrivateValue != null) checkPrivateDocs = checkPrivateValue;
            if (percentValue != null) duplicationLimitPercent = percentValue;
            if (minTokensValue != null) duplicationMinTokens = minTokensValue;
          }
        default:
          throw PqtConfigException(
            'unknown top-level key "$key" in $where '
            '(expected "paths", "exclude", or "gates")',
          );
      }
    }

    return PqtConfig._(
      paths: paths,
      exclude: exclude,
      enabled: enabled,
      limits: limits,
      checkPrivateDocs: checkPrivateDocs,
      duplicationLimitPercent: duplicationLimitPercent,
      duplicationMinTokens: duplicationMinTokens,
    );
  }

  static List<String> _stringList(dynamic value, String key, String where) {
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

  static int _positiveInt(dynamic value, String key, String where) {
    if (value is! int || value <= 0) {
      throw PqtConfigException('$key in $where must be a positive integer');
    }
    return value;
  }

  static int _nonNegativeInt(dynamic value, String key, String where) {
    if (value is! int || value < 0) {
      throw PqtConfigException(
        '$key in $where must be zero or a positive integer',
      );
    }
    return value;
  }

  static num _percent(dynamic value, String where) {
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

  static void _requireKnownGate(String gate) {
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
