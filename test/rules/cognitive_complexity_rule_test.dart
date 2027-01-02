import 'package:pqt_dart/src/rules/cognitive_complexity_rule.dart';

import '../rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CognitiveComplexityRuleTest);
  });
}

@reflectiveTest
class CognitiveComplexityRuleTest extends PqtRuleTest {
  CognitiveComplexityRuleTest()
    : super('cognitive', CognitiveComplexityRule.new);

  void test_simple_function_is_clean_at_default_limit() async {
    await assertNoDiagnostics('''
void alpha() {
  var a = true;
  if (a) {}
}
''');
  }

  void test_sixteen_flat_ifs_violate_default_limit() async {
    final ifs = List.generate(16, (i) => '  if (a) {}').join('\n');
    await assertFires('''
void beta() {
  var a = true;
$ifs
}
''', 'beta');
  }

  // ---------------------------------------------------------------------
  // Low-limit fixtures pinning the increment semantics
  // ---------------------------------------------------------------------

  void test_two_flat_ifs_exceed_limit_one() async {
    useLimit(1);
    await assertFires('''
void gamma() {
  var a = true;
  if (a) {}
  if (a) {}
}
''', 'gamma');
  }

  void test_else_if_counts_but_plain_else_does_not() async {
    useLimit(1);
    // else-if: +1 flat (total 2) -> violation; the else body adds nothing.
    await assertFires('''
void delta(int a, int b) {
  if (a == b) {} else if (a == 1) {} else {}
}
''', 'delta');
  }

  void test_single_if_is_clean_at_limit_one() async {
    useLimit(1);
    await assertNoDiagnostics('''
void epsilon() {
  var a = true;
  if (a) {}
}
''');
  }

  void test_nesting_adds_penalty() async {
    useLimit(1);
    // Inner if: +1 flat + 1 nesting = 2 -> violation even though the outer
    // if alone would be exactly 1.
    await assertFires('''
void zeta(bool a, bool b) {
  if (a) {
    if (b) {}
  }
}
''', 'zeta');
  }

  void test_logical_operator_sequence_counts_once() async {
    useLimit(1);
    // One run of &&: +1 -> clean at limit 1 no matter the chain length.
    await assertNoDiagnostics('''
bool eta(bool a, bool b, bool c) {
  return a && b && c && true;
}
''');
  }

  void test_two_operator_sequences_count_twice() async {
    useLimit(1);
    // && run + || run: +2 -> violation.
    await assertFires('''
bool theta(bool a, bool b, bool c) {
  return a && b || c;
}
''', 'theta');
  }

  void test_ternary_counts() async {
    useLimit(1);
    // Two ternaries: +1 each at depth 0 -> violation. (A single ternary
    // scores 1, which is clean at limit 1, so two are needed to trip it.)
    await assertFires('''
int iota(bool a) {
  var x = a ? 1 : 2;
  return a ? x : 3;
}
''', 'iota');
  }

  void test_unlabeled_break_and_continue_are_clean() async {
    useLimit(1);
    // The loop scores +1 (clean at limit 1); the unlabeled continue adds
    // nothing.
    await assertNoDiagnostics('''
void kappa() {
  for (var i = 0; i < 3; i++) {
    continue;
  }
}
''');
  }

  void test_labeled_break_counts() async {
    useLimit(1);
    // Loop: +1, labeled break: +1 -> violation. The unlabeled counterpart
    // (test_unlabeled_break_and_continue_are_clean) scores 1, so the delta
    // pins the label. A while-loop is used because an unconditional break
    // in a for-loop would make the increment dead code, and fixtures must
    // stay clean of built-in analyzer diagnostics.
    await assertFires('''
void lambda(bool c) {
  outer:
  while (c) {
    break outer;
  }
}
''', 'lambda');
  }

  void test_recursion_counts_once() async {
    useLimit(1);
    // if: +1, recursion: +1 -> violation. The recursive call itself does
    // not add more than the single recursion increment.
    await assertFires('''
int mu(int n) {
  if (n <= 1) return 1;
  return n * mu(n - 1);
}
''', 'mu');
  }

  void test_each_switch_counts() async {
    useLimit(1);
    // Two switches: +1 each at depth 0 -> violation.
    await assertFires('''
void nu(int x) {
  switch (x) {
    case 1:
      break;
    default:
      break;
  }
  switch (x) {
    case 2:
      break;
  }
}
''', 'nu');
  }

  void test_switch_case_count_does_not_matter() async {
    useLimit(1);
    // One switch with three cases still scores +1 -> clean at limit 1.
    await assertNoDiagnostics('''
void omega(int x) {
  switch (x) {
    case 1:
      break;
    case 2:
      break;
    default:
      break;
  }
}
''');
  }

  void test_catch_counts() async {
    useLimit(1);
    // Two catch clauses: +1 each at depth 0 -> violation.
    await assertFires('''
void xi() {
  try {} catch (e) {}
  try {} catch (e) {}
}
''', 'xi');
  }

  void test_closure_bodies_count_toward_enclosing_function() async {
    useLimit(1);
    // The closure body contributes to omicron's score: the if sits at the
    // closure body's depth (+1 plus depth 1), the && run adds +1.
    await assertFires('''
void omicron(bool a) {
  [true].forEach((x) {
    if (a && x) {}
  });
}
''', 'omicron');
  }

  void test_nested_named_functions_are_measured_independently() async {
    useLimit(1);
    // The outer function has a single if (clean at limit 1); the nested
    // named function has two (violation). Only the inner one reports.
    await assertFires('''
void pi() {
  var a = true;
  void inner() {
    if (a) {}
    if (a) {}
  }
  inner();
  if (a) {}
}
''', 'inner');
  }

  void test_methods_and_constructors_are_measured() async {
    useLimit(1);
    final source = '''
class rho {
  rho() {
    var a = true;
    if (a) {}
    if (a) {}
  }

  void sigma() {
    var a = true;
    if (a) {}
    if (a) {}
  }
}
''';
    // The unnamed constructor reports at its name — which is the class name
    // — so search for 'rho()' to avoid matching 'class rho' at offset 6.
    await assertDiagnostics(source, [
      lint(source.indexOf('rho()'), 'rho'.length),
      lint(source.indexOf('sigma'), 'sigma'.length),
    ]);
  }

  void test_named_constructor_reports_at_full_name() async {
    useLimit(1);
    final source = '''
class alpha {
  alpha.named() {
    var a = true;
    if (a) {}
    if (a) {}
  }
}
''';
    // A named constructor reports at the full 'alpha.named' name.
    await assertDiagnostics(source, [
      lint(source.indexOf('alpha.named'), 'alpha.named'.length),
    ]);
  }

  void test_disabled_gate_reports_nothing() async {
    use('enabled: false');
    final source = '''
void tau() {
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
    // Two top-level ifs: score 2 > 1.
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
    // The closure folds into host's score (4 > 1: each if sits at the
    // closure body's depth+1): one lint, at the declaration name — never
    // a second one at the closure.
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // T8-B1 regressions: firing-semantics fixes (case-clause guards,
  // collection elements, else-chain conditions, closure body depth). Each
  // fixture's measured score is pinned via messageContainsAll.
  // ---------------------------------------------------------------------

  void test_else_if_chained_condition_scores_at_chain_depth() async {
    useLimit(2);
    // if +1, the chained `else if` +1 flat, and the chained condition's
    // `&&` run +1 at the chain's own depth: E=3. Under the old semantics
    // the chained condition was not scored, so this was clean at limit 2.
    await assertFires(
      '''
void chi(bool a, bool b, bool c) {
  if (a) {} else if (b && c) {}
}
''',
      'chi',
      says: ['chi has a cognitive complexity of 3, exceeding the limit of 2.'],
    );
  }

  void test_if_case_guard_scores_at_the_ifs_depth() async {
    useLimit(1);
    // The if earns +1 and its case clause's `when` guard +1 at the if's
    // own depth (a CaseClause header condition): E=2.
    await assertFires(
      '''
void psi(Object? x) {
  if (x case final int n when n > 0) {}
}
''',
      'psi',
      says: ['psi has a cognitive complexity of 2, exceeding the limit of 1.'],
    );
  }

  void test_switch_statement_case_guard_scores_at_member_depth() async {
    useLimit(2);
    // The switch earns +1 at depth 0 and the member's `when` guard +1
    // plus the member depth 1 (a SwitchPatternCase): E=3.
    await assertFires(
      '''
void upsilon(int x, int y) {
  switch (x) {
    case final int n when n > y:
      break;
    default:
      break;
  }
}
''',
      'upsilon',
      says: [
        'upsilon has a cognitive complexity of 3, exceeding the limit of 2.',
      ],
    );
  }

  void test_switch_expression_case_guard_earns_nothing() async {
    useLimit(1);
    // T8-B1 adjudication (docs follow code): the switch earns +1 and the
    // guard's `&&` run +1, but the `when` guard itself earns NOTHING —
    // switch-expression cases are `SwitchExpressionCase` nodes, which the
    // scorer does not handle (the case kinds share no common public
    // interface), so they fall through to the children walk. Measured:
    // E=2.
    await assertFires(
      '''
int phi(Object? x, bool c) => switch (x) {
  final int n when n > 0 && c => n,
  _ => 0,
};
''',
      'phi',
      says: ['phi has a cognitive complexity of 2, exceeding the limit of 1.'],
    );
  }

  void test_if_element_else_if_chain_scores() async {
    useLimit(1);
    // SonarSource Cognitive Complexity: if (+1), else if (+1), else (+1) = 3.
    await assertFires(
      '''
void xi(bool a, bool b) {
  final xs = [if (a) 1 else if (b) 2 else 3];
}
''',
      'xi',
      says: ['xi has a cognitive complexity of 3, exceeding the limit of 1.'],
    );
  }

  void test_for_element_body_sits_one_level_deeper() async {
    useLimit(2);
    // The for element earns +1 at depth 0 and its body element (a
    // CollectionElement) sits one level deeper, so the ternary inside
    // scores +1 plus depth 1: E=3. Under the old semantics the for
    // element was not handled, so the ternary scored at depth 0 (E=1,
    // clean at limit 2).
    await assertFires(
      '''
void nu(bool a) {
  final xs = [for (final i in [1]) a ? i : 0];
}
''',
      'nu',
      says: ['nu has a cognitive complexity of 3, exceeding the limit of 2.'],
    );
  }

  void test_closure_body_scores_one_level_deeper() async {
    useLimit(2);
    // The folded closure body sits one level deeper: the if inside scores
    // +1 plus depth 1 and the `&&` run +1: E=3. Under the old semantics
    // the closure body was scored at depth 0 (E=2, clean at limit 2).
    await assertFires(
      '''
void omicron(bool a) {
  [true].forEach((x) {
    if (a && x) {}
  });
}
''',
      'omicron',
      says: [
        'omicron has a cognitive complexity of 3, exceeding the limit of 2.',
      ],
    );
  }
}
