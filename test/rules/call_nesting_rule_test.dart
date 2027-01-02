import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/call_nesting_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CallNestingRuleTest);
    defineReflectiveTests(CallNestingRuleFlutterTest);
  });
}

/// Builds a config that sets only the call-nesting limit.
PqtConfig nestingConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  call_nesting:
    limit: $limit
''');

/// Builds a config that disables the call-nesting gate.
PqtConfig nestingConfigDisabled() => PqtConfig.parseYaml('''
gates:
  call_nesting:
    enabled: false
''');

@reflectiveTest
class CallNestingRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = CallNestingRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(CallNestingRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(CallNestingRule(nestingConfigWithLimit(limit)));

  // NOTE: `sink` returns int so nested calls type-check (a void-returning
  // sink would trip the built-in argument-type diagnostics).

  // ---------------------------------------------------------------------
  // Default limit (4) — boundary pair at exactly limit / limit + 1.
  // ---------------------------------------------------------------------

  void test_four_deep_calls_are_clean_at_default_limit() async {
    await assertNoDiagnostics('''
void alpha() {
  sink(sink(sink(sink(1))));
}

int sink(int x) => x;
''');
  }

  void test_five_deep_calls_violate_default_limit() async {
    final source = '''
void alpha() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('alpha'), 'alpha'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Receivers do not nest: a fluent chain counts as depth 1.
  // ---------------------------------------------------------------------

  void test_fluent_chain_is_depth_one() async {
    _useLimit(1);
    // Beta().step().go() — three linked calls, but no argument nesting.
    // The Beta methods' arrow bodies each hold one construction (depth 1),
    // so everything stays exactly at the limit.
    await assertNoDiagnostics('''
class Beta {
  Beta step() => Beta();
  Beta go() => Beta();
}

void gamma() {
  Beta().step().go();
}
''');
  }

  // ---------------------------------------------------------------------
  // Constructors and function-expression invocations are call-like.
  // ---------------------------------------------------------------------

  void test_constructor_arguments_nest() async {
    _useLimit(1);
    // Box(Box(1)): the inner construction is an argument of the outer one
    // -> depth 2 > 1. The field is Object? so both arguments type-check.
    final source = '''
class Box {
  Box(this.value);
  final Object? value;
}

void delta() {
  Box(Box(1));
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('delta'), 'delta'.length),
    ]);
  }

  void test_function_expression_invocation_arguments_nest() async {
    _useLimit(1);
    // (f)(gamma(1)): the FEI's argument holds another call -> depth 2 > 1.
    final source = '''
int gamma(int x) => x;

void epsilon() {
  var f = gamma;
  (f)(gamma(1));
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('epsilon'), 'epsilon'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Dot shorthands (stable since Dart 3.10) are call-like too: `.name`
  // resolves against the expected type (B2a probe: the harness language
  // version parses shorthands without an experiment flag).
  // ---------------------------------------------------------------------

  void test_dot_shorthand_constructor_arguments_nest() async {
    _useLimit(1);
    // Beta host() => .named(inner()): the shorthand constructor
    // invocation roots at depth 1 and its argument adds 1 -> depth 2 > 1.
    final source = '''
class Beta {
  Beta.named(this.value);
  final Object? value;
}

void mu() {
  int inner() => 1;
  Beta host() => .named(inner());
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }

  void test_dot_shorthand_static_method_arguments_nest() async {
    _useLimit(1);
    // Beta host() => .make(inner()): the shorthand static-method
    // invocation roots at depth 1 and its argument adds 1 -> depth 2 > 1.
    // (The shorthand's expected type is the enclosing function's return
    // type, so `named` must be a static member OF Beta, not of int.)
    final source = '''
class Beta {
  Beta(this.value);
  final int value;
  static Beta make(int x) => Beta(x);
}

void nu() {
  int inner() => 1;
  Beta host() => .make(inner());
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Scoping: nested named functions are measured on their own.
  // ---------------------------------------------------------------------

  void test_nested_named_functions_are_measured_independently() async {
    _useLimit(1);
    // Outer: only the `inner();` call -> depth 1, clean at limit 1.
    // Inner: sink(sink(1)) -> depth 2 -> violation.
    final source = '''
void zeta() {
  void inner() {
    sink(sink(1));
  }
  inner();
}

int sink(int x) => x;
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Where the rule reports + config toggle.
  // ---------------------------------------------------------------------

  void test_methods_and_constructors_are_reported() async {
    _useLimit(1);
    final source = '''
class Eta {
  Eta() {
    sink(sink(1));
  }

  void theta() {
    sink(sink(2));
  }
}

int sink(int x) => x;
''';
    // The unnamed constructor reports at its name — which is the class
    // name — so search for 'Eta()' to avoid matching 'class Eta'.
    await assertDiagnostics(source, [
      lint(source.indexOf('Eta()'), 'Eta'.length),
      lint(source.indexOf('theta'), 'theta'.length),
    ]);
  }

  void test_super_constructor_invocation_is_not_measured() async {
    _useLimit(1);
    // super(sink(sink(1))) lives in the initializer list, which is never
    // measured; both constructors here have no body at all.
    await assertNoDiagnostics('''
class Base {
  Base(this.x);
  final int x;
}

class Gamma extends Base {
  Gamma() : super(sink(sink(1)));
}

int sink(int x) => x;
''');
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(CallNestingRule(nestingConfigDisabled()));
    final source = '''
void iota() {
  sink(sink(sink(sink(sink(1)))));
}

int sink(int x) => x;
''';
    await assertNoDiagnostics(source);
  }

  // ---------------------------------------------------------------------
  // Standalone function expressions.
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    _useLimit(1);
    final closure = '''() {
  sink(sink(sink(1)));
}''';
    final source =
        '''
final deep = $closure;

int sink(int x) => x;
''';
    // sink(sink(sink(1))) nests calls three deep > 1.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_closure_inside_named_function_reports_on_declaration_only() async {
    _useLimit(1);
    final source = '''
void host() {
  final f = () {
    sink(sink(sink(1)));
  };
}

int sink(int x) => x;
''';
    // The closure folds into host's depth (3 > 1): one lint at the
    // declaration name.
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }
}

/// Widget trees, with Flutter available.
@reflectiveTest
class CallNestingRuleFlutterTest extends AnalysisRuleTest {
  @override
  bool get addFlutterPackageDep => true;

  @override
  void setUp() {
    rule = CallNestingRule(nestingConfigWithLimit(1));
    super.setUp();
  }

  void test_widget_tree_adds_no_level() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';

Widget build() => Column(
  children: [
    Row(children: [Container(child: Column(children: [Text('a')]))]),
  ],
);
''');
  }

  void test_own_widgets_and_helpers_add_no_level() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';

class Panel extends StatelessWidget {
  const Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => framed(framed(Panel(child: child)));
}

Widget framed(Widget child) => Container(child: child);
''');
  }

  void test_calls_inside_a_widget_tree_still_nest() async {
    final source = '''
import 'package:flutter/widgets.dart';

String twice(String text) => text + text;

Widget build() => Column(children: [Text(twice(twice('a')))]);
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('build'), 'build'.length),
    ]);
  }

  void test_own_objects_inside_a_widget_tree_still_nest() async {
    final source = '''
import 'package:flutter/widgets.dart';

class Name {
  const Name(this.text);

  final String text;
}

String textOf(Name name) => name.text;

Widget build() => Row(children: [Text(textOf(Name('a')))]);
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('build'), 'build'.length),
    ]);
  }
}
