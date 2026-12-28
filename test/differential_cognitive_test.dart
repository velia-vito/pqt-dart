// Differential test suite pinning the EXISTING behavior of the
// cognitive-complexity gate. Each boundary pair is pinned as TWO test
// methods: the _clean method asserts the fixture is clean at
// limit == expected; the _fires method asserts the lint fires on the
// function-name token at limit == expected - 1. One assertion per METHOD is
// load-bearing: within one test method the analyzer driver caches resolution
// by PATH (content never participates in invalidation), so a second assert
// in the same method re-serves the first's result. Each test method gets a
// fresh instance, a fresh in-memory filesystem, and a fresh driver (empty
// path-keyed cache), so a lone assertion always resolves with that method's
// registered rule + config. Spec mismatches are recorded as FINDINGS, not
// fixes.
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/cognitive_complexity_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCognitiveTest);
  });
}

/// Builds a config that sets only the cognitive limit.
PqtConfig cognitiveConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  cognitive:
    limit: $limit
''');

@reflectiveTest
class DifferentialCognitiveTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = CognitiveComplexityRule();
    super.setUp();
  }

  /// Registers the cognitive rule at [limit] and asserts that [source]
  /// produces no diagnostics.
  ///
  /// Called from exactly one test method per boundary pair: every test
  /// method gets a fresh instance, a fresh in-memory filesystem, and a fresh
  /// analysis driver, so this single assertion always resolves [source] with
  /// the rule registered here. Within one method the driver caches resolution
  /// by path, which is why each pair is split across two methods.
  Future<void> _assertCleanAtLimit(String source, int limit) async {
    rule = CognitiveComplexityRule(cognitiveConfigWithLimit(limit));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertNoDiagnostics(source);
  }

  /// Registers the cognitive rule at [limit] minus one and asserts the lint
  /// fires on the [name] span of [source].
  ///
  /// [name] is the function-name token for ordinary pairs, the full
  /// `Class.member` name for constructors, and the closure-expression text
  /// for standalone-closure fixtures (the lint is reported at the whole
  /// expression there). Mirrors [_assertCleanAtLimit]: the fires side lives
  /// in its own test method so the per-method, path-keyed resolution cache
  /// cannot serve the clean side's result.
  Future<void> _assertFiresAtLimit(
    String source,
    String name,
    int limit,
  ) async {
    rule = CognitiveComplexityRule(cognitiveConfigWithLimit(limit - 1));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertDiagnostics(source, [lint(source.indexOf(name), name.length)]);
  }

  // ---------------------------------------------------------------------
  // Default limit (15), pure defaults: CognitiveComplexityRule() with a
  // null config resolves to PqtConfig.defaults().
  // ---------------------------------------------------------------------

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
    final source =
        '''
void delta() {
  var a = true;
$ifs
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('delta'), 'delta'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Nesting depth: the inner construct earns +1 flat plus +1 depth.
  // ---------------------------------------------------------------------

  void test_nested_ifs_score_three_clean() async {
    await _assertCleanAtLimit('''
void nestedIfs(bool a, bool b) {
  if (a) {
    if (b) {}
  }
}
''', 3);
  }

  void test_nested_ifs_score_three_fires() async {
    await _assertFiresAtLimit(
      '''
void nestedIfs(bool a, bool b) {
  if (a) {
    if (b) {}
  }
}
''',
      'nestedIfs',
      3,
    );
  }

  void test_if_in_loop_scores_three_clean() async {
    await _assertCleanAtLimit('''
void ifInLoop(bool a) {
  for (var i = 0; i < 3; i++) {
    if (a) {}
  }
}
''', 3);
  }

  void test_if_in_loop_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void ifInLoop(bool a) {
  for (var i = 0; i < 3; i++) {
    if (a) {}
  }
}
''',
      'ifInLoop',
      3,
    );
  }

  void test_loop_in_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
void loopInIf(bool a) {
  if (a) {
    for (var i = 0; i < 3; i++) {}
  }
}
''', 3);
  }

  void test_loop_in_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void loopInIf(bool a) {
  if (a) {
    for (var i = 0; i < 3; i++) {}
  }
}
''',
      'loopInIf',
      3,
    );
  }

  void test_switch_in_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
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
''', 3);
  }

  void test_switch_in_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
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
''',
      'switchInIf',
      3,
    );
  }

  void test_catch_in_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
void catchInIf(bool a) {
  if (a) {
    try {} catch (e) {}
  }
}
''', 3);
  }

  void test_catch_in_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void catchInIf(bool a) {
  if (a) {
    try {} catch (e) {}
  }
}
''',
      'catchInIf',
      3,
    );
  }

  void test_ternary_in_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
int ternaryInIf(bool a, bool b) {
  if (a) return b ? 1 : 2;
  return 0;
}
''', 3);
  }

  void test_ternary_in_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
int ternaryInIf(bool a, bool b) {
  if (a) return b ? 1 : 2;
  return 0;
}
''',
      'ternaryInIf',
      3,
    );
  }

  // ---------------------------------------------------------------------
  // Else chains.
  // ---------------------------------------------------------------------

  void test_else_if_is_plus_one_flat_clean() async {
    await _assertCleanAtLimit('''
void elseIf(int a, int b) {
  if (a == b) {} else if (a == 1) {}
}
''', 2);
  }

  void test_else_if_is_plus_one_flat_fires() async {
    await _assertFiresAtLimit(
      '''
void elseIf(int a, int b) {
  if (a == b) {} else if (a == 1) {}
}
''',
      'elseIf',
      2,
    );
  }

  void test_plain_else_earns_zero_over_two_if_baseline_clean() async {
    // Two top-level ifs (+2) with a plain else hanging off the first: the
    // else body earns nothing, so the fixture scores exactly 2.
    await _assertCleanAtLimit('''
void plainElse(int a, int b) {
  if (a == b) {} else {}
  if (a == 1) {}
}
''', 2);
  }

  void test_plain_else_earns_zero_over_two_if_baseline_fires() async {
    // Two top-level ifs (+2) with a plain else hanging off the first: the
    // else body earns nothing, so the fixture scores exactly 2.
    await _assertFiresAtLimit(
      '''
void plainElse(int a, int b) {
  if (a == b) {} else {}
  if (a == 1) {}
}
''',
      'plainElse',
      2,
    );
  }

  void test_else_if_else_if_chain_scores_three_clean() async {
    await _assertCleanAtLimit('''
void elseChain(int a, int b) {
  if (a == b) {} else if (a == 1) {} else if (a == 2) {}
}
''', 3);
  }

  void test_else_if_else_if_chain_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void elseChain(int a, int b) {
  if (a == b) {} else if (a == 1) {} else if (a == 2) {}
}
''',
      'elseChain',
      3,
    );
  }

  // ---------------------------------------------------------------------
  // Loops.
  // ---------------------------------------------------------------------

  void test_for_and_if_at_same_depth_score_two_clean() async {
    // Sibling statements: each earns +1 flat with no nesting penalty.
    await _assertCleanAtLimit('''
void forAndIf(bool a) {
  for (var i = 0; i < 3; i++) {}
  if (a) {}
}
''', 2);
  }

  void test_for_and_if_at_same_depth_score_two_fires() async {
    // Sibling statements: each earns +1 flat with no nesting penalty.
    await _assertFiresAtLimit(
      '''
void forAndIf(bool a) {
  for (var i = 0; i < 3; i++) {}
  if (a) {}
}
''',
      'forAndIf',
      2,
    );
  }

  void test_nested_for_scores_three_clean() async {
    await _assertCleanAtLimit('''
void nestedFor() {
  for (var i = 0; i < 3; i++) {
    for (var j = 0; j < 3; j++) {}
  }
}
''', 3);
  }

  void test_nested_for_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void nestedFor() {
  for (var i = 0; i < 3; i++) {
    for (var j = 0; j < 3; j++) {}
  }
}
''',
      'nestedFor',
      3,
    );
  }

  void test_while_plus_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
void whilePlusIf(bool a) {
  while (a) {
    if (a) {}
  }
}
''', 3);
  }

  void test_while_plus_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void whilePlusIf(bool a) {
  while (a) {
    if (a) {}
  }
}
''',
      'whilePlusIf',
      3,
    );
  }

  void test_do_in_for_scores_three_clean() async {
    // FINDING (fixture): an unconditional `break` in the do body makes the
    // analyzer's own dead_code diagnostic fire on the `while (a)` condition,
    // so the body prints the loop counter instead. The do-while still scores
    // +1 flat +1 depth = 2 inside the for (+1): total 3.
    await _assertCleanAtLimit('''
void doInFor(bool a) {
  for (var i = 0; i < 3; i++) {
    do {
      print(i);
    } while (a);
  }
}
''', 3);
  }

  void test_do_in_for_scores_three_fires() async {
    // FINDING (fixture): an unconditional `break` in the do body makes the
    // analyzer's own dead_code diagnostic fire on the `while (a)` condition,
    // so the body prints the loop counter instead. The do-while still scores
    // +1 flat +1 depth = 2 inside the for (+1): total 3.
    await _assertFiresAtLimit(
      '''
void doInFor(bool a) {
  for (var i = 0; i < 3; i++) {
    do {
      print(i);
    } while (a);
  }
}
''',
      'doInFor',
      3,
    );
  }

  // ---------------------------------------------------------------------
  // Switch.
  // ---------------------------------------------------------------------

  void test_switch_and_if_at_same_depth_score_two_clean() async {
    await _assertCleanAtLimit('''
void switchAndIf(int x, bool a) {
  switch (x) {
    case 1:
      break;
    default:
      break;
  }
  if (a) {}
}
''', 2);
  }

  void test_switch_and_if_at_same_depth_score_two_fires() async {
    await _assertFiresAtLimit(
      '''
void switchAndIf(int x, bool a) {
  switch (x) {
    case 1:
      break;
    default:
      break;
  }
  if (a) {}
}
''',
      'switchAndIf',
      2,
    );
  }

  void test_case_with_nested_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
void caseWithNestedIf(int x, bool a) {
  switch (x) {
    case 1:
      if (a) {}
      break;
    default:
      break;
  }
}
''', 3);
  }

  void test_case_with_nested_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void caseWithNestedIf(int x, bool a) {
  switch (x) {
    case 1:
      if (a) {}
      break;
    default:
      break;
  }
}
''',
      'caseWithNestedIf',
      3,
    );
  }

  void test_switch_expression_with_ternary_in_case_scores_three_clean() async {
    await _assertCleanAtLimit('''
int switchExpr(int x, bool b) {
  return switch (x) {
    1 => b ? 1 : 2,
    _ => 0,
  };
}
''', 3);
  }

  void test_switch_expression_with_ternary_in_case_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
int switchExpr(int x, bool b) {
  return switch (x) {
    1 => b ? 1 : 2,
    _ => 0,
  };
}
''',
      'switchExpr',
      3,
    );
  }

  void test_case_count_is_irrelevant_clean() async {
    // Two switches (+1 each) with wildly different case counts: the score
    // depends on the number of switches, never on the number of cases.
    await _assertCleanAtLimit('''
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
''', 2);
  }

  void test_case_count_is_irrelevant_fires() async {
    // Two switches (+1 each) with wildly different case counts: the score
    // depends on the number of switches, never on the number of cases.
    await _assertFiresAtLimit(
      '''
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
''',
      'caseCount',
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Try / catch / finally.
  // ---------------------------------------------------------------------

  void test_catch_with_nested_if_scores_three_clean() async {
    await _assertCleanAtLimit('''
void catchWithIf(bool a) {
  try {} catch (e) {
    if (a) {}
  }
}
''', 3);
  }

  void test_catch_with_nested_if_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
void catchWithIf(bool a) {
  try {} catch (e) {
    if (a) {}
  }
}
''',
      'catchWithIf',
      3,
    );
  }

  void test_finally_earns_zero_over_two_ifs_clean() async {
    await _assertCleanAtLimit('''
void finallyZero(bool a) {
  try {
    if (a) {}
  } finally {
    if (a) {}
  }
}
''', 2);
  }

  void test_finally_earns_zero_over_two_ifs_fires() async {
    await _assertFiresAtLimit(
      '''
void finallyZero(bool a) {
  try {
    if (a) {}
  } finally {
    if (a) {}
  }
}
''',
      'finallyZero',
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Ternary and logical operators.
  // ---------------------------------------------------------------------

  void test_ternary_plus_if_score_two_clean() async {
    await _assertCleanAtLimit('''
int ternaryPlusIf(bool a, bool b) {
  var x = a ? 1 : 2;
  if (b) {}
  return x;
}
''', 2);
  }

  void test_ternary_plus_if_score_two_fires() async {
    await _assertFiresAtLimit(
      '''
int ternaryPlusIf(bool a, bool b) {
  var x = a ? 1 : 2;
  if (b) {}
  return x;
}
''',
      'ternaryPlusIf',
      2,
    );
  }

  void test_nested_ternary_scores_three_clean() async {
    await _assertCleanAtLimit('''
int nestedTernary(bool a, bool b) {
  return a ? (b ? 1 : 2) : 3;
}
''', 3);
  }

  void test_nested_ternary_scores_three_fires() async {
    await _assertFiresAtLimit(
      '''
int nestedTernary(bool a, bool b) {
  return a ? (b ? 1 : 2) : 3;
}
''',
      'nestedTernary',
      3,
    );
  }

  void test_and_run_once_plus_filler_clean() async {
    // One maximal && run (+1) no matter how long the chain, plus one
    // filler if (+1).
    await _assertCleanAtLimit('''
bool andRun(bool a, bool b, bool c) {
  var r = a && b && c && true;
  if (r) {}
  return r;
}
''', 2);
  }

  void test_and_run_once_plus_filler_fires() async {
    // One maximal && run (+1) no matter how long the chain, plus one
    // filler if (+1).
    await _assertFiresAtLimit(
      '''
bool andRun(bool a, bool b, bool c) {
  var r = a && b && c && true;
  if (r) {}
  return r;
}
''',
      'andRun',
      2,
    );
  }

  void test_and_or_two_runs_plus_filler_clean() async {
    // One && run and one || run (+2), plus one filler if (+1).
    await _assertCleanAtLimit('''
bool andOrRun(bool a, bool b, bool c) {
  var r = a && b || c;
  if (r) {}
  return r;
}
''', 3);
  }

  void test_and_or_two_runs_plus_filler_fires() async {
    // One && run and one || run (+2), plus one filler if (+1).
    await _assertFiresAtLimit(
      '''
bool andOrRun(bool a, bool b, bool c) {
  var r = a && b || c;
  if (r) {}
  return r;
}
''',
      'andOrRun',
      3,
    );
  }

  // FINDING: `??` and `??=` earn NO cognitive increment here, while the
  // cyclomatic gate counts them. Both fixtures below carry exactly two
  // filler ifs so their real score is 2; the operators contribute nothing.
  void test_null_coalescing_is_zero_clean() async {
    await _assertCleanAtLimit('''
int nullCoalescing(int? x) {
  var y = x ?? 1;
  if (y > 0) {}
  if (y > 1) {}
  return y;
}
''', 2);
  }

  void test_null_coalescing_is_zero_fires() async {
    // FINDING: `??` and `??=` earn NO cognitive increment here, while the
    // cyclomatic gate counts them. Both fixtures below carry exactly two
    // filler ifs so their real score is 2; the operators contribute nothing.
    await _assertFiresAtLimit(
      '''
int nullCoalescing(int? x) {
  var y = x ?? 1;
  if (y > 0) {}
  if (y > 1) {}
  return y;
}
''',
      'nullCoalescing',
      2,
    );
  }

  void test_null_aware_assign_is_zero_clean() async {
    // FINDING: `??` and `??=` earn NO cognitive increment here, while the
    // cyclomatic gate counts them. Both fixtures (null_coalescing above and
    // this one) carry exactly two filler ifs so their real score is 2; the
    // operators contribute nothing. Fixture note: after `y ??= 1` the
    // analyzer promotes `y` to non-null, so `y == null` / `y ?? 0` drew
    // unnecessary_null_comparison, dead_code and dead_null_aware_expression;
    // the nullable comparisons and the `??` therefore sit on the still-
    // nullable parameter `x`.
    await _assertCleanAtLimit('''
int nullAwareAssign(int? x) {
  int? y = x;
  y ??= 1;
  if (y == 1) {}
  if (x == null) {}
  return x ?? 0;
}
''', 2);
  }

  void test_null_aware_assign_is_zero_fires() async {
    // FINDING: `??` and `??=` earn NO cognitive increment here, while the
    // cyclomatic gate counts them. Both fixtures (null_coalescing above and
    // this one) carry exactly two filler ifs so their real score is 2; the
    // operators contribute nothing. Fixture note: after `y ??= 1` the
    // analyzer promotes `y` to non-null, so `y == null` / `y ?? 0` drew
    // unnecessary_null_comparison, dead_code and dead_null_aware_expression;
    // the nullable comparisons and the `??` therefore sit on the still-
    // nullable parameter `x`.
    await _assertFiresAtLimit(
      '''
int nullAwareAssign(int? x) {
  int? y = x;
  y ??= 1;
  if (y == 1) {}
  if (x == null) {}
  return x ?? 0;
}
''',
      'nullAwareAssign',
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Labeled jumps.
  // ---------------------------------------------------------------------

  void test_labeled_break_in_while_scores_two_clean() async {
    // Loop +1, labeled break +1. A while loop is used because an
    // unconditional break in a for-loop would make the increment dead code.
    await _assertCleanAtLimit('''
void labeledBreak(bool c) {
  outer:
  while (c) {
    break outer;
  }
}
''', 2);
  }

  void test_labeled_break_in_while_scores_two_fires() async {
    // Loop +1, labeled break +1. A while loop is used because an
    // unconditional break in a for-loop would make the increment dead code.
    await _assertFiresAtLimit(
      '''
void labeledBreak(bool c) {
  outer:
  while (c) {
    break outer;
  }
}
''',
      'labeledBreak',
      2,
    );
  }

  void test_labeled_continue_in_nested_if_scores_four_clean() async {
    // Loop +1, nested if +2, labeled continue +1.
    await _assertCleanAtLimit('''
void labeledContinue(bool a, bool b) {
  outer:
  while (a) {
    if (b) {
      continue outer;
    }
  }
}
''', 4);
  }

  void test_labeled_continue_in_nested_if_scores_four_fires() async {
    // Loop +1, nested if +2, labeled continue +1.
    await _assertFiresAtLimit(
      '''
void labeledContinue(bool a, bool b) {
  outer:
  while (a) {
    if (b) {
      continue outer;
    }
  }
}
''',
      'labeledContinue',
      4,
    );
  }

  void test_unlabeled_continue_in_nested_if_scores_three_clean() async {
    // The unlabeled twin: same loop and nesting, plain continue earns
    // nothing, so the score drops to 3.
    await _assertCleanAtLimit('''
void unlabeledContinue(bool a, bool b) {
  while (a) {
    if (b) {
      continue;
    }
  }
}
''', 3);
  }

  void test_unlabeled_continue_in_nested_if_scores_three_fires() async {
    // The unlabeled twin: same loop and nesting, plain continue earns
    // nothing, so the score drops to 3.
    await _assertFiresAtLimit(
      '''
void unlabeledContinue(bool a, bool b) {
  while (a) {
    if (b) {
      continue;
    }
  }
}
''',
      'unlabeledContinue',
      3,
    );
  }

  // ---------------------------------------------------------------------
  // Recursion.
  // ---------------------------------------------------------------------

  void test_recursion_counted_once_over_two_ifs_clean() async {
    // Two ifs (+2) plus a single recursion increment (+1), counted once no
    // matter how the recursive call is embedded.
    await _assertCleanAtLimit('''
int recursion(int n, bool a) {
  if (n <= 1) return 1;
  if (a) {}
  return n * recursion(n - 1, a);
}
''', 3);
  }

  void test_recursion_counted_once_over_two_ifs_fires() async {
    // Two ifs (+2) plus a single recursion increment (+1), counted once no
    // matter how the recursive call is embedded.
    await _assertFiresAtLimit(
      '''
int recursion(int n, bool a) {
  if (n <= 1) return 1;
  if (a) {}
  return n * recursion(n - 1, a);
}
''',
      'recursion',
      3,
    );
  }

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
    await _assertCleanAtLimit('void Function(int, bool) cb = $closure;\n', 2);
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
    await _assertFiresAtLimit(
      'void Function(int, bool) cb = $closure;\n',
      closure,
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Scoping: closures, nested named functions, methods, constructors.
  // ---------------------------------------------------------------------

  void test_closure_folds_into_enclosing_function_clean() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so this fixture measures 3 (the if at closure depth 1
    // earns +2 and the `&&` run +1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await _assertCleanAtLimit('''
void closureFolds(bool a) {
  [true].forEach((x) {
    if (a && x) {}
  });
}
''', 3);
  }

  void test_closure_folds_into_enclosing_function_fires() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so this fixture measures 3 (the if at closure depth 1
    // earns +2 and the `&&` run +1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await _assertFiresAtLimit(
      '''
void closureFolds(bool a) {
  [true].forEach((x) {
    if (a && x) {}
  });
}
''',
      'closureFolds',
      3,
    );
  }

  void test_nested_named_functions_are_measured_independently() async {
    // Both directions in one fixture: the outer function scores 3 (> 2)
    // and fires; the nested named function scores 1 (<= 2) and stays
    // quiet — neither function's ifs count toward the other.
    rule = CognitiveComplexityRule(cognitiveConfigWithLimit(2));
    Registry.ruleRegistry.registerLintRule(rule);
    final source = '''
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
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('outerFn'), 'outerFn'.length),
    ]);
  }

  void test_methods_and_constructors_two_lints_at_limit_two() async {
    // rho() (unnamed constructor) scores 3, sigma scores 2, so the members
    // are measured independently: at limit 2 only rho fires (3 > 2) and
    // sigma stays quiet (2 <= 2). The unnamed constructor reports at its
    // name — which is the class name — so search for 'rho()' to avoid
    // matching 'class rho' at offset 6.
    rule = CognitiveComplexityRule(cognitiveConfigWithLimit(2));
    Registry.ruleRegistry.registerLintRule(rule);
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
    rule = CognitiveComplexityRule(cognitiveConfigWithLimit(1));
    Registry.ruleRegistry.registerLintRule(rule);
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

  void test_named_constructor_reports_at_full_name_clean() async {
    await _assertCleanAtLimit('''
class alpha {
  alpha.named() {
    var a = true;
    if (a) {}
    if (a) {}
  }
}
''', 2);
  }

  void test_named_constructor_reports_at_full_name_fires() async {
    await _assertFiresAtLimit(
      '''
class alpha {
  alpha.named() {
    var a = true;
    if (a) {}
    if (a) {}
  }
}
''',
      'alpha.named',
      2,
    );
  }

  void test_standalone_closure_measured_on_itself_clean() async {
    final closure = '''(bool c) {
  if (c) {}
  if (c) {}
}''';
    // Two top-level ifs inside the closure: score 2, reported at the
    // closure expression itself.
    await _assertCleanAtLimit('final decide = $closure;\n', 2);
  }

  void test_standalone_closure_measured_on_itself_fires() async {
    final closure = '''(bool c) {
  if (c) {}
  if (c) {}
}''';
    // Two top-level ifs inside the closure: score 2, reported at the
    // closure expression itself.
    await _assertFiresAtLimit('final decide = $closure;\n', closure, 2);
  }

  void
  test_closure_in_named_function_reports_on_declaration_only_clean() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so each if earns +2 and this fixture measures 4 (two
    // ifs at closure depth 1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await _assertCleanAtLimit('''
void hostFn() {
  final f = (bool c) {
    if (c) {}
    if (c) {}
  };
  f(true);
}
''', 4);
  }

  void
  test_closure_in_named_function_reports_on_declaration_only_fires() async {
    // FINDING: T8-B1 semantics fix — a folded closure body now sits one
    // level deeper, so each if earns +2 and this fixture measures 4 (two
    // ifs at closure depth 1), not the 2 the old depth-0 semantics
    // produced. Re-adjudicated in place; stem kept verbatim.
    await _assertFiresAtLimit(
      '''
void hostFn() {
  final f = (bool c) {
    if (c) {}
    if (c) {}
  };
  f(true);
}
''',
      'hostFn',
      4,
    );
  }
}
