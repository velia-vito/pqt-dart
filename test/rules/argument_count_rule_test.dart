import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/argument_count_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ArgumentCountRuleTest);
  });
}

/// Builds a config that sets only the argument_count limit.
PqtConfig argumentConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  argument_count:
    limit: $limit
''');

/// Builds a config that disables the argument_count gate.
PqtConfig argumentConfigDisabled() => PqtConfig.parseYaml('''
gates:
  argument_count:
    enabled: false
''');

@reflectiveTest
class ArgumentCountRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = ArgumentCountRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(ArgumentCountRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(ArgumentCountRule(argumentConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Default limit (5)
  // ---------------------------------------------------------------------

  void test_five_parameters_are_clean_at_default_limit() async {
    await assertNoDiagnostics('''
void alpha(int a, int b, int c, int d, int e) {}
''');
  }

  void test_six_parameters_violate_default_limit() async {
    final source = '''
void beta(int a, int b, int c, int d, int e, int f) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('beta'), 'beta'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Boundary semantics at a low limit
  // ---------------------------------------------------------------------

  void test_two_parameters_are_clean_at_limit_two() async {
    _useLimit(2);
    await assertNoDiagnostics('''
void gamma(int a, int b) {}
''');
  }

  void test_three_parameters_exceed_limit_two() async {
    _useLimit(2);
    final source = '''
void delta(int a, int b, int c) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('delta'), 'delta'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Increment semantics: every formal-parameter kind counts
  // ---------------------------------------------------------------------

  void test_optional_positional_parameters_count() async {
    _useLimit(1);
    final source = '''
void epsilon(int a, [int b = 2]) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('epsilon'), 'epsilon'.length),
    ]);
  }

  void test_named_parameters_count() async {
    _useLimit(1);
    final source = '''
void zeta(int a, {int b = 1}) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('zeta'), 'zeta'.length),
    ]);
  }

  void test_mixed_parameter_kinds_are_counted_together() async {
    _useLimit(3);
    // 1 required + 3 optional positional = 4 -> exceeds 3. Dart forbids
    // mixing optional-positional and named parameters in one signature, so
    // this fixture mixes the positional kinds; named parameters are covered
    // by test_named_parameters_count above.
    final source = '''
void eta(int a, [int b = 1, int c = 2, int d = 3]) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('eta'), 'eta'.length),
    ]);
  }

  void test_property_accessors_never_report() async {
    _useLimit(1);
    // A getter has no formal parameters; a setter's single value parameter
    // is exactly at limit 1.
    await assertNoDiagnostics('''
int get alpha => 1;

set beta(int value) {}
''');
  }

  // ---------------------------------------------------------------------
  // Where the rule reports
  // ---------------------------------------------------------------------

  void test_methods_and_constructors_are_measured() async {
    _useLimit(1);
    final source = '''
class iota {
  iota(int a, int b) {}

  void kappa(int a, int b) {}
}
''';
    // The unnamed constructor reports at its name — which is the class name
    // — so search for 'iota(' to avoid matching 'class iota'.
    await assertDiagnostics(source, [
      lint(source.indexOf('iota('), 'iota'.length),
      lint(source.indexOf('kappa'), 'kappa'.length),
    ]);
  }

  void test_named_constructor_reports_at_full_name() async {
    _useLimit(1);
    final source = '''
class lambda {
  lambda.named(int a, int b) {}
}
''';
    // A named constructor reports at the full 'lambda.named' name.
    await assertDiagnostics(source, [
      lint(source.indexOf('lambda.named'), 'lambda.named'.length),
    ]);
  }

  void test_nested_named_functions_are_measured_independently() async {
    _useLimit(1);
    // The outer function has 1 parameter (clean at limit 1); the nested
    // named function has 2 (violation). Only the inner one reports.
    final source = '''
void mu(int a) {
  void inner(int a, int b) {}
  inner(a, 0);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Config toggle
  // ---------------------------------------------------------------------

  void test_disabled_gate_reports_nothing() async {
    _useRule(ArgumentCountRule(argumentConfigDisabled()));
    // 7 parameters would violate the default limit of 5 if enabled.
    final source = '''
void nu(int a, int b, int c, int d, int e, int f, int g) {}
''';
    await assertNoDiagnostics(source);
  }

  // ---------------------------------------------------------------------
  // Standalone function expressions. Parameter lists never fold into an
  // enclosing function, so EVERY function expression is gated on its own
  // parameters — wherever it appears.
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    _useLimit(1);
    final closure = '(int a, int b) {}';
    final source = 'final many = $closure;\n';
    // Two parameters > limit 1; the lint points at the closure.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_closure_inside_named_function_reports_at_closure() async {
    _useLimit(1);
    final closure = '(int a, int b) {}';
    final source =
        '''
void host() {
  final f = $closure;
}
''';
    // host itself is clean (0 parameters); the inner closure violates on
    // its own signature.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // @override exemption (T8-B3 adjudication)
  // ---------------------------------------------------------------------

  // FINDING (T8-B3 adjudication): an overriding member's parameter list
  // is dictated by the base-class signature — counting it would demand
  // an API change the override cannot make alone. Both sides of the
  // adjudication are pinned here: the annotated override is EXEMPT, the
  // identical un-annotated member still fires.
  void test_override_member_is_exempt() async {
    _useLimit(1);
    final source = '''
abstract class Base {
  void hook(int a, int b);
}

class Impl extends Base {
  @override
  void hook(int a, int b) {}
}
''';
    // Base's own declaration still fires (2 parameters > limit 1); the
    // @override in Impl is exempt, so exactly ONE diagnostic -- at
    // Base's bodyless hook.
    await assertDiagnostics(source, [
      lint(source.indexOf('hook(int a, int b);'), 'hook'.length),
    ]);
  }

  void test_unannotated_same_shape_still_fires() async {
    _useLimit(1);
    final source = '''
abstract class Base {
  void hook(int a, int b);
}

class Impl extends Base {
  void hook(int a, int b) {}
}
''';
    // Same fixture minus the annotation: BOTH hooks fire, in source order.
    await assertDiagnostics(source, [
      lint(source.indexOf('hook(int a, int b);'), 'hook'.length),
      lint(source.indexOf('hook(int a, int b) {}'), 'hook'.length),
    ]);
  }

  void test_named_fields_and_copyWith_do_not_count() async {
    await assertNoDiagnostics('''
class Base {
  const Base({this.a});

  final int? a;
}

class Look extends Base {
  const Look({
    super.a,
    required this.b,
    required this.c,
    this.d,
    this.e,
    this.f,
  });

  final int b;
  final int c;
  final int? d;
  final int? e;
  final int? f;

  Look copyWith({int? a, int? b, int? c, int? d, int? e, int? f}) => this;
}
''');
  }

  void test_positional_fields_still_count() async {
    // Without names, their order can be mixed up.
    final source = '''
class Place {
  const Place(this.a, this.b, this.c, this.d, this.e, this.f);

  final int a;
  final int b;
  final int c;
  final int d;
  final int e;
  final int f;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Place('), 'Place'.length),
    ]);
  }

  void test_split_positional_and_named_limits_clean() async {
    _useRule(
      ArgumentCountRule(
        PqtConfig.parseYaml('''
gates:
  argument_count:
    positional_limit: 2
    named_limit: 6
'''),
      ),
    );
    await assertNoDiagnostics('''
void widget(int a, int b, {int c = 0, int d = 0, int e = 0, int f = 0, int g = 0, int h = 0}) {}
''');
  }

  void test_split_positional_limit_fires() async {
    _useRule(
      ArgumentCountRule(
        PqtConfig.parseYaml('''
gates:
  argument_count:
    positional_limit: 2
    named_limit: 6
'''),
      ),
    );
    final source = '''
void bad(int a, int b, int c, {int d = 0}) {}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('bad'),
        'bad'.length,
        messageContainsAll: [
          '3 positional parameters, exceeding the limit of 2',
        ],
      ),
    ]);
  }

  void test_split_named_limit_fires() async {
    _useRule(
      ArgumentCountRule(
        PqtConfig.parseYaml('''
gates:
  argument_count:
    named_limit: 2
'''),
      ),
    );
    final source = '''
void cfg({int a = 0, int b = 0, int c = 0}) {}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('cfg'),
        'cfg'.length,
        messageContainsAll: ['3 named parameters, exceeding the limit of 2'],
      ),
    ]);
  }

  void test_primary_constructor_is_measured() async {
    _useLimit(2);
    final source = '''
class Point(final int x, final int y, final int z);
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Point'), 'Point'.length),
    ]);
  }

  void test_named_parameters_stored_in_private_fields_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Panel {
  Panel({int a = 0, int b = 0, int c = 0}) : _a = a, _b = b, _c = c;

  final int _a;
  final int _b;
  final int _c;

  int get sum => _a + _b + _c;
}
''');
  }

  void test_named_parameters_that_are_worked_on_still_count() async {
    _useLimit(1);
    final source = '''
class Panel {
  Panel({int a = 0, int b = 0}) : _a = a + 1, _b = b * 2;

  final int _a;
  final int _b;

  int get sum => _a + _b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Panel({'), 'Panel'.length),
    ]);
  }
}
