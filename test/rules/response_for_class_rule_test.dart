import 'package:pqt_dart/src/rules/response_for_class_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ResponseForClassRuleTest);
  });
}

@reflectiveTest
class ResponseForClassRuleTest extends PqtRuleTest {
  ResponseForClassRuleTest()
    : super('response_for_class', ResponseForClassRule.new);

  void test_own_plus_called_fires_at_limit_4() async {
    useLimit(4);
    await assertFires('''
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
''', 'Alpha');
  }

  void test_own_plus_called_clean_at_limit_5() async {
    useLimit(5);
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
    useLimit(1);
    await assertFires('''
class Beta {
  void a() {
    b();
  }

  void b() {}
}
''', 'Beta');
  }

  void test_own_method_called_counts_once_clean_at_limit_2() async {
    useLimit(2);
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
    useLimit(2);
    await assertFires('''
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
''', 'Gamma');
  }

  // Null-aware calls `e?.pong()` are method invocations and count.
  // Foxtrot: own {m} + called {pong} -> RFC 2 -> fires at limit 1.

  void test_null_aware_call_counts() async {
    useLimit(1);
    await assertFires('''
class Echo {
  void pong() {}
}

class Foxtrot {
  void m(Echo? e) {
    e?.pong();
  }
}
''', 'Foxtrot');
  }

  // Calls in FIELD INITIALIZERS belong to the declaration's subtree.
  // Hotel: own {m} + called {compute} -> RFC 2 -> fires at limit 1.

  void test_field_initializer_call_counts() async {
    useLimit(1);
    await assertFires('''
class Helper {
  static int compute() => 0;
}

class Hotel {
  final int x = Helper.compute();

  void m() {}
}
''', 'Hotel');
  }

  void test_disabled_gate_is_quiet() async {
    use('enabled: false, limit: 1');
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
    useLimit(1);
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
    useLimit(1);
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
    useLimit(1);
    await assertFires('''
class Helper {
  int run() => 0;
}

extension type Widget(int id) {
  int use(Helper h) => h.run();
}
''', 'Widget');
  }
}
