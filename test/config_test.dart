import 'package:pqt_dart/src/config.dart';
import 'package:test/test.dart';

void main() {
  group('defaults', () {
    test('match the documented gate table', () {
      final c = PqtConfig.defaults();
      expect(c.isEnabled('cognitive'), isTrue);
      expect(c.limit('cognitive'), 15);
      expect(c.limit('coupling'), 10);
      expect(c.limit('cyclomatic_complexity'), 10);
      expect(c.limit('argument_count'), 5);
      expect(c.limit('statement_count'), 40);
      expect(c.limit('halstead_volume'), 1000);
      expect(c.limit('maintainability_index'), 40);
      expect(c.limit('class_cohesion'), 2);
      expect(c.limit('response_for_class'), 50);
      expect(c.limit('flag_arguments'), 1);
      expect(c.limit('debt_markers'), 10);
      expect(c.limit('ignore_budget'), 3);
      expect(c.ignoreBudgetPqtOnly, isTrue);
      expect(c.limit('magic_numbers'), 0);
      expect(c.limit('await_in_loop'), 0);
      expect(c.limit('sync_in_async'), 0);
      expect(c.limit('unawaited_dependency'), 0);
      expect(c.limit('swallowed_errors'), 0);
      expect(c.limit('call_nesting'), 4);
      expect(c.limit('nesting'), 4);
      expect(c.limit('sloc'), 1000);
      expect(c.limit('class_sloc'), 300);
      expect(c.duplicationLimitPercent, 5.0);
      expect(c.duplicationMinTokens, 50);
      expect(c.checkPrivateDocs, isTrue);
    });

    test('scope defaults to every file (empty paths and exclude)', () {
      final c = PqtConfig.defaults();
      expect(c.paths, isEmpty);
      expect(c.exclude, isEmpty);
    });

    test('gates without a numeric limit report null', () {
      final c = PqtConfig.defaults();
      expect(c.limit('doc_comment'), isNull);
      expect(c.limit('duplication'), isNull);
    });

    test('unknown gate name is rejected by limit()', () {
      expect(
        () => PqtConfig.defaults().limit('nope'),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => PqtConfig.defaults().isEnabled('nope'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('gateNames exposes exactly the known gates', () {
      expect(PqtConfig.gateNames, {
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
      });
    });
  });

  group('parseYaml', () {
    test('empty text yields defaults', () {
      final c = PqtConfig.parseYaml('', origin: 'pqt_dart.yaml');
      expect(c.limit('cognitive'), 15);
      expect(c.checkPrivateDocs, isTrue);
    });

    test('full override file replaces defaults', () {
      final c = PqtConfig.parseYaml('''
paths:
  - lib
exclude:
  - '**/*.g.dart'
gates:
  cognitive:
    enabled: true
    limit: 20
  coupling:
    enabled: false
  cyclomatic_complexity:
    limit: 7
  argument_count:
    limit: 3
  statement_count:
    limit: 10
  halstead_volume:
    limit: 500
  call_nesting:
    limit: 2
  nesting:
    limit: 2
  doc_comment:
    enabled: true
    check_private: false
  sloc:
    limit: 300
  maintainability_index:
    limit: 30
  class_cohesion:
    limit: 1
  response_for_class:
    limit: 60
  flag_arguments:
    limit: 3
  debt_markers:
    limit: 2
  await_in_loop:
    limit: 2
  swallowed_errors:
    limit: 1
  duplication:
    enabled: true
    limit_percent: 2.5
    min_tokens: 70
''');
      expect(c.paths, ['lib']);
      expect(c.exclude, ['**/*.g.dart']);
      expect(c.limit('cognitive'), 20);
      expect(c.isEnabled('coupling'), isFalse);
      expect(c.limit('cyclomatic_complexity'), 7);
      expect(c.limit('argument_count'), 3);
      expect(c.limit('statement_count'), 10);
      expect(c.limit('halstead_volume'), 500);
      expect(c.limit('call_nesting'), 2);
      expect(c.limit('nesting'), 2);
      expect(c.checkPrivateDocs, isFalse);
      expect(c.limit('sloc'), 300);
      expect(c.limit('maintainability_index'), 30);
      expect(c.limit('class_cohesion'), 1);
      expect(c.limit('response_for_class'), 60);
      expect(c.limit('flag_arguments'), 3);
      expect(c.limit('debt_markers'), 2);
      expect(c.limit('await_in_loop'), 2);
      expect(c.limit('swallowed_errors'), 1);
      expect(c.duplicationLimitPercent, 2.5);
      expect(c.duplicationMinTokens, 70);
    });

    test('partial overrides merge onto defaults', () {
      final c = PqtConfig.parseYaml('''
gates:
  nesting:
    limit: 3
''');
      expect(c.limit('nesting'), 3);
      expect(c.limit('cognitive'), 15); // default preserved
      expect(c.limit('sloc'), 1000); // default preserved
    });

    test('disabling a gate keeps its limit readable', () {
      final c = PqtConfig.parseYaml('''
gates:
  sloc:
    enabled: false
''');
      expect(c.isEnabled('sloc'), isFalse);
      expect(c.limit('sloc'), 1000);
    });

    test('unknown gate name is an error mentioning the name', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  colours:
    limit: 3
''', origin: 'pqt_dart.yaml'),
        throwsA(
          isA<PqtConfigException>().having(
            (e) => e.message,
            'message',
            allOf(contains('colours'), contains('pqt_dart.yaml')),
          ),
        ),
      );
    });

    test('unknown key under a gate is an error', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  nesting:
    depth: 3
'''),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('unknown top-level key is an error', () {
      expect(
        () => PqtConfig.parseYaml('''
gate:
  nesting:
    limit: 3
'''),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('non-positive limits are rejected', () {
      for (final value in ['0', '-3']) {
        expect(
          () => PqtConfig.parseYaml('''
gates:
  nesting:
    limit: $value
'''),
          throwsA(isA<PqtConfigException>()),
          reason: 'limit: $value must be rejected',
        );
      }
    });

    test('zero limits are accepted by count-above-zero gates', () {
      final ok = PqtConfig.parseYaml('''
gates:
  await_in_loop:
    limit: 0
  flag_arguments:
    limit: 0
  swallowed_errors:
    limit: 0
''');
      expect(ok.limit('await_in_loop'), 0);
      expect(ok.limit('flag_arguments'), 0);
      expect(ok.limit('swallowed_errors'), 0);
      expect(
        () => PqtConfig.parseYaml('''
gates:
  await_in_loop:
    limit: -1
'''),
        throwsA(isA<PqtConfigException>()),
        reason: 'negative limits stay rejected even for zero-allowed gates',
      );
    });

    test('maintainability_index limit is bounded to [1, 100]', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  maintainability_index:
    limit: 101
'''),
        throwsA(isA<PqtConfigException>()),
        reason: 'the index runs from 0 to 100; a higher limit never fires',
      );
      expect(
        () => PqtConfig.parseYaml('''
gates:
  maintainability_index:
    limit: 0
'''),
        throwsA(isA<PqtConfigException>()),
        reason: 'MI is not a zero-allowed gate',
      );
      final ok = PqtConfig.parseYaml('''
gates:
  maintainability_index:
    limit: 100
''');
      expect(ok.limit('maintainability_index'), 100);
    });

    test('non-integer limits are rejected', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  nesting:
    limit: 2.5
'''),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('duplication percent must be within (0, 100]', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  duplication:
    limit_percent: -1
'''),
        throwsA(isA<PqtConfigException>()),
      );
      expect(
        () => PqtConfig.parseYaml('''
gates:
  duplication:
    limit_percent: 101
'''),
        throwsA(isA<PqtConfigException>()),
      );
      final ok = PqtConfig.parseYaml('''
gates:
  duplication:
    limit_percent: 0
''');
      expect(ok.duplicationLimitPercent, 0.0);
    });

    test('duplication min_tokens must be at least 2', () {
      // The floor rejects 1 as well: a 1-token k-gram window would make
      // every token shared between two files a "duplicate" (T8-B3).
      for (final value in ['0', '1', '-3']) {
        expect(
          () => PqtConfig.parseYaml('''
gates:
  duplication:
    min_tokens: $value
'''),
          throwsA(isA<PqtConfigException>()),
          reason: 'min_tokens: $value must be rejected',
        );
      }
      final ok = PqtConfig.parseYaml('''
gates:
  duplication:
    min_tokens: 2
''');
      expect(ok.duplicationMinTokens, 2);
    });

    test('enabled must be a bool', () {
      expect(
        () => PqtConfig.parseYaml('''
gates:
  nesting:
    enabled: yes-ish
'''),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('paths and exclude must be lists of strings', () {
      expect(
        () => PqtConfig.parseYaml('paths: lib\n'),
        throwsA(isA<PqtConfigException>()),
      );
      expect(
        () => PqtConfig.parseYaml('''
paths:
  - 3
'''),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('malformed YAML is wrapped in PqtConfigException', () {
      expect(
        () => PqtConfig.parseYaml('gates: [unclosed', origin: 'pqt_dart.yaml'),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('top-level value must be a map', () {
      expect(
        () => PqtConfig.parseYaml('- just\n- a\n- list\n'),
        throwsA(isA<PqtConfigException>()),
      );
    });
  });

  group('parseDocument', () {
    test('null yields defaults', () {
      final c = PqtConfig.parseDocument(null, where: 'test-source');
      expect(c.limit('cognitive'), 15);
      expect(c.checkPrivateDocs, isTrue);
    });

    test('plain maps parse like YAML documents', () {
      final c = PqtConfig.parseDocument({
        'paths': ['lib'],
        'exclude': ['**/*.g.dart'],
        'gates': {
          'nesting': {'limit': 2},
          'doc_comment': {'check_private': false},
        },
      }, where: 'test-source');
      expect(c.paths, ['lib']);
      expect(c.exclude, ['**/*.g.dart']);
      expect(c.limit('nesting'), 2);
      expect(c.checkPrivateDocs, isFalse);
      expect(c.limit('cognitive'), 15); // default preserved
    });

    test('non-mapping throws', () {
      expect(
        () => PqtConfig.parseDocument(['just', 'a', 'list'], where: 'test'),
        throwsA(isA<PqtConfigException>()),
      );
    });

    test('errors name the source', () {
      expect(
        () => PqtConfig.parseDocument({
          'gate': {
            'nesting': {'limit': 3},
          },
        }, where: 'test-source'),
        throwsA(
          isA<PqtConfigException>().having(
            (e) => e.message,
            'message',
            contains('test-source'),
          ),
        ),
      );
    });
  });
}
