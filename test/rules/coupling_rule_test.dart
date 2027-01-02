import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/coupling_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CouplingRuleTest);
    defineReflectiveTests(CouplingRuleFlutterTest);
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

  // dart:core exclusion (T8 B2): elements declared in `dart:core`
  // never count. The first test is the discriminating pair: a
  // non-core type PLUS two core types stays clean at limit 1 (it would
  // FIRE at limit 1 if core types still counted). The second pins the
  // pure case: a declaration whose only references are core types
  // references nothing countable.
  // (One assert per test — the framework caches per-file results.)

  void test_core_types_are_excluded() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Only {}

class Subject {
  Only? a;

  int? b;

  String? c;
}
''');
  }

  void test_core_types_only_references_are_clean() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Subject {
  int? a;

  String? b;
}
''');
  }

  // `Future` and `Stream` are declared in dart:async but re-exported by
  // dart:core, so they are core types too. So is the rest of the SDK: a class
  // is not harder to change because it has a Timer.

  void test_types_reexported_by_core_are_excluded() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Only {}

class Subject {
  Only? a;

  Future<int>? b;

  Stream<int>? c;
}
''');
  }

  void test_other_sdk_types_are_excluded() async {
    _useLimit(1);
    await assertNoDiagnostics('''
import 'dart:async';
import 'dart:io';

class Only {}

class Subject {
  Only? a;

  Completer<int>? b;

  Timer? c;

  File? d;
}
''');
  }

  void test_own_types_still_count_beside_sdk_types() async {
    _useLimit(1);
    final source = '''
import 'dart:async';

class One {}

class Two {}

class Subject {
  One? a;

  Two? b;

  Timer? c;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  // A sealed type and its cases count as one: Dart asks for every case
  // wherever the type is taken apart.

  void test_sealed_type_counts_once_with_its_cases() async {
    _useLimit(1);
    await assertNoDiagnostics('''
sealed class Node {}

sealed class Inner extends Node {}

class Leaf extends Node {}

class Branch extends Inner {}

class Root extends Inner {}

class Subject {
  int size(Node node) => switch (node) {
    Leaf() => 1,
    Branch() => 2,
    Root() => 3,
  };
}
''');
  }

  void test_subtypes_of_an_open_type_count_each() async {
    _useLimit(2);
    final source = '''
abstract class Node {}

class Leaf extends Node {}

class Branch extends Node {}

class Subject {
  bool isLeaf(Node node) => node is Leaf || node is! Branch;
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
    // The `on` clause type counts like any other type reference; `int`
    // is dart:core and no longer counts (T8 B2), so this extension
    // couples to T1 and T2.
    _useLimit(1);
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

  // Extension type declarations are measured like the other class-like
  // declarations (master-plan audit row: registration covers all three
  // element families). T1 and T2 count -> 2 references -> fires at
  // limit 1. The representation type is a NamedType like any other
  // (here `int`: dart:core, excluded). Extension types cannot declare
  // instance fields, so the members are methods.

  void test_extension_type_declaration_is_measured() async {
    _useLimit(1);
    final source = '''
class T1 {}

class T2 {}

extension type Wrapper(int id) {
  T1? f1() => null;

  T2? f2() => null;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Wrapper'), 'Wrapper'.length),
    ]);
  }

  // Dot shorthands (stable since Dart 3.10): `.create()` resolves to
  // Alpha.create (a ConstructorElement owned by Alpha) and `.make()`
  // to Beta.make (a MethodElement owned by Beta); the reference counts
  // toward the enclosing class-like declaration. Subject couples to
  // Alpha and Beta -> 2 references -> fires at limit 1.

  void test_dot_shorthand_invocations_count_their_owner() async {
    _useLimit(1);
    final source = '''
class Alpha {
  Alpha.create();
}

class Beta {
  static Beta make() => Beta();
}

class Subject {
  Alpha a() => .create();

  Beta b() => .make();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Subject'), 'Subject'.length),
    ]);
  }

  // Shorthand references to the declaration's OWN element never count
  // (same self-exclusion as written-out references). Shorthand resolves
  // static members and constructors only, so the fixture's shorthand
  // targets are a constructor and a static method.

  void test_dot_shorthand_self_reference_does_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Self {
  Self.create();

  static Self make() => Self.create();

  Self copy() => .create();

  Self pick() => .make();
}
''');
  }

  // `.tryParse('1')` resolves to int.tryParse (a static MethodElement);
  // int is declared in dart:core -> excluded, so the declaration stays
  // clean even though it references a member of a class-like element.
  // (Shorthand resolves static members and constructors only.)

  void test_dot_shorthand_into_a_core_type_does_not_count() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Subject {
  int? n() => .tryParse('1');
}
''');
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

/// Widgets, with Flutter available.
@reflectiveTest
class CouplingRuleFlutterTest extends AnalysisRuleTest {
  @override
  bool get addFlutterPackageDep => true;

  @override
  void setUp() {
    rule = CouplingRule(couplingConfigWithLimit(1));
    super.setUp();
  }

  void test_flutter_types_do_not_count() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';

class Model {}

class Panel extends StatelessWidget {
  const Panel(this.model);

  final Model model;

  @override
  Widget build(BuildContext context) =>
      Column(children: [Text('a'), Container(), Row(children: [])]);
}
''');
  }

  void test_own_types_still_count_in_a_widget() async {
    final source = '''
import 'package:flutter/widgets.dart';

class Model {}

class Store {}

class Panel extends StatelessWidget {
  const Panel(this.model, this.store);

  final Model model;

  final Store store;

  @override
  Widget build(BuildContext context) => Text('a');
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Panel'), 'Panel'.length),
    ]);
  }
}
