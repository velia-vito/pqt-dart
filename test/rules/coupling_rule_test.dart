import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/coupling_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CouplingRuleTest);
  });
}

/// Builds a config that sets only the coupling limit.
PqtConfig couplingConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  coupling:
    limit: $limit
''');

/// Builds a config that disables the coupling gate.
PqtConfig couplingConfigDisabled() => PqtConfig.parseYaml('''
gates:
  coupling:
    enabled: false
''');

@reflectiveTest
class CouplingRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = CouplingRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(CouplingRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(CouplingRule(couplingConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // Boundary pair at the configured limit.
  // ---------------------------------------------------------------------

  void test_exactly_limit_distinct_types_are_clean() async {
    _useLimit(3);
    await assertNoDiagnostics('''
class A {}

class B {}

class C {}

class Subject {
  A? a;
  B? b;
  C? c;
}
''');
  }

  void test_limit_plus_one_violates() async {
    _useLimit(3);
    final source = '''
class A {}

class B {}

class C {}

class D {}

class Subject {
  A? a;
  B? b;
  C? c;
  D? d;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  void test_default_limit_10_types_are_clean() async {
    final classes = List.generate(10, (i) => 'class T$i {}').join('\n\n');
    final fields = List.generate(10, (i) => '  T$i? f$i;').join('\n');
    await assertNoDiagnostics('''
$classes

class Subject {
$fields
}
''');
  }

  void test_default_limit_11_types_violate() async {
    final classes = List.generate(11, (i) => 'class T$i {}').join('\n\n');
    final fields = List.generate(11, (i) => '  T$i? f$i;').join('\n');
    final source =
        '''
$classes

class Subject {
$fields
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Counting semantics: distinctness, self-exclusion, reference surfaces.
  // ---------------------------------------------------------------------

  void test_repeated_references_count_once() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Only {}

class Subject {
  Only? a;

  Only? b;

  Only? get c => a;
}
''');
  }

  void test_self_references_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Self {
  Self? next;

  Self make() => Self();
}
''');
  }

  void test_all_reference_surfaces_count() async {
    // extends, with, implements, field type, parameter type, return
    // type, `is` operand and instance creation — all resolved.
    _useLimit(4);
    await assertNoDiagnostics('''
class Sup {}

class Ifc {}

mixin Mix {}

class Val {}

class Subject extends Sup with Mix implements Ifc {
  Val? v;

  void take(Val w) {}

  Val? build() => Val();
}
''');
  }

  void test_core_types_count_at_limit() async {
    // PLAN §2 is literal: every distinct other class-like element
    // counts — including core SDK types. `void` never resolves.
    // (One assert per test — the framework caches per-file results.)
    _useLimit(2);
    await assertNoDiagnostics('''
class Subject {
  int? a;

  String? b;
}
''');
  }

  void test_core_types_count_violates() async {
    _useLimit(1);
    final source = '''
class Subject {
  int? a;

  String? b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  void test_generic_type_parameters_do_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Subject<T> {
  T? value;

  T? get other => value;
}
''');
  }

  void test_nested_function_references_count_toward_enclosing_class() async {
    _useLimit(1);
    final source = '''
class T1 {}

class T2 {}

class Subject {
  void outer() {
    T1? a() => null;
    T2? b() => null;
    a();
    b();
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Other class-like declarations are measured too.
  // ---------------------------------------------------------------------

  void test_enum_declaration_is_measured() async {
    _useLimit(1);
    final source = '''
class T1 {}

class T2 {}

enum E {
  a;

  T1? f1() => null;

  T2? f2() => null;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('E '), 'E'.length)]);
  }

  void test_mixin_declaration_is_measured() async {
    _useLimit(1);
    final source = '''
class T1 {}

class T2 {}

mixin M {
  T1? f1;

  T2? f2;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('M '), 'M'.length)]);
  }

  void test_extension_declaration_is_measured() async {
    // The `on` clause type counts like any other type reference, so
    // this extension couples to int, T1 and T2.
    _useLimit(2);
    final source = '''
class T1 {}

class T2 {}

extension X on int {
  T1? g() => null;

  T2? h() => null;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('X '), 'X'.length)]);
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(CouplingRule(couplingConfigDisabled()));
    await assertNoDiagnostics('''
class T1 {}

class T2 {}

class Subject {
  T1? a;

  T2? b;
}
''');
  }
}
