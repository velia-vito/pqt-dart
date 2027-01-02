import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/class_cohesion_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ClassCohesionRuleTest);
  });
}

/// Builds a config that sets only the class-cohesion limit.
PqtConfig cohesionConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  class_cohesion:
    limit: $limit
''');

/// Builds a config that disables the class-cohesion gate. The [limit] keeps
/// a firing-capable value so the disabled test is not vacuous (the rule
/// would report everything at that limit if enabled).
PqtConfig cohesionConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  class_cohesion:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class ClassCohesionRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = ClassCohesionRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(ClassCohesionRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(ClassCohesionRule(cohesionConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // LCOM4 (Hitz & Montazeri 1995): the graph's nodes are the declaration's
  // OWN instance methods (constructors are not methods; STATIC methods are
  // excluded — they cannot touch instance fields); two methods are
  // connected when they access the SAME instance field of the declaration.
  // LCOM4 = the number of connected components; a method accessing no
  // instance field is an isolated node. A declaration with no eligible own
  // instance field is skipped entirely. The gate fires when the component
  // count EXCEEDS the limit (`class_cohesion`, default 2). 1 = fully
  // cohesive.
  // ---------------------------------------------------------------------

  // Beta's three methods each touch a DIFFERENT own field: no shared
  // field, every method isolated -> 3 components. Fires at limit 2 (the
  // default), clean at limit 3.

  void test_three_isolated_methods_fire_at_default_limit() async {
    _useLimit(2);
    final source = '''
class Beta {
  int x = 0;
  int y = 0;
  int z = 0;

  void m1() {
    x = 1;
  }

  void m2() {
    y = 2;
  }

  void m3() {
    z = 3;
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Beta'), 'Beta'.length),
    ]);
  }

  void test_three_isolated_methods_clean_at_limit_3() async {
    _useLimit(3);
    await assertNoDiagnostics('''
class Beta {
  int x = 0;
  int y = 0;
  int z = 0;

  void m1() {
    x = 1;
  }

  void m2() {
    y = 2;
  }

  void m3() {
    z = 3;
  }
}
''');
  }

  // Fieldless skip (audit fix): a declaration with no eligible own
  // instance field gives every method an isolated node, so the old rule
  // fired on ANY 3+-method fieldless declaration (extensions, stateless
  // mixins, pure interfaces) with no cohesion signal. Now skipped.

  void test_fieldless_class_like_is_skipped() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Beta {
  void m1() {}

  void m2() {}

  void m3() {}
}
''');
  }

  // Alpha: m1 and m2 share field x (connected); m3 touches only y
  // (isolated from the pair) -> 2 components. Fires at limit 1, clean at
  // limit 2. Also the only place a field NAME alone matters: y never
  // links m3 to the x-pair.

  void test_shared_field_connects_the_pair() async {
    _useLimit(2);
    await assertNoDiagnostics('''
class Alpha {
  int x = 0;
  int y = 0;

  void m1() {
    x = 1;
  }

  void m2() {
    x = 2;
  }

  void m3() {
    y = 3;
  }
}
''');
  }

  void test_two_components_fire_at_limit_1() async {
    _useLimit(1);
    final source = '''
class Alpha {
  int x = 0;
  int y = 0;

  void m1() {
    x = 1;
  }

  void m2() {
    x = 2;
  }

  void m3() {
    y = 3;
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Alpha'), 'Alpha'.length),
    ]);
  }

  // Every access form must connect to the SAME field x: bare, `this.x`,
  // a qualified `twin.x` (receiver type check) and a cascade `..x`.
  // All four methods connected -> 1 component -> clean even at limit 1.
  // If ANY form were missed, the class would split and fire.

  void test_all_access_forms_connect() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Gamma {
  int x = 0;

  void m1() {
    x = 1;
  }

  void m2() {
    this.x = 2;
  }

  void m3(Gamma twin) {
    twin.x = 3;
  }

  void m4() {
    Gamma()..x = 4;
  }
}
''');
  }

  // Bare READS and UPDATE forms connect like bare writes: a bare read of
  // an instance field resolves to its implicit getter — a
  // PropertyAccessorElement, which IS an ExecutableElement, so the
  // shadowing guard must not exclude it (red-team surface 6 found the
  // exclusion; bare writes already resolved past the guard).

  void test_bare_reads_and_updates_connect() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Eta {
  int x = 0;

  int get read1 => x;

  void bump() {
    x++;
  }

  int read2() {
    return x + 1;
  }
}
''');
  }

  // Foreign access must NOT connect: `super.tag` (inherited fields belong
  // to the superclass), `b.tag` (receiver is Base, not the measured
  // declaration) and bare `tag` (resolves to Base's field accessor — the
  // owner check rejects it: the field's enclosingElement is Base, not
  // Delta). Delta's own field `own` keeps the declaration measured; no
  // method touches it, so all three methods stay isolated -> 3 components
  // -> fires at limit 2. Base itself has no methods.

  void test_foreign_and_super_access_do_not_connect() async {
    _useLimit(2);
    final source = '''
class Base {
  int tag = 0;
}

class Delta extends Base {
  int own = 0;

  void m1() {
    super.tag = 1;
  }

  void m2(Base b) {
    b.tag = 2;
  }

  void m3() {
    tag = 3;
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Delta'), 'Delta'.length),
    ]);
  }

  // Static fields never count (instance fields only) and a LOCAL shadowing
  // a field name is not a field access. m1 touches only the static s (plus
  // the qualified static), m2 only a local shadow, m3 the real field x ->
  // 3 isolated methods -> fires at limit 2. If statics or the shadow
  // connected, m1/m2 would merge and the class would be clean.

  void test_static_and_shadowed_are_isolated() async {
    _useLimit(2);
    final source = '''
class Epsilon {
  static int s = 0;
  int x = 0;

  void m1() {
    s = 1;
    Epsilon.s = 2;
  }

  void m2() {
    int s = 8;
    s = 3;
  }

  void m3() {
    x = 5;
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Epsilon'), 'Epsilon'.length),
    ]);
  }

  // Static-method exclusion (audit fix): a static method cannot touch
  // instance fields, so counting it as a component distorted every class
  // that declared one (+1 per static). Pi's static `bump` is NOT a node;
  // m1/m2 share x (connected), m3 isolated -> 2 components -> clean at
  // limit 2, fires at limit 1.

  void test_static_methods_are_excluded_nodes() async {
    _useLimit(2);
    await assertNoDiagnostics('''
class Pi {
  static int s = 0;
  int x = 0;

  static void bump() {
    s = 1;
  }

  void m1() {
    x = 1;
  }

  void m2() {
    x = 2;
  }

  void m3() {}
}
''');
  }

  void test_static_methods_excluded_fire_at_limit_1() async {
    _useLimit(1);
    final source = '''
class Pi {
  static int s = 0;
  int x = 0;

  static void bump() {
    s = 1;
  }

  void m1() {
    x = 1;
  }

  void m2() {
    x = 2;
  }

  void m3() {}
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('Pi'), 'Pi'.length)]);
  }

  // Enums are measured like classes. Enum CONSTANTS are not instance
  // fields (they never connect methods); the three final instance fields
  // x, y and z each belong to one method -> 3 components -> fires at
  // limit 2.

  void test_enum_methods_are_isolated() async {
    _useLimit(2);
    final source = '''
enum Zeta {
  a,
  b;

  final int x = 0;
  final int y = 0;
  final int z = 0;

  int m1() => x;

  int m2() => y;

  int m3() => z;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Zeta'), 'Zeta'.length),
    ]);
  }

  // Mixins own instance fields like classes: bump (bare) and reset
  // (`this.`) share tag -> 1 component -> clean even at limit 1.

  void test_mixin_field_shares_connect() async {
    _useLimit(1);
    await assertNoDiagnostics('''
mixin Eta {
  int tag = 0;

  void bump() {
    tag++;
  }

  void reset() {
    this.tag = 0;
  }
}
''');
  }

  // Extensions own no instance fields (extension members are static or
  // operate on the extended type), so an anonymous extension is
  // fieldless -> skipped by the fieldless-skip fix. The whole-node
  // anchor branch in the rule stays for robustness.

  void test_anonymous_extension_is_fieldless_skipped() async {
    _useLimit(1);
    await assertNoDiagnostics('''
extension on int {
  int a() => 1;

  int b() => 2;

  int c() => 3;
}

void tail() {}
''');
  }

  // Extension types are measured like the other class-like declarations
  // (master-plan audit row: the registration covers cohesion, coupling
  // and response-for-class alike). The representation field `id` is an
  // own instance field: bump and peek share it (connected); away
  // touches nothing of the declaration -> isolated. 2 components ->
  // fires at limit 1. (Extension types cannot declare instance
  // fields, so the members are methods.)

  void test_extension_type_methods_are_measured() async {
    _useLimit(1);
    final source = '''
extension type Counter(int id) {
  int bump() => id + 1;

  int peek() => id;

  int away() => 0;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Counter'), 'Counter'.length),
    ]);
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(ClassCohesionRule(cohesionConfigDisabled(1)));
    await assertNoDiagnostics('''
class Beta {
  void m1() {}

  void m2() {}

  void m3() {}
}
''');
  }

  // Methods-only measurement: Theta has just a field, Iota just two
  // constructors -> no methods -> never measured -> clean at limit 1.

  void test_classes_without_methods_are_quiet() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Theta {
  int x = 0;
}

class Iota {
  int x;

  Iota(this.x);

  Iota.zero() : x = 0;
}
''');
  }

  void test_extension_with_explicit_getters_is_fieldless_skipped() async {
    _useLimit(1);
    await assertNoDiagnostics('''
extension ExGetters on int {
  int get a => this + 1;
  int get b => this + 2;
  int get c => this + 3;
}
''');
  }

  void test_method_call_edge_connects_components_lcom4() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Caller {
  int x = 0;

  void entry() => helper();

  void helper() {
    x++;
  }
}
''');
  }

  // A setter call hides behind an assignment: the name on its left has no
  // element of its own. Plain, compound and increment forms all connect.

  void test_setter_call_edges_connect_components_lcom4() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Player {
  int _volume = 0;

  int get volume => _volume;

  set volume(int value) {
    _volume = value;
  }

  void mute() {
    volume = 0;
  }

  void louder() {
    this.volume += 1;
  }

  void quieter() {
    volume--;
  }
}
''');
  }

  void test_write_only_setter_connects_its_callers() async {
    // `reset` touches no field; only the setter call joins it to the rest.
    _useLimit(1);
    await assertNoDiagnostics('''
class Player {
  int _volume = 0;

  set volume(int value) {
    _volume = value;
  }

  void reset() {
    volume = 0;
  }
}
''');
  }

  // Members without a body cannot touch a field: they are no components of
  // their own, but still connect the methods that call them.

  void test_external_members_are_not_components() async {
    _useLimit(1);
    await assertNoDiagnostics('''
extension type Store(Object _) {
  external void open();

  external void close();

  external int get size;
}
''');
  }

  void test_abstract_members_are_not_components() async {
    _useLimit(1);
    await assertNoDiagnostics('''
abstract class Shape {
  int x = 0;

  void draw();

  void erase();

  void move() {
    x++;
  }
}
''');
  }

  void test_bodiless_member_connects_its_callers() async {
    _useLimit(1);
    await assertNoDiagnostics('''
abstract class Shape {
  int x = 0;

  void draw();

  void move() {
    x++;
    draw();
  }

  void refresh() => draw();
}
''');
  }

  void test_methods_with_bodies_still_count_beside_external_ones() async {
    _useLimit(1);
    final source = '''
extension type Store(int id) {
  external void open();

  int next() => id + 1;

  int away() => 0;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Store'), 'Store'.length),
    ]);
  }

  // An override that touches nothing of the declaration answers a question
  // of the supertype; one with fields of its own still counts.

  void test_overrides_that_only_answer_are_not_components() async {
    _useLimit(1);
    await assertNoDiagnostics('''
abstract class Fonts {
  bool get isSupported;

  bool get asksFirst;

  List<String> families();
}

class ListedFonts implements Fonts {
  final List<String> _known = [];

  @override
  bool get isSupported => true;

  @override
  bool get asksFirst => false;

  @override
  List<String> families() => _known;
}
''');
  }

  void test_overrides_with_separate_fields_still_count() async {
    _useLimit(1);
    final source = '''
abstract class Both {
  int one();

  int two();
}

class Mixed implements Both {
  int a = 0;
  int b = 0;

  @override
  int one() => a;

  @override
  int two() => b;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Mixed'), 'Mixed'.length),
    ]);
  }

  // Extensions of the library work on the same private fields.

  void test_extension_in_the_library_connects_members() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Service {
  int _open = 0;
  int _saved = 0;

  void openOne() {
    _open++;
  }

  void saveOne() {
    _saved++;
  }
}

extension ServiceState on Service {
  int get waiting => _open - _saved;
}
''');
  }

  void test_extension_on_another_type_connects_nothing() async {
    _useLimit(1);
    final source = '''
class Service {
  int open = 0;
  int saved = 0;

  void openOne() {
    open++;
  }

  void saveOne() {
    saved++;
  }
}

class Other {}

extension OtherState on Other {
  int waiting(Service s) => s.open - s.saved;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Service'), 'Service'.length),
    ]);
  }

  void test_getter_call_edge_connects_components_lcom4() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class Box {
  int _x = 0;

  bool get isZero => _x == 0;

  int value() => isZero ? 0 : 1;
}
''');
  }

  void test_properties_are_not_components() async {
    // The getter and setter of one field are data, like a public field.
    _useLimit(1);
    await assertNoDiagnostics('''
class Panels {
  bool get isLeft => _isLeft;
  bool _isLeft = false;
  set isLeft(bool next) => _isLeft = next;

  bool get isRight => _isRight;
  bool _isRight = false;
  set isRight(bool next) => _isRight = next;

  int get count => _names.length;
  final List<String> _names = [];
}
''');
  }

  void test_methods_beside_properties_still_count() async {
    _useLimit(1);
    final source = '''
class Mixed {
  int get a => _a;
  int _a = 0;

  int _b = 0;
  void growB() => _b++;

  int _c = 0;
  void growC() => _c++;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Mixed'), 'Mixed'.length),
    ]);
  }

  void test_getters_over_several_fields_still_count() async {
    _useLimit(1);
    final source = '''
class Sums {
  int a = 0;
  int b = 0;
  int get first => a + b;

  int c = 0;
  int d = 0;
  int get second => c + d;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Sums'), 'Sums'.length),
    ]);
  }
}
