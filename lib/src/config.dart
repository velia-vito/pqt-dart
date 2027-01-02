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
  static final Set<String> gateNames = {
    ..._defaultLimits.keys,
    'doc_comment',
    'duplication',
  };

  /// Scope patterns selecting the files the gates apply to (empty = all).
  final List<String> paths;

  /// Scope patterns subtracting files from [paths].
  final List<String> exclude;

  /// The checked settings of each gate that has any.
  final Map<String, Map<String, Object>> _gates;

  /// Creates settings that are checked already.
  PqtConfig._(
    /// See [paths].
    this.paths,

    /// See [exclude].
    this.exclude,

    /// See [_gates].
    this._gates,
  );

  /// The settings without any config file.
  factory PqtConfig.defaults() => PqtConfig._(const [], const [], const {});

  /// Parses `pqt_dart.yaml` content. Empty content yields the defaults.
  /// [origin] names the source in errors.
  factory PqtConfig.parseYaml(String source, {String? origin}) {
    final where = origin ?? 'pqt_dart.yaml';
    try {
      return PqtConfig.parseDocument(loadYaml(source), where: where);
    } on YamlException catch (e) {
      throw PqtConfigException('malformed YAML in $where: ${e.message}');
    }
  }

  /// Checks a YAML document, which comes from [where]. Throws a
  /// [PqtConfigException] if something is wrong with it.
  factory PqtConfig.parseDocument(Object? doc, {required String where}) {
    if (doc == null) return PqtConfig.defaults();
    if (doc is! Map) {
      throw PqtConfigException('top level of $where must be a mapping');
    }
    for (final key in doc.keys) {
      if (!const {'paths', 'exclude', 'gates'}.contains(key)) {
        throw PqtConfigException(
          'unknown top-level key "$key" in $where '
          '(expected "paths", "exclude", or "gates")',
        );
      }
    }
    return PqtConfig._(
      _patterns(doc, 'paths', where),
      _patterns(doc, 'exclude', where),
      _gateSettings(doc['gates'], where),
    );
  }

  /// What is set for [key] of [gate]. Throws an [ArgumentError] for a gate that
  /// does not exist.
  T? _setting<T>(
    /// Name of the gate.
    String gate,

    /// Name of the setting.
    String key,
  ) {
    if (!gateNames.contains(gate)) {
      throw ArgumentError.value(
        gate,
        'gate',
        'unknown pqt_dart gate; known gates: ${gateNames.join(', ')}',
      );
    }
    return _gates[gate]?[key] as T?;
  }

  /// Whether [gate] is enabled (default: every gate).
  bool isEnabled(String gate) => _setting(gate, 'enabled') ?? true;

  /// The limit of [gate], or null if it has no single number for one
  /// (`doc_comment` and `duplication`).
  int? limit(String gate) => _setting(gate, 'limit') ?? _defaultLimits[gate];

  /// The limit for positional parameters, if [gate] has one of its own.
  int? positionalLimit(String gate) => _setting(gate, 'positional_limit');

  /// The limit for named parameters, if [gate] has one of its own.
  int? namedLimit(String gate) => _setting(gate, 'named_limit');

  /// Largest share of duplicated tokens in a file, in percent.
  num get duplicationLimitPercent =>
      _setting('duplication', 'limit_percent') ?? _defaultShare;

  /// Length of the shortest duplicate that counts, in tokens.
  int get duplicationMinTokens =>
      _setting('duplication', 'min_tokens') ?? _defaultLength;

  /// Whether private declarations have to have doc comments.
  bool get checkPrivateDocs => _setting('doc_comment', 'check_private') ?? true;

  /// Whether `ignore_budget` counts only ignores of pqt_dart rules.
  bool get ignoreBudgetPqtOnly => _setting('ignore_budget', 'pqt_only') ?? true;
}

/// Default limit of each gate that has one number for it. The README gives the
/// reasons and sources.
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
  'class_sloc': 300,
  'maintainability_index': 40,
  'class_cohesion': 2,
  'response_for_class': 50,
  'flag_arguments': 1,
  'debt_markers': 10,
  'ignore_budget': 3,
  'magic_numbers': 0,
  'await_in_loop': 0,
  'sync_in_async': 0,
  'unawaited_dependency': 0,
  'swallowed_errors': 0,
};

/// Default limit for the share of duplicated tokens, in percent.
const double _defaultShare = 5;

/// Default length of the shortest duplicate, in tokens.
const int _defaultLength = 50;

/// Gates that accept 0 as a limit: any occurrence is reported.
const Set<String> _zeroAllowedGates = <String>{
  'await_in_loop',
  'sync_in_async',
  'unawaited_dependency',
  'ignore_budget',
  'magic_numbers',
  'flag_arguments',
  'swallowed_errors',
};

/// What can be set for a gate, if it is more or less than `enabled` and
/// `limit`.
const Map<String, List<String>> _keysOf = <String, List<String>>{
  'doc_comment': ['enabled', 'check_private'],
  'duplication': ['enabled', 'limit_percent', 'min_tokens'],
  'ignore_budget': ['enabled', 'limit', 'pqt_only'],
  'argument_count': ['enabled', 'limit', 'positional_limit', 'named_limit'],
  'flag_arguments': ['enabled', 'limit', 'positional_limit', 'named_limit'],
};

/// Upper end of percentages and of the maintainability index.
const int _highest = 100;

/// Reads the list of patterns [key] of [doc].
List<String> _patterns(
  /// The document.
  Map<Object?, Object?> doc,

  /// Name of the list.
  String key,

  /// Where the document comes from.
  String where,
) {
  final value = doc[key] ?? const <String>[];
  if (value is! List || value.any((pattern) => pattern is! String)) {
    throw PqtConfigException('$key in $where must be a list of strings');
  }
  return List.unmodifiable(value.cast<String>());
}

/// Checks the settings of all [gates].
Map<String, Map<String, Object>> _gateSettings(
  /// What the document says about gates.
  Object? gates,

  /// Where the document comes from.
  String where,
) {
  if (gates == null) return const {};
  if (gates is! Map) {
    throw PqtConfigException('gates in $where must be a mapping');
  }
  return {
    for (final MapEntry(key: gate, value: settings) in gates.entries)
      '$gate': _settingsOf('$gate', settings, where),
  };
}

/// Checks the [settings] of one [gate].
Map<String, Object> _settingsOf(
  /// Name of the gate.
  String gate,

  /// What the document says about it.
  Object? settings,

  /// Where the document comes from.
  String where,
) {
  if (!PqtConfig.gateNames.contains(gate)) {
    throw PqtConfigException(
      'unknown gate "$gate" in $where '
      '(known gates: ${PqtConfig.gateNames.join(', ')})',
    );
  }
  if (settings == null) return const {};
  if (settings is! Map) {
    throw PqtConfigException('gates.$gate in $where must be a mapping');
  }
  final keys = _keysOf[gate] ?? const ['enabled', 'limit'];
  final checked = <String, Object>{};
  for (final MapEntry(:key, :value) in settings.entries) {
    if (!keys.contains(key)) {
      throw PqtConfigException(
        'unknown key "$key" under gates.$gate in $where '
        '(allowed: ${keys.join(', ')})',
      );
    }
    final problem = _problemWith(gate, '$key', value);
    if (problem != null) {
      throw PqtConfigException('gates.$gate.$key in $where must be $problem');
    }
    checked['$key'] = value as Object;
  }
  return checked;
}

/// What [value] should be instead, or null if it is fine for [key] of [gate].
String? _problemWith(
  /// Name of the gate.
  String gate,

  /// Name of the setting.
  String key,

  /// What the document says.
  Object? value,
) {
  switch (key) {
    case 'enabled' || 'check_private' || 'pqt_only':
      return value is bool ? null : 'a bool';
    case 'limit_percent':
      if (value is! num) return 'a number';
      final isShare = value >= 0 && value <= _highest;
      return isShare ? null : 'within [0, 100] (got $value)';
    case 'min_tokens':
      return value is int && value > 1
          ? null
          : 'at least 2 (a 1-token window makes every shared token a '
                'duplicate)';
    default:
      return _problemWithLimit(gate, value);
  }
}

/// What [value] should be instead, or null if it is fine as a limit of [gate].
String? _problemWithLimit(
  /// Name of the gate.
  String gate,

  /// What the document says.
  Object? value,
) {
  final canBeZero = _zeroAllowedGates.contains(gate);
  if (value is! int || value < 0 || value == 0 && !canBeZero) {
    return canBeZero ? 'zero or a positive integer' : 'a positive integer';
  }
  return gate == 'maintainability_index' && value > _highest
      ? 'at most 100 (the index runs from 0 to 100; got $value)'
      : null;
}
