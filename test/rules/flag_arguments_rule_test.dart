import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/flag_arguments_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(FlagArgumentsRuleTest);
  });
}

/// Builds a config that sets only the flag-arguments limit.
PqtConfig flagConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  flag_arguments:
    limit: $limit
''');

/// Builds a config that disables the flag-arguments gate. The [limit]
/// keeps a firing-capable value so the disabled test is not vacuous (the
/// rule would report everything at that limit if enabled).
PqtConfig flagConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  flag_arguments:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class FlagArgumentsRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = FlagArgumentsRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(FlagArgumentsRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(FlagArgumentsRule(flagConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // A parameter counts when its RESOLVED element type is core bool
  // (isDartCoreBool semantics, probe-verified): positional AND named;
  // nullable `bool?` counts; typedef'd bools count; field formals
  // resolve from the field. Containers (`List<bool>`), function types
  // (`bool Function()`) and untyped parameters never count. The gate
  // fires when the count EXCEEDS the limit (`flag_arguments`, default
  // 1). Scope = the function family: top-level functions, methods
  // (setters included), constructors, standalone function expressions;
  // local functions measure on their own, nested closures fold away.
  // ---------------------------------------------------------------------

  void test_two_positional_bools_fire_at_limit_1() async {
    _useLimit(1);
    final source = '''
void f(bool a, bool b) {}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f('), 'f'.length)]);
  }

  void test_two_positional_bools_clean_at_limit_2() async {
    _useLimit(2);
    await assertNoDiagnostics('''
void f(bool a, bool b) {}
''');
  }

  // Named parameters count exactly like positional ones (the official
  // avoid_positional_boolean_parameters lint covers positional only).

  void test_named_bools_count() async {
    _useLimit(1);
    final source = '''
void f({required bool a, bool b = false}) {}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f('), 'f'.length)]);
  }

  void test_one_bool_among_others_is_clean() async {
    _useLimit(1);
    await assertNoDiagnostics('''
void f(bool a, {int b = 0, String c = 'x'}) {}
''');
  }

  // The parameter type must BE bool: containers holding bools and
  // function types returning bools never count.

  void test_container_and_function_types_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
void f(List<bool> a, bool Function() b, Map<String, bool> c) {}
''');
  }

  // Field formals resolve through the field's type: two bool fields ->
  // 2 -> fires at the ctor's errorRange (the class name).

  void test_field_formals_resolve_from_fields() async {
    _useLimit(1);
    final source = '''
class C {
  bool a;
  bool b;

  C(this.a, this.b);
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('C(this'), 'C'.length),
    ]);
  }

  // isDartCoreBool is true for NULLABLE bool too: a nullable boolean is
  // still a flag (documented semantics).

  void test_nullable_bools_count() async {
    _useLimit(1);
    final source = '''
void f(bool? a, bool? b) {}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f('), 'f'.length)]);
  }

  // Resolution-based counting: a typedef aliasing bool resolves to bool.

  void test_typedef_bools_count() async {
    _useLimit(1);
    final source = '''
typedef Flag = bool;

void f(Flag a, Flag b) {}
''';
    await assertDiagnostics(source, [lint(source.indexOf('f('), 'f'.length)]);
  }

  // Every measured form reports at the family-standard location: the
  // standalone closure (whole expression), the ctor (errorRange = the
  // class name at the ctor site), the method (name token). Source order.

  void test_all_function_forms_measured() async {
    _useLimit(1);
    final source = '''
final handler = (bool a, bool b) => a;

class K {
  bool x;
  bool y;

  K(this.x, this.y);

  void m(bool a, bool b) {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('(bool a'), '(bool a, bool b) => a'.length),
      lint(source.indexOf('K(this'), 'K'.length),
      lint(source.indexOf('m(bool'), 'm'.length),
    ]);
  }

  // A closure nested inside a named declaration folds into it and is
  // NOT measured on its own: outer has no parameters of its own ->
  // clean even at limit 1.

  void test_nested_closure_folds_away() async {
    _useLimit(1);
    await assertNoDiagnostics('''
void outer() {
  final cl = (bool a, bool b) => a;
}
''');
  }

  // Local functions are declarations: measured on their own (family
  // precedent). outer has no parameters; inner has two -> only inner
  // fires, at its own name.

  void test_local_function_measured_on_its_own() async {
    _useLimit(1);
    final source = '''
void outer() {
  void inner(bool a, bool b) {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  // Setters are methods and their parameter counts — but the language
  // gives setters EXACTLY ONE parameter (wrongNumberOfParametersForSetter
  // otherwise), so a setter can never exceed a positive limit. This is
  // the count == limit boundary for the setter form: clean.

  void test_single_bool_setter_is_clean() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class S {
  set enabled(bool v) {}
}
''');
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(FlagArgumentsRule(flagConfigDisabled(1)));
    await assertNoDiagnostics('''
void f(bool a, bool b) {}
''');
  }

  // ---------------------------------------------------------------------
  // @override exemption (T8-B3 adjudication)
  // ---------------------------------------------------------------------

  // FINDING (T8-B3 adjudication): an overriding member's parameter list
  // is dictated by the base-class signature — counting its bools would
  // demand an API change the override cannot make alone. Both sides of
  // the adjudication are pinned here: the annotated override is EXEMPT,
  // the identical un-annotated member still fires.
  void test_override_member_is_exempt() async {
    _useLimit(1);
    final source = '''
abstract class Base {
  void run(bool a, bool b);
}

class Impl extends Base {
  @override
  void run(bool a, bool b) {}
}
''';
    // Base's own declaration still fires (2 bools > limit 1); the
    // @override in Impl is exempt, so exactly ONE diagnostic -- at
    // Base's bodyless declaration.
    await assertDiagnostics(source, [
      lint(source.indexOf('run(bool a, bool b);'), 'run'.length),
    ]);
  }

  void test_unannotated_same_shape_still_fires() async {
    _useLimit(1);
    final source = '''
abstract class Base {
  void run(bool a, bool b);
}

class Impl extends Base {
  void run(bool a, bool b) {}
}
''';
    // Same fixture minus the annotation: BOTH declarations fire, in
    // source order.
    await assertDiagnostics(source, [
      lint(source.indexOf('run(bool a, bool b);'), 'run'.length),
      lint(source.indexOf('run(bool a, bool b) {}'), 'run'.length),
    ]);
  }

  void test_named_fields_and_copyWith_do_not_count() async {
    await assertNoDiagnostics('''
class Query {
  const Query({this.isWhole = false, this.isExact = false});

  final bool isWhole;
  final bool isExact;

  Query copyWith({bool? isWhole, bool? isExact}) => this;
}
''');
  }

  void test_split_positional_and_named_flag_limits_clean() async {
    _useRule(
      FlagArgumentsRule(
        PqtConfig.parseYaml('''
gates:
  flag_arguments:
    positional_limit: 0
    named_limit: 2
'''),
      ),
    );
    await assertNoDiagnostics('''
void ok({bool a = false, bool b = false}) {}
''');
  }

  void test_split_positional_flag_limit_fires() async {
    _useRule(
      FlagArgumentsRule(
        PqtConfig.parseYaml('''
gates:
  flag_arguments:
    positional_limit: 0
    named_limit: 2
'''),
      ),
    );
    final source = '''
void bad(bool a, {bool b = false}) {}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('bad'),
        'bad'.length,
        messageContainsAll: [
          '1 positional boolean parameters, exceeding the limit of 0',
        ],
      ),
    ]);
  }

  void test_split_named_flag_limit_fires() async {
    _useRule(
      FlagArgumentsRule(
        PqtConfig.parseYaml('''
gates:
  flag_arguments:
    named_limit: 1
'''),
      ),
    );
    final source = '''
void bad({bool a = false, bool b = false}) {}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('bad'),
        'bad'.length,
        messageContainsAll: [
          '2 named boolean parameters, exceeding the limit of 1',
        ],
      ),
    ]);
  }

  void test_primary_constructor_is_measured() async {
    _useLimit(1);
    final source = '''
class Flags(final bool a, final bool b);
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Flags'), 'Flags'.length),
    ]);
  }

  void test_named_flags_stored_in_private_fields_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Panels {
  Panels({bool isLeft = true, bool isRight = true})
    : _isLeft = isLeft,
      _isRight = isRight;

  final bool _isLeft;
  final bool _isRight;

  bool get isOpen => _isLeft || _isRight;
}
''');
  }

  void test_positional_flags_stored_in_private_fields_still_count() async {
    _useLimit(1);
    final source = '''
class Panels {
  Panels(bool isLeft, bool isRight) : _isLeft = isLeft, _isRight = isRight;

  final bool _isLeft;
  final bool _isRight;

  bool get isOpen => _isLeft || _isRight;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Panels('), 'Panels'.length),
    ]);
  }
}
