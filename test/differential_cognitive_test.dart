import 'package:pqt_dart/src/rules/cognitive_complexity_rule.dart';

import 'rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCognitiveTest);
  });
}

@reflectiveTest
class DifferentialCognitiveTest extends PqtRuleTest {
  DifferentialCognitiveTest() : super('cognitive', CognitiveComplexityRule.new);

  void test_fifteen_flat_ifs_clean_at_default() async {
    final ifs = List.generate(15, (i) => '  if (a) {}').join('\n');
    await assertNoDiagnostics('''
void gamma() {
  var a = true;
$ifs
}
''');
  }

  void test_sixteen_flat_ifs_lint_at_default() async {
    final ifs = List.generate(16, (i) => '  if (a) {}').join('\n');
    await assertFires('''
void delta() {
  var a = true;
$ifs
}
''', 'delta');
  }

  // ---------------------------------------------------------------------
  // Nesting depth: the inner construct earns +1 flat plus +1 depth.
  // ---------------------------------------------------------------------

  static const _nestedIfsScoreThree = '''
void nestedIfs(bool a, bool b) {
  if (a) {
    if (b) {}
  }
}
''';

  void test_nested_ifs_score_three_clean() =>
      assertAtMost(3, _nestedIfsScoreThree);

  void test_nested_ifs_score_three_fires() =>
      assertAtLeast(3, _nestedIfsScoreThree, 'nestedIfs');

  static const _ifInLoopScoresThree = '''
void ifInLoop(bool a) {
  for (var i = 0; i < 3; i++) {
    if (a) {}
  }
}
''';

  void test_if_in_loop_scores_three_clean() =>
      assertAtMost(3, _ifInLoopScoresThree);

  void test_if_in_loop_scores_three_fires() =>
      assertAtLeast(3, _ifInLoopScoresThree, 'ifInLoop');

  static const _loopInIfScoresThree = '''
void loopInIf(bool a) {
  if (a) {
    for (var i = 0; i < 3; i++) {}
  }
}
''';

  void test_loop_in_if_scores_three_clean() =>
      assertAtMost(3, _loopInIfScoresThree);

  void test_loop_in_if_scores_three_fires() =>
      assertAtLeast(3, _loopInIfScoresThree, 'loopInIf');

  static const _switchInIfScoresThree = '''
void switchInIf(bool a, int x) {
  if (a) {
    switch (x) {
      case 1:
        break;
      default:
        break;
    }
  }
}
''';

  void test_switch_in_if_scores_three_clean() =>
      assertAtMost(3, _switchInIfScoresThree);

  void test_switch_in_if_scores_three_fires() =>
      assertAtLeast(3, _switchInIfScoresThree, 'switchInIf');

  static const _catchInIfScoresThree = '''
void catchInIf(bool a) {
  if (a) {
    try {} catch (e) {}
  }
}
''';

  void test_catch_in_if_scores_three_clean() =>
      assertAtMost(3, _catchInIfScoresThree);

  void test_catch_in_if_scores_three_fires() =>
      assertAtLeast(3, _catchInIfScoresThree, 'catchInIf');

  static const _ternaryInIfScoresThree = '''
int ternaryInIf(bool a, bool b) {
  if (a) return b ? 1 : 2;
  return 0;
}
''';

  void test_ternary_in_if_scores_three_clean() =>
      assertAtMost(3, _ternaryInIfScoresThree);

  void test_ternary_in_if_scores_three_fires() =>
      assertAtLeast(3, _ternaryInIfScoresThree, 'ternaryInIf');

  // ---------------------------------------------------------------------
  // Else chains.
  // ---------------------------------------------------------------------

  static const _elseIfIsPlusOneFlat = '''
void elseIf(int a, int b) {
  if (a == b) {} else if (a == 1) {}
}
''';

  void test_else_if_is_plus_one_flat_clean() =>
      assertAtMost(2, _elseIfIsPlusOneFlat);

  void test_else_if_is_plus_one_flat_fires() =>
      assertAtLeast(2, _elseIfIsPlusOneFlat, 'elseIf');

  void test_plain_else_earns_zero_over_two_if_baseline_clean() async {
    // SonarSource Cognitive Complexity: two top-level ifs (+2) plus a
    // plain else (+1 flat) score exactly 3.
    await assertAtMost(3, '''
void plainElse(int a, int b) {
  if (a == b) {} else {}
  if (a == 1) {}
}
''');
  }

  void test_plain_else_earns_zero_over_two_if_baseline_fires() async {
    // SonarSource Cognitive Complexity: two top-level ifs (+2) plus a
    // plain else (+1 flat) score 3, firing at limit 2.
    await assertAtLeast(2, '''
void plainElse(int a, int b) {
  if (a == b) {} else {}
  if (a == 1) {}
}
''', 'plainElse');
  }

  static const _elseIfElseIfChainScoresThree = '''
void elseChain(int a, int b) {
  if (a == b) {} else if (a == 1) {} else if (a == 2) {}
}
''';

  void test_else_if_else_if_chain_scores_three_clean() =>
      assertAtMost(3, _elseIfElseIfChainScoresThree);

  void test_else_if_else_if_chain_scores_three_fires() =>
      assertAtLeast(3, _elseIfElseIfChainScoresThree, 'elseChain');

  // ---------------------------------------------------------------------
  // Loops.
  // ---------------------------------------------------------------------

  // Sibling statements: each earns +1 flat with no nesting penalty.
  static const _forAndIfAtSameDepthScoreTwo = '''
void forAndIf(bool a) {
  for (var i = 0; i < 3; i++) {}
  if (a) {}
}
''';

  void test_for_and_if_at_same_depth_score_two_clean() =>
      assertAtMost(2, _forAndIfAtSameDepthScoreTwo);

  void test_for_and_if_at_same_depth_score_two_fires() =>
      assertAtLeast(2, _forAndIfAtSameDepthScoreTwo, 'forAndIf');

  static const _nestedForScoresThree = '''
void nestedFor() {
  for (var i = 0; i < 3; i++) {
    for (var j = 0; j < 3; j++) {}
  }
}
''';

  void test_nested_for_scores_three_clean() =>
      assertAtMost(3, _nestedForScoresThree);

  void test_nested_for_scores_three_fires() =>
      assertAtLeast(3, _nestedForScoresThree, 'nestedFor');

  static const _whilePlusIfScoresThree = '''
void whilePlusIf(bool a) {
  while (a) {
    if (a) {}
  }
}
''';

  void test_while_plus_if_scores_three_clean() =>
      assertAtMost(3, _whilePlusIfScoresThree);

  void test_while_plus_if_scores_three_fires() =>
      assertAtLeast(3, _whilePlusIfScoresThree, 'whilePlusIf');

  // FINDING (fixture): an unconditional `break` in the do body makes the
  // analyzer's own dead_code diagnostic fire on the `while (a)` condition,
  // so the body prints the loop counter instead. The do-while still scores
  // +1 flat +1 depth = 2 inside the for (+1): total 3.
  static const _doInForScoresThree = '''
void doInFor(bool a) {
  for (var i = 0; i < 3; i++) {
    do {
      print(i);
    } while (a);
  }
}
''';

  void test_do_in_for_scores_three_clean() =>
      assertAtMost(3, _doInForScoresThree);

  void test_do_in_for_scores_three_fires() =>
      assertAtLeast(3, _doInForScoresThree, 'doInFor');

  // ---------------------------------------------------------------------
  // Switch.
  // ---------------------------------------------------------------------

  static const _switchAndIfAtSameDepthScoreTwo = '''
void switchAndIf(int x, bool a) {
  switch (x) {
    case 1:
      break;
    default:
      break;
  }
  if (a) {}
}
''';

  void test_switch_and_if_at_same_depth_score_two_clean() =>
      assertAtMost(2, _switchAndIfAtSameDepthScoreTwo);

  void test_switch_and_if_at_same_depth_score_two_fires() =>
      assertAtLeast(2, _switchAndIfAtSameDepthScoreTwo, 'switchAndIf');

  static const _caseWithNestedIfScoresThree = '''
void caseWithNestedIf(int x, bool a) {
  switch (x) {
    case 1:
      if (a) {}
      break;
    default:
      break;
  }
}
''';

  void test_case_with_nested_if_scores_three_clean() =>
      assertAtMost(3, _caseWithNestedIfScoresThree);

  void test_case_with_nested_if_scores_three_fires() =>
      assertAtLeast(3, _caseWithNestedIfScoresThree, 'caseWithNestedIf');

  static const _switchExpressionWithTernaryInCaseScoresThree = '''
int switchExpr(int x, bool b) {
  return switch (x) {
    1 => b ? 1 : 2,
    _ => 0,
  };
}
''';

  void test_switch_expression_with_ternary_in_case_scores_three_clean() =>
      assertAtMost(3, _switchExpressionWithTernaryInCaseScoresThree);

  void test_switch_expression_with_ternary_in_case_scores_three_fires() =>
      assertAtLeast(
        3,
        _switchExpressionWithTernaryInCaseScoresThree,
        'switchExpr',
      );

  // Two switches (+1 each) with wildly different case counts: the score
  // depends on the number of switches, never on the number of cases.
  static const _caseCountIsIrrelevant = '''
void caseCount(int x) {
  switch (x) {
    case 1:
      break;
    case 2:
      break;
    case 3:
      break;
    default:
      break;
  }
  switch (x) {
    case 9:
      break;
  }
}
''';

  void test_case_count_is_irrelevant_clean() =>
      assertAtMost(2, _caseCountIsIrrelevant);

  void test_case_count_is_irrelevant_fires() =>
      assertAtLeast(2, _caseCountIsIrrelevant, 'caseCount');

  // ---------------------------------------------------------------------
  // Try / catch / finally.
  // ---------------------------------------------------------------------

  static const _catchWithNestedIfScoresThree = '''
void catchWithIf(bool a) {
  try {} catch (e) {
    if (a) {}
  }
}
''';

  void test_catch_with_nested_if_scores_three_clean() =>
      assertAtMost(3, _catchWithNestedIfScoresThree);

  void test_catch_with_nested_if_scores_three_fires() =>
      assertAtLeast(3, _catchWithNestedIfScoresThree, 'catchWithIf');

  static const _finallyEarnsZeroOverTwoIfs = '''
void finallyZero(bool a) {
  try {
    if (a) {}
  } finally {
    if (a) {}
  }
}
''';

  void test_finally_earns_zero_over_two_ifs_clean() =>
      assertAtMost(2, _finallyEarnsZeroOverTwoIfs);

  void test_finally_earns_zero_over_two_ifs_fires() =>
      assertAtLeast(2, _finallyEarnsZeroOverTwoIfs, 'finallyZero');

  // ---------------------------------------------------------------------
  // Ternary and logical operators.
  // ---------------------------------------------------------------------

  static const _ternaryPlusIfScoreTwo = '''
int ternaryPlusIf(bool a, bool b) {
  var x = a ? 1 : 2;
  if (b) {}
  return x;
}
''';

  void test_ternary_plus_if_score_two_clean() =>
      assertAtMost(2, _ternaryPlusIfScoreTwo);

  void test_ternary_plus_if_score_two_fires() =>
      assertAtLeast(2, _ternaryPlusIfScoreTwo, 'ternaryPlusIf');

  static const _nestedTernaryScoresThree = '''
int nestedTernary(bool a, bool b) {
  return a ? (b ? 1 : 2) : 3;
}
''';

  void test_nested_ternary_scores_three_clean() =>
      assertAtMost(3, _nestedTernaryScoresThree);

  void test_nested_ternary_scores_three_fires() =>
      assertAtLeast(3, _nestedTernaryScoresThree, 'nestedTernary');

  // One maximal && run (+1) no matter how long the chain, plus one
  // filler if (+1).
  static const _andRunOncePlusFiller = '''
bool andRun(bool a, bool b, bool c) {
  var r = a && b && c && true;
  if (r) {}
  return r;
}
''';

  void test_and_run_once_plus_filler_clean() =>
      assertAtMost(2, _andRunOncePlusFiller);

  void test_and_run_once_plus_filler_fires() =>
      assertAtLeast(2, _andRunOncePlusFiller, 'andRun');

  // One && run and one || run (+2), plus one filler if (+1).
  static const _andOrTwoRunsPlusFiller = '''
bool andOrRun(bool a, bool b, bool c) {
  var r = a && b || c;
  if (r) {}
  return r;
}
''';

  void test_and_or_two_runs_plus_filler_clean() =>
      assertAtMost(3, _andOrTwoRunsPlusFiller);

  void test_and_or_two_runs_plus_filler_fires() =>
      assertAtLeast(3, _andOrTwoRunsPlusFiller, 'andOrRun');

  // FINDING: `??` and `??=` earn NO cognitive increment here, while the
  // cyclomatic gate counts them. Both fixtures below carry exactly two
  // filler ifs so their real score is 2; the operators contribute nothing.
  static const _nullCoalescingIsZero = '''
int nullCoalescing(int? x) {
  var y = x ?? 1;
  if (y > 0) {}
  if (y > 1) {}
  return y;
}
''';

  void test_null_coalescing_is_zero_clean() =>
      assertAtMost(2, _nullCoalescingIsZero);

  void test_null_coalescing_is_zero_fires() =>
      assertAtLeast(2, _nullCoalescingIsZero, 'nullCoalescing');

  // FINDING: `??` and `??=` earn NO cognitive increment here, while the
  // cyclomatic gate counts them. Both fixtures (null_coalescing above and
  // this one) carry exactly two filler ifs so their real score is 2; the
  // operators contribute nothing. Fixture note: after `y ??= 1` the
  // analyzer promotes `y` to non-null, so `y == null` / `y ?? 0` drew
  // unnecessary_null_comparison, dead_code and dead_null_aware_expression;
  // the nullable comparisons and the `??` therefore sit on the still-
  // nullable parameter `x`.
  static const _nullAwareAssignIsZero = '''
int nullAwareAssign(int? x) {
  int? y = x;
  y ??= 1;
  if (y == 1) {}
  if (x == null) {}
  return x ?? 0;
}
''';

  void test_null_aware_assign_is_zero_clean() =>
      assertAtMost(2, _nullAwareAssignIsZero);

  void test_null_aware_assign_is_zero_fires() =>
      assertAtLeast(2, _nullAwareAssignIsZero, 'nullAwareAssign');

  // ---------------------------------------------------------------------
  // Labeled jumps.
  // ---------------------------------------------------------------------

  // Loop +1, labeled break +1. A while loop is used because an
  // unconditional break in a for-loop would make the increment dead code.
  static const _labeledBreakInWhileScoresTwo = '''
void labeledBreak(bool c) {
  outer:
  while (c) {
    break outer;
  }
}
''';

  void test_labeled_break_in_while_scores_two_clean() =>
      assertAtMost(2, _labeledBreakInWhileScoresTwo);

  void test_labeled_break_in_while_scores_two_fires() =>
      assertAtLeast(2, _labeledBreakInWhileScoresTwo, 'labeledBreak');

  // Loop +1, nested if +2, labeled continue +1.
  static const _labeledContinueInNestedIfScoresFour = '''
void labeledContinue(bool a, bool b) {
  outer:
  while (a) {
    if (b) {
      continue outer;
    }
  }
}
''';

  void test_labeled_continue_in_nested_if_scores_four_clean() =>
      assertAtMost(4, _labeledContinueInNestedIfScoresFour);

  void test_labeled_continue_in_nested_if_scores_four_fires() =>
      assertAtLeast(4, _labeledContinueInNestedIfScoresFour, 'labeledContinue');

  // The unlabeled twin: same loop and nesting, plain continue earns
  // nothing, so the score drops to 3.
  static const _unlabeledContinueInNestedIfScoresThree = '''
void unlabeledContinue(bool a, bool b) {
  while (a) {
    if (b) {
      continue;
    }
  }
}
''';

  void test_unlabeled_continue_in_nested_if_scores_three_clean() =>
      assertAtMost(3, _unlabeledContinueInNestedIfScoresThree);

  void test_unlabeled_continue_in_nested_if_scores_three_fires() =>
      assertAtLeast(
        3,
        _unlabeledContinueInNestedIfScoresThree,
        'unlabeledContinue',
      );

  // ---------------------------------------------------------------------
  // Recursion.
  // ---------------------------------------------------------------------

  // Two ifs (+2) plus a single recursion increment (+1), counted once no
  // matter how the recursive call is embedded.
  static const _recursionCountedOnceOverTwoIfs = '''
int recursion(int n, bool a) {
  if (n <= 1) return 1;
  if (a) {}
  return n * recursion(n - 1, a);
}
''';

  void test_recursion_counted_once_over_two_ifs_clean() =>
      assertAtMost(3, _recursionCountedOnceOverTwoIfs);

  void test_recursion_counted_once_over_two_ifs_fires() =>
      assertAtLeast(3, _recursionCountedOnceOverTwoIfs, 'recursion');

  void test_recursion_in_standalone_closure_clean() async {
    // FINDING: two fixture adjustments pin the implementation's real
    // behavior. (1) The unannotated `final cb = <self-referencing closure>`
    // form does not compile: the analyzer reports top_level_cycle because
    // `cb`'s type depends on itself, so `cb` is declared with the explicit
    // type `void Function(int, bool)`. (2) Recursion inside a STANDALONE
    // closure earns NO increment — the scorer has no declared element to
    // compare the self-reference against — so the closure carries a second
    // filler if: the two ifs score exactly 2 and the recursive call
    // contributes nothing. The lint is reported at the closure expression
    // itself.
    final closure = '''(int n, bool a) {
  if (n <= 0) return;
  if (a) {}
  cb(n - 1, a);
}''';
    await assertAtMost(2, 'void Function(int, bool) cb = $closure;\n');
  }

  void test_recursion_in_standalone_closure_fires() async {
    // FINDING: two fixture adjustments pin the implementation's real
    // behavior. (1) The unannotated `final cb = <self-referencing closure>`
    // form does not compile: the analyzer reports top_level_cycle because
    // `cb`'s type depends on itself, so `cb` is declared with the explicit
    // type `void Function(int, bool)`. (2) Recursion inside a STANDALONE
    // closure earns NO increment — the scorer has no declared element to
    // compare the self-reference against — so the closure carries a second
    // filler if: the two ifs score exactly 2 and the recursive call
    // contributes nothing. The lint is reported at the closure expression
    // itself.
    final closure = '''(int n, bool a) {
  if (n <= 0) return;
  if (a) {}
  cb(n - 1, a);
}''';
    await assertAtLeast(
      2,
      'void Function(int, bool) cb = $closure;\n',
      closure,
    );
  }

  // ---------------------------------------------------------------------
  // Scoping: closures, nested named functions, methods, constructors.
  // ---------------------------------------------------------------------

  // FINDING: T8-B1 semantics fix — a folded closure body now sits one
  // level deeper, so this fixture measures 3 (the if at closure depth 1
  // earns +2 and the `&&` run +1), not the 2 the old depth-0 semantics
  // produced. Re-adjudicated in place; stem kept verbatim.
  static const _closureFoldsIntoEnclosingFunction = '''
void closureFolds(bool a) {
  [true].forEach((x) {
    if (a && x) {}
  });
}
''';

  void test_closure_folds_into_enclosing_function_clean() =>
      assertAtMost(3, _closureFoldsIntoEnclosingFunction);

  void test_closure_folds_into_enclosing_function_fires() =>
      assertAtLeast(3, _closureFoldsIntoEnclosingFunction, 'closureFolds');

  void test_nested_named_functions_are_measured_independently() async {
    // Both directions in one fixture: the outer function scores 3 (> 2)
    // and fires; the nested named function scores 1 (<= 2) and stays
    // quiet — neither function's ifs count toward the other.
    useLimit(2);
    await assertFires('''
void outerFn() {
  var a = true;
  void innerFn() {
    if (a) {}
  }
  innerFn();
  if (a) {}
  if (a) {}
  if (a) {}
}
''', 'outerFn');
  }

  void test_methods_and_constructors_two_lints_at_limit_two() async {
    // rho() (unnamed constructor) scores 3, sigma scores 2, so the members
    // are measured independently: at limit 2 only rho fires (3 > 2) and
    // sigma stays quiet (2 <= 2). The unnamed constructor reports at its
    // name — which is the class name — so search for 'rho()' to avoid
    // matching 'class rho' at offset 6.
    useLimit(2);
    final body = '''
class rho {
  rho() {
    var a = true;
    if (a) {}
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
    await assertDiagnostics(body, [lint(body.indexOf('rho()'), 'rho'.length)]);
  }

  void test_methods_and_constructors_two_lints_at_limit_one() async {
    // At limit 1 both members fire: rho scores 3 > 1 and sigma scores 2 >
    // 1. The unnamed constructor reports at its name — which is the class
    // name — so search for 'rho()' to avoid matching 'class rho'.
    useLimit(1);
    final body = '''
class rho {
  rho() {
    var a = true;
    if (a) {}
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
    await assertDiagnostics(body, [
      lint(body.indexOf('rho()'), 'rho'.length),
      lint(body.indexOf('sigma'), 'sigma'.length),
    ]);
  }

  static const _namedConstructorReportsAtFullName = '''
class alpha {
  alpha.named() {
    var a = true;
    if (a) {}
    if (a) {}
  }
}
''';

  void test_named_constructor_reports_at_full_name_clean() =>
      assertAtMost(2, _namedConstructorReportsAtFullName);

  void test_named_constructor_reports_at_full_name_fires() =>
      assertAtLeast(2, _namedConstructorReportsAtFullName, 'alpha.named');

  void test_standalone_closure_measured_on_itself_clean() async {
    final closure = '''(bool c) {
  if (c) {}
  if (c) {}
}''';
    // Two top-level ifs inside the closure: score 2, reported at the
    // closure expression itself.
    await assertAtMost(2, 'final decide = $closure;\n');
  }

  void test_standalone_closure_measured_on_itself_fires() async {
    final closure = '''(bool c) {
  if (c) {}
  if (c) {}
}''';
    // Two top-level ifs inside the closure: score 2, reported at the
    // closure expression itself.
    await assertAtLeast(2, 'final decide = $closure;\n', closure);
  }

  void
  test_closure_in_named_function_reports_on_declaration_only_clean() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so each if earns +2 and this fixture measures 4 (two
    // ifs at closure depth 1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await assertAtMost(4, '''
void hostFn() {
  final f = (bool c) {
    if (c) {}
    if (c) {}
  };
  f(true);
}
''');
  }

  void
  test_closure_in_named_function_reports_on_declaration_only_fires() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so each if earns +2 and this fixture measures 4 (two
    // ifs at closure depth 1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await assertAtLeast(4, '''
void hostFn() {
  final f = (bool c) {
    if (c) {}
    if (c) {}
  };
  f(true);
}
''', 'hostFn');
  }
}
