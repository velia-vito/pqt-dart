import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/response_for_class_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ResponseForClassRuleTest);
  });
}

/// Builds a config that sets only the response-for-class limit.
PqtConfig rfcConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  response_for_class:
    limit: $limit
''');

/// Builds a config that disables the response-for-class gate. The [limit]
/// keeps a firing-capable value so the disabled test is not vacuous (the
/// rule would report everything at that limit if enabled).
PqtConfig rfcConfigDisabled(int limit) => PqtConfig.parseYaml('''
gates:
  response_for_class:
    enabled: false
    limit: $limit
''');

@reflectiveTest
class ResponseForClassRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = ResponseForClassRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(ResponseForClassRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  void _useLimit(int limit) =>
      _useRule(ResponseForClassRule(rfcConfigWithLimit(limit)));

  // ---------------------------------------------------------------------
  // RFC (Chidamber & Kemerer 1994, textbook): the response set of a
  // declaration = its OWN methods UNION the distinct METHODS called
  // anywhere in its subtree (method bodies, field initializers, ...;
  // nested class-like declarations are measured on their own). Own
  // methods that are also called count ONCE (set union, per the
  // textbook's response-set definition). Top-level functions and
  // constructor calls are not methods and never count. The gate fires
  // when the set size EXCEEDS the limit (`response_for_class`,
  // default 50).
  // ---------------------------------------------------------------------

  // Alpha: own methods {own1, own2, own3} + distinct called methods
  // {doA, doB} (disjoint) -> RFC 5. Fires at limit 4, clean at limit 5.
  // The constructor is not a method and does not add to the count.

  void test_own_plus_called_fires_at_limit_4() async {
    _useLimit(4);
    final source = '''
class Other {
  void doA() {}

  void doB() {}
}

class Alpha {
  final Other other;

  Alpha(this.other);

  void own1() {
    other.doA();
  }

  void own2() {
    other.doB();
  }

  void own3() {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Alpha'), 'Alpha'.length),
    ]);
  }

  void test_own_plus_called_clean_at_limit_5() async {
    _useLimit(5);
    await assertNoDiagnostics('''
class Other {
  void doA() {}

  void doB() {}
}

class Alpha {
  final Other other;

  Alpha(this.other);

  void own1() {
    other.doA();
  }

  void own2() {
    other.doB();
  }

  void own3() {}
}
''');
  }

  // Beta: own {a, b}; a calls b (own). The union counts b ONCE -> RFC 2.
  // Fires at limit 1, clean at limit 2.

  void test_own_method_called_counts_once_fires_at_limit_1() async {
    _useLimit(1);
    final source = '''
class Beta {
  void a() {
    b();
  }

  void b() {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Beta'), 'Beta'.length),
    ]);
  }

  void test_own_method_called_counts_once_clean_at_limit_2() async {
    _useLimit(2);
    await assertNoDiagnostics('''
class Beta {
  void a() {
    b();
  }

  void b() {}
}
''');
  }

  // Gamma: own {m}. Called: inherited() (an INHERITED method -- counts),
  // Helper().run() (counts). Excluded: topFn() (top-level function, not a
  // method) and Helper() (constructor call, not a method). Union
  // {m, inherited, run} -> RFC 3 -> fires at limit 2. Base ({inherited})
  // and Helper ({run}) each measure 1 and stay clean.

  void test_inherited_counts_toplevel_and_ctor_do_not() async {
    _useLimit(2);
    final source = '''
class Base {
  void inherited() {}
}

void topFn() {}

class Helper {
  void run() {}
}

class Gamma extends Base {
  void m() {
    inherited();
    topFn();
    Helper().run();
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Gamma'), 'Gamma'.length),
    ]);
  }

  // Null-aware calls `e?.pong()` are method invocations and count.
  // Foxtrot: own {m} + called {pong} -> RFC 2 -> fires at limit 1.

  void test_null_aware_call_counts() async {
    _useLimit(1);
    final source = '''
class Echo {
  void pong() {}
}

class Foxtrot {
  void m(Echo? e) {
    e?.pong();
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Foxtrot'), 'Foxtrot'.length),
    ]);
  }

  // Calls in FIELD INITIALIZERS belong to the declaration's subtree.
  // Hotel: own {m} + called {compute} -> RFC 2 -> fires at limit 1.

  void test_field_initializer_call_counts() async {
    _useLimit(1);
    final source = '''
class Helper {
  static int compute() => 0;
}

class Hotel {
  final int x = Helper.compute();

  void m() {}
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Hotel'), 'Hotel'.length),
    ]);
  }

  void test_disabled_gate_is_quiet() async {
    _useRule(ResponseForClassRule(rfcConfigDisabled(1)));
    await assertNoDiagnostics('''
class Alpha {
  final Other other;

  Alpha(this.other);

  void own1() {
    other.doA();
  }

  void own2() {
    other.doB();
  }

  void own3() {}
}

class Other {
  void doA() {}

  void doB() {}
}
''');
  }

  // An anonymous extension has no name token: the diagnostic points at
  // the whole node. Own {dbl, trip} -> RFC 2 -> fires at limit 1.

  void test_anonymous_extension_reports_at_node() async {
    _useLimit(1);
    final source = '''
extension on int {
  int dbl() => this * 2;

  int trip() => dbl() * 3;
}

void tail() {}
''';
    final start = source.indexOf('extension');
    final end = source.indexOf('}');
    await assertDiagnostics(source, [lint(start, end + 1 - start)]);
  }

  // A declaration with neither methods nor calls measures 0 -> never
  // fires, even at limit 1.

  void test_class_without_methods_or_calls_is_quiet() async {
    _useLimit(1);
    await assertNoDiagnostics('''
class India {
  int x = 0;
}
''');
  }

  // Extension types are measured like the other class-like declarations
  // (same element-resolution path; the resolved ExtensionTypeElement is
  // an InstanceElement, so the guard passes). Own {use} + called {run}
  // -> RFC 2 -> fires at limit 1. (Extension types cannot declare
  // instance fields, so the member is a method.)

  void test_extension_type_response_set_fires_at_limit_1() async {
    _useLimit(1);
    final source = '''
class Helper {
  int run() => 0;
}

extension type Widget(int id) {
  int use(Helper h) => h.run();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Widget'), 'Widget'.length),
    ]);
  }
}
