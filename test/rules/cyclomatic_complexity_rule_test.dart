import 'package:pqt_dart/src/rules/cyclomatic_complexity_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CyclomaticComplexityRuleTest);
  });
}

@reflectiveTest
class CyclomaticComplexityRuleTest extends PqtRuleTest {
  CyclomaticComplexityRuleTest()
    : super('cyclomatic_complexity', CyclomaticComplexityRule.new);

  void test_empty_function_is_clean_at_limit_one() async {
    useLimit(1);
    await assertNoDiagnostics('''
void alpha() {}
''');
  }

  void test_single_if_violates_limit_one() async {
    useLimit(1);
    await assertFires('''
void beta() {
  var a = true;
  if (a) {}
}
''', 'beta');
  }

  void test_ten_flat_ifs_violate_default_limit() async {
    final ifs = List.generate(10, (i) => '  if (a) {}').join('\n');
    await assertFires('''
void gamma() {
  var a = true;
$ifs
}
''', 'gamma');
  }

  void test_ten_flat_ifs_are_clean_at_limit_eleven() async {
    useLimit(11);
    final ifs = List.generate(10, (i) => '  if (a) {}').join('\n');
    await assertNoDiagnostics('''
void gamma() {
  var a = true;
$ifs
}
''');
  }

  // ---------------------------------------------------------------------
  // Increment semantics: +1 per if, loop kind, case, catch, ternary,
  // &&, ||, ??. Plain else / default / finally add nothing.
  // ---------------------------------------------------------------------

  void test_else_if_chain_counts_each_if() async {
    useLimit(2);
    // 1 + 2 IfStatements = 3 -> violates limit 2; the plain else adds
    // nothing. The boundary counterpart (limit 3) is clean.
    await assertFires('''
void delta(int a) {
  if (a == 1) {
  } else if (a == 2) {
  } else {
  }
}
''', 'delta');
  }

  void test_else_if_chain_is_clean_one_limit_higher() async {
    useLimit(3);
    await assertNoDiagnostics('''
void delta(int a) {
  if (a == 1) {
  } else if (a == 2) {
  } else {
  }
}
''');
  }

  void test_plain_else_adds_nothing() async {
    useLimit(2);
    // 1 + 1 IfStatement = 2 -> exactly at limit 2, clean.
    await assertNoDiagnostics('''
void epsilon(bool a) {
  if (a) {
  } else {
  }
}
''');
  }

  void test_loops_count_one_each() async {
    useLimit(2);
    // 1 + for + while = 3 -> violation.
    await assertFires('''
void zeta(int n) {
  for (var i = 0; i < n; i++) {}
  while (n > 0) {
    n--;
  }
}
''', 'zeta');
  }

  void test_finally_and_catch_only_catch_counts() async {
    useLimit(2);
    // 1 + 1 catch = 2 -> clean at limit 2 (try/finally add nothing).
    await assertNoDiagnostics('''
void eta() {
  try {
  } catch (e) {
  } finally {
  }
}
''');
  }

  void test_each_catch_clause_counts() async {
    useLimit(2);
    // 1 + 2 catches = 3 -> violation. Wildcard parameters keep the
    // built-in unused_catch_clause checker quiet; the first clause is
    // typed so the catch-all second clause is reachable (no
    // dead_code_catch_following_catch).
    await assertFires('''
void theta() {
  try {
  } on Exception catch (_) {
  } catch (_) {
  }
}
''', 'theta');
  }

  void test_switch_cases_count_default_is_free() async {
    useLimit(3);
    // 1 + 2 cases (default free) = 3 -> exactly at limit 3, clean.
    await assertNoDiagnostics('''
int iota(int x) {
  switch (x) {
    case 1:
      return 1;
    case 2:
      return 2;
    default:
      return 0;
  }
}
''');
  }

  void test_third_switch_case_violates() async {
    useLimit(3);
    // 1 + 3 cases = 4 -> violation.
    await assertFires('''
int iota(int x) {
  switch (x) {
    case 1:
      return 1;
    case 2:
      return 2;
    case 3:
      return 3;
    default:
      return 0;
  }
}
''', 'iota');
  }

  void test_switch_expression_cases_count_wildcard_is_free() async {
    useLimit(2);
    // 1 + 2 expression cases (wildcard default free) = 3 -> violation.
    await assertFires('''
int lambda(int x) {
  return switch (x) {
    1 => 10,
    2 => 20,
    _ => 0,
  };
}
''', 'lambda');
  }

  void test_ternary_counts() async {
    useLimit(1);
    // 1 + 1 ternary = 2 -> violation.
    await assertFires('''
int mu(bool a) {
  return a ? 1 : 2;
}
''', 'mu');
  }

  void test_logical_operators_count_per_occurrence() async {
    useLimit(2);
    // Unlike cognitive complexity (run-based), cyclomatic counts EVERY
    // && / || occurrence: 1 + 2 = 3 -> violation.
    await assertFires('''
bool nu(bool a, bool b, bool c) {
  return a && b && c;
}
''', 'nu');
  }

  void test_null_coalescing_counts() async {
    useLimit(1);
    // 1 + 1 ?? = 2 -> violation.
    await assertFires('''
int xi(int? a) {
  return a ?? 0;
}
''', 'xi');
  }

  void test_null_coalescing_assignment_does_not_count() async {
    useLimit(1);
    // ??= is an assignment, not a ?? decision: complexity stays 1.
    await assertNoDiagnostics('''
void omicron(int? a) {
  a ??= 1;
}
''');
  }

  // ---------------------------------------------------------------------
  // Scoping: closures count toward the enclosing function; nested named
  // functions are measured independently.
  // ---------------------------------------------------------------------

  void test_closure_bodies_count_toward_enclosing_function() async {
    useLimit(1);
    // 1 + 1 if (inside the closure) = 2 -> violation.
    await assertFires('''
void pi(bool a) {
  [true].forEach((x) {
    if (x && a) {}
  });
}
''', 'pi');
  }

  void test_nested_named_functions_are_measured_independently() async {
    useLimit(2);
    // Outer: 1 + 1 if = 2 -> clean at limit 2. Inner: 1 + 2 ifs = 3 ->
    // violation. Only the inner function reports.
    await assertFires('''
void rho() {
  var a = true;
  if (a) {}
  void inner() {
    if (a) {}
    if (a) {}
  }
  inner();
}
''', 'inner');
  }

  // ---------------------------------------------------------------------
  // Where the rule reports + config toggle.
  // ---------------------------------------------------------------------

  void test_methods_and_constructors_are_measured() async {
    useLimit(1);
    final source = '''
class sigma {
  sigma() {
    var a = true;
    if (a) {}
  }

  void tau() {
    var a = true;
    if (a) {}
  }
}
''';
    // The unnamed constructor reports at its name — which is the class
    // name — so search for 'sigma()' to avoid matching 'class sigma'.
    await assertDiagnostics(source, [
      lint(source.indexOf('sigma()'), 'sigma'.length),
      lint(source.indexOf('tau'), 'tau'.length),
    ]);
  }

  void test_disabled_gate_reports_nothing() async {
    use('enabled: false');
    final source = '''
void upsilon() {
  var a = true;
  if (a) {}
  if (a) {}
  if (a) {}
}
''';
    await assertNoDiagnostics(source);
  }

  // ---------------------------------------------------------------------
  // Standalone function expressions.
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    useLimit(1);
    final closure = '''(bool c) {
  if (c) {}
  if (c) {}
}''';
    final source = 'final decide = $closure;\n';
    // 1 + two decisions = 3 > 1.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_closure_inside_named_function_reports_on_declaration_only() async {
    useLimit(1);
    final source = '''
void host() {
  final f = (bool c) {
    if (c) {}
    if (c) {}
  };
}
''';
    // The closure folds into host's complexity (3 > 1): one lint at the
    // declaration name, none at the closure.
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Labeled break/continue.
  //
  // Spec (PLAN.md): count labeled break/continue +1, aligned with the
  // cognitive rule. Unlabeled break/continue count nothing.
  // ---------------------------------------------------------------------

  void test_labeled_break_in_for_counts_plus_one() async {
    useLimit(3);
    final source = '''
void kappa() {
  loop:
  for (var i = 0; i < 10; i++) {
    if (i > 5) {
      break loop;
    }
  }
}
''';
    // Pre-patch: 1 + for + if = 3, clean at limit 3. The conditional
    // guard keeps `i++` reachable (no dead_code diagnostic).
    // Post-patch: + labeled break = 4 > 3 → lint.
    await assertDiagnostics(source, [
      lint(source.indexOf('kappa'), 'kappa'.length),
    ]);
  }

  void test_labeled_continue_in_while_counts_plus_one() async {
    useLimit(2);
    final source = '''
void chi() {
  var flag = true;
  outer:
  while (flag) {
    continue outer;
  }
}
''';
    // 1 + while + labeled continue = 3 > 2.
    await assertDiagnostics(source, [
      lint(source.indexOf('chi'), 'chi'.length),
    ]);
  }

  void test_unlabeled_break_continue_count_nothing() async {
    useLimit(3);
    await assertNoDiagnostics('''
void psi() {
  for (var i = 0; i < 1; i++) {
    if (i > 1) {
      break;
    } else {
      continue;
    }
  }
}
''');
    // 1 + for + if = 3, exactly at the limit; the unlabeled break and
    // continue add nothing (else adds nothing).
  }

  // Over an enum or a sealed type, Dart asks for an arm per value: the switch
  // is one decision, and each guard one more.

  void test_switch_over_an_enum_is_one_decision() async {
    useLimit(2);
    await assertNoDiagnostics('''
enum Kind { a, b, c }

int f(Kind kind) => switch (kind) {
  Kind.a => 1,
  Kind.b => 2,
  Kind.c => 3,
};

void g(Kind kind) {
  switch (kind) {
    case Kind.a:
      print(1);
    case Kind.b:
      print(2);
    case Kind.c:
      print(3);
  }
}
''');
  }

  void test_switch_over_a_sealed_type_is_one_decision() async {
    useLimit(2);
    await assertNoDiagnostics('''
sealed class Node {}

class Leaf extends Node {}

class Branch extends Node {}

int size(Node node) => switch (node) {
  Leaf() => 1,
  Branch() => 2,
};
''');
  }

  void test_guards_and_arms_with_decisions_still_count() async {
    useLimit(3);
    // 1, the switch, the guard and the ternary.
    await assertFires('''
enum Kind { a, b, c }

int rank(Kind kind, int x) => switch (kind) {
  Kind.a when x > 1 => 1,
  Kind.a => x > 0 ? 2 : 3,
  Kind.b => 4,
  Kind.c => 5,
};
''', 'rank');
  }

  void test_switch_over_an_open_type_counts_each_arm() async {
    useLimit(2);
    await assertFires('''
int rank(String name) => switch (name) {
  'a' => 1,
  'b' => 2,
  _ => 3,
};
''', 'rank');
  }

  void test_if_element_counts_plus_one() async {
    useLimit(2);
    // 1 + 1 if-element = 2 -> exactly at limit 2, clean.
    await assertNoDiagnostics('''
List<int> omega(List<int> xs) => [
      if (xs.isEmpty) 0,
      1,
    ];
''');
  }

  void test_for_element_counts_plus_one() async {
    useLimit(2);
    // 1 + 1 for-element = 2 -> clean at limit 2.
    await assertNoDiagnostics('''
List<int> omega(List<int> xs) => [
      for (final x in xs) x,
    ];
''');
  }

  void test_if_and_for_elements_count_together() async {
    useLimit(2);
    // 1 + for-element + if-element body = 3 > 2 -> violation.
    await assertFires('''
List<int> omega(List<int> xs) => [
      for (final x in xs) if (x > 0) x,
    ];
''', 'omega');
  }
}
