// Differential test suite pinning the EXISTING behavior of the
// cyclomatic-complexity gate. Each case group pins a boundary pair as TWO
// test methods: the _clean method asserts the fixture is clean at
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
import 'package:pqt_dart/src/rules/cyclomatic_complexity_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCyclomaticTest);
  });
}

/// Builds a config that sets only the cyclomatic limit.
PqtConfig cyclomaticConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  cyclomatic_complexity:
    limit: $limit
''');

@reflectiveTest
class DifferentialCyclomaticTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = CyclomaticComplexityRule();
    super.setUp();
  }

  /// Registers the cyclomatic rule at [limit] and asserts that [source]
  /// produces no diagnostics.
  ///
  /// Called from exactly one test method per boundary pair: every test
  /// method gets a fresh instance, a fresh in-memory filesystem, and a fresh
  /// analysis driver, so this single assertion always resolves [source] with
  /// the rule registered here. Within one method the driver caches resolution
  /// by path, which is why each pair is split across two methods.
  Future<void> _assertCleanAtLimit(String source, int limit) async {
    rule = CyclomaticComplexityRule(cyclomaticConfigWithLimit(limit));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertNoDiagnostics(source);
  }

  /// Registers the cyclomatic rule at [limit] minus one and asserts the lint
  /// fires on the [name] token of the single function in [source].
  ///
  /// Mirrors [_assertCleanAtLimit]: the fires side lives in its own test
  /// method so the per-method, path-keyed resolution cache cannot serve the
  /// clean side's result.
  Future<void> _assertFiresAtLimit(
    String source,
    String name,
    int limit,
  ) async {
    rule = CyclomaticComplexityRule(cyclomaticConfigWithLimit(limit - 1));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertDiagnostics(source, [lint(source.indexOf(name), name.length)]);
  }

  void test_if_is_two_clean() async {
    await _assertCleanAtLimit('''
int f(int x) {
  if (x > 0) {
    return 1;
  }
  return 0;
}
''', 2);
  }

  void test_if_is_two_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int x) {
  if (x > 0) {
    return 1;
  }
  return 0;
}
''',
      'f',
      2,
    );
  }

  void test_elseIfChain_isThree_clean() async {
    await _assertCleanAtLimit('''
int f(int x) {
  if (x > 0) {
    return 1;
  } else if (x > 1) {
    return 2;
  }
  return 0;
}
''', 3);
  }

  void test_elseIfChain_isThree_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int x) {
  if (x > 0) {
    return 1;
  } else if (x > 1) {
    return 2;
  }
  return 0;
}
''',
      'f',
      3,
    );
  }

  void test_plainElse_isZeroOverIfBaseline_clean() async {
    // The embedded `if` would fire at limit 1, so a miscounted else (+1) is
    // detected: expected stays 2, twin limits 2/1.
    await _assertCleanAtLimit('''
int f(int x) {
  if (x > 0) {
    return 1;
  } else {
    return 2;
  }
}
''', 2);
  }

  void test_plainElse_isZeroOverIfBaseline_fires() async {
    // The embedded `if` would fire at limit 1, so a miscounted else (+1) is
    // detected: expected stays 2, twin limits 2/1.
    await _assertFiresAtLimit(
      '''
int f(int x) {
  if (x > 0) {
    return 1;
  } else {
    return 2;
  }
}
''',
      'f',
      2,
    );
  }

  void test_forLoop_isTwo_clean() async {
    await _assertCleanAtLimit('''
int f(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += i;
  }
  return sum;
}
''', 2);
  }

  void test_forLoop_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += i;
  }
  return sum;
}
''',
      'f',
      2,
    );
  }

  void test_whileLoop_isTwo_clean() async {
    await _assertCleanAtLimit('''
int f(int n) {
  var sum = 0;
  while (n > 0) {
    sum += n;
    n--;
  }
  return sum;
}
''', 2);
  }

  void test_whileLoop_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int n) {
  var sum = 0;
  while (n > 0) {
    sum += n;
    n--;
  }
  return sum;
}
''',
      'f',
      2,
    );
  }

  void test_doLoop_isTwo_clean() async {
    await _assertCleanAtLimit('''
int f(int n) {
  var sum = 0;
  do {
    sum += n;
  } while (n > 0);
  return sum;
}
''', 2);
  }

  void test_doLoop_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int n) {
  var sum = 0;
  do {
    sum += n;
  } while (n > 0);
  return sum;
}
''',
      'f',
      2,
    );
  }

  void test_switchTwoCasesPlusDefault_isThree_clean() async {
    // Two case members count +1 each; default counts +0. Baseline 1 + 2 = 3.
    await _assertCleanAtLimit('''
int f(int x) {
  switch (x) {
    case 1:
      return 10;
    case 2:
      return 20;
    default:
      return 0;
  }
}
''', 3);
  }

  void test_switchTwoCasesPlusDefault_isThree_fires() async {
    // Two case members count +1 each; default counts +0. Baseline 1 + 2 = 3.
    await _assertFiresAtLimit(
      '''
int f(int x) {
  switch (x) {
    case 1:
      return 10;
    case 2:
      return 20;
    default:
      return 0;
  }
}
''',
      'f',
      3,
    );
  }

  void test_switchDefaultOnly_isZero_clean() async {
    // Default-only switch adds +0, so the score comes solely from the
    // embedded `if` (which would fire at limit 1 if default miscounted +1).
    await _assertCleanAtLimit('''
int f(int x) {
  switch (x) {
    default:
      if (x > 0) {
        return 1;
      }
  }
  return 0;
}
''', 2);
  }

  void test_switchDefaultOnly_isZero_fires() async {
    // Default-only switch adds +0, so the score comes solely from the
    // embedded `if` (which would fire at limit 1 if default miscounted +1).
    await _assertFiresAtLimit(
      '''
int f(int x) {
  switch (x) {
    default:
      if (x > 0) {
        return 1;
      }
  }
  return 0;
}
''',
      'f',
      2,
    );
  }

  void test_switchExpressionNonWildcardArms_eachCount_clean() async {
    await _assertCleanAtLimit('''
int f(int x) => switch (x) {
  1 => 10,
  2 => 20,
  _ => 0,
};
''', 3);
  }

  void test_switchExpressionNonWildcardArms_eachCount_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int x) => switch (x) {
  1 => 10,
  2 => 20,
  _ => 0,
};
''',
      'f',
      3,
    );
  }

  void test_tryCatch_onlyCatchCounts_clean() async {
    // try +0, catch +1: baseline 1 + 1 = 2.
    await _assertCleanAtLimit('''
int f() {
  try {
    return 1;
  } catch (e) {
    return 0;
  }
}
''', 2);
  }

  void test_tryCatch_onlyCatchCounts_fires() async {
    // try +0, catch +1: baseline 1 + 1 = 2.
    await _assertFiresAtLimit(
      '''
int f() {
  try {
    return 1;
  } catch (e) {
    return 0;
  }
}
''',
      'f',
      2,
    );
  }

  void test_finally_isZero_clean() async {
    // finally +0; embedded `if` keeps the twin pair honest at limits 2/1.
    await _assertCleanAtLimit('''
int f() {
  try {
    return 1;
  } finally {
    if (1 == 1) {
      print('always');
    }
  }
}
''', 2);
  }

  void test_finally_isZero_fires() async {
    // finally +0; embedded `if` keeps the twin pair honest at limits 2/1.
    await _assertFiresAtLimit(
      '''
int f() {
  try {
    return 1;
  } finally {
    if (1 == 1) {
      print('always');
    }
  }
}
''',
      'f',
      2,
    );
  }

  void test_ternary_isTwo_clean() async {
    await _assertCleanAtLimit('''
int f(int x) => x > 0 ? 1 : 0;
''', 2);
  }

  void test_ternary_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int x) => x > 0 ? 1 : 0;
''',
      'f',
      2,
    );
  }

  void test_andRun_isTwo_clean() async {
    // FINDING: the previous comment claimed a run of identical binary
    // operators counts once per run; the rule counts each `&&` +1
    // individually (no run folding). Baseline 1 + 2 = 3. Name kept.
    await _assertCleanAtLimit('''
void f(int x, int y) {
  print(x > 0 && y > 0 && x < 10);
}
''', 3);
  }

  void test_andRun_isTwo_fires() async {
    // FINDING: the previous comment claimed a run of identical binary
    // operators counts once per run; the rule counts each `&&` +1
    // individually (no run folding). Baseline 1 + 2 = 3. Name kept.
    await _assertFiresAtLimit(
      '''
void f(int x, int y) {
  print(x > 0 && y > 0 && x < 10);
}
''',
      'f',
      3,
    );
  }

  void test_orRun_isTwo_clean() async {
    // FINDING: as test_andRun_isTwo, each `||` counts +1 individually (no
    // run folding). Baseline 1 + 2 = 3. Name kept.
    await _assertCleanAtLimit('''
void f(int x, int y) {
  print(x > 0 || y > 0 || x < 10);
}
''', 3);
  }

  void test_orRun_isTwo_fires() async {
    // FINDING: as test_andRun_isTwo, each `||` counts +1 individually (no
    // run folding). Baseline 1 + 2 = 3. Name kept.
    await _assertFiresAtLimit(
      '''
void f(int x, int y) {
  print(x > 0 || y > 0 || x < 10);
}
''',
      'f',
      3,
    );
  }

  void test_nullCoalescing_isTwo_clean() async {
    await _assertCleanAtLimit('''
int f(int? x) => x ?? 0;
''', 2);
  }

  void test_nullCoalescing_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
int f(int? x) => x ?? 0;
''',
      'f',
      2,
    );
  }

  void test_nullCoalescingAssignment_isZero_clean() async {
    // ??= adds +0; embedded `if` keeps the pair honest at limits 2/1. No
    // `!` on `x`: promotion after ??= makes the analyzer's own
    // unnecessary_non_null_assertion lint fire on it.
    await _assertCleanAtLimit('''
int f(int? x) {
  x ??= 0;
  if (x > 0) {
    return 1;
  }
  return 0;
}
''', 2);
  }

  void test_nullCoalescingAssignment_isZero_fires() async {
    // ??= adds +0; embedded `if` keeps the pair honest at limits 2/1. No
    // `!` on `x`: promotion after ??= makes the analyzer's own
    // unnecessary_non_null_assertion lint fire on it.
    await _assertFiresAtLimit(
      '''
int f(int? x) {
  x ??= 0;
  if (x > 0) {
    return 1;
  }
  return 0;
}
''',
      'f',
      2,
    );
  }

  void test_labeledBreak_isThree_clean() async {
    // FINDING: a labeled `break` counts +1 (main commit 2770b73, "count
    // labeled breaks and collection elements"). Baseline 1 + outer for +
    // inner for + if + labeled break = 5. Name kept for stability.
    await _assertCleanAtLimit('''
int f(int n) {
  var sum = 0;
  outer:
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (j > 2) {
        break outer;
      }
      sum += i;
    }
  }
  return sum;
}
''', 5);
  }

  void test_labeledBreak_isThree_fires() async {
    // FINDING: a labeled `break` counts +1 (main commit 2770b73, "count
    // labeled breaks and collection elements"). Baseline 1 + outer for +
    // inner for + if + labeled break = 5. Name kept for stability.
    await _assertFiresAtLimit(
      '''
int f(int n) {
  var sum = 0;
  outer:
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (j > 2) {
        break outer;
      }
      sum += i;
    }
  }
  return sum;
}
''',
      'f',
      5,
    );
  }

  void test_labeledContinue_isThree_clean() async {
    // FINDING: a labeled `continue` counts +1 (as labeled breaks, commit
    // 2770b73). Baseline 1 + for + if + labeled continue = 4. Name kept.
    await _assertCleanAtLimit('''
int f(int n) {
  var sum = 0;
  outer:
  for (var i = 0; i < n; i++) {
    if (i % 2 == 0) {
      continue outer;
    }
    sum += i;
  }
  return sum;
}
''', 4);
  }

  void test_labeledContinue_isThree_fires() async {
    // FINDING: a labeled `continue` counts +1 (as labeled breaks, commit
    // 2770b73). Baseline 1 + for + if + labeled continue = 4. Name kept.
    await _assertFiresAtLimit(
      '''
int f(int n) {
  var sum = 0;
  outer:
  for (var i = 0; i < n; i++) {
    if (i % 2 == 0) {
      continue outer;
    }
    sum += i;
  }
  return sum;
}
''',
      'f',
      4,
    );
  }

  void test_ifElement_isTwo_clean() async {
    await _assertCleanAtLimit('''
List<int> f(int x) => [if (x > 0) 1, 0];
''', 2);
  }

  void test_ifElement_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
List<int> f(int x) => [if (x > 0) 1, 0];
''',
      'f',
      2,
    );
  }

  void test_forElement_isTwo_clean() async {
    await _assertCleanAtLimit('''
List<int> f(int n) => [for (var i = 0; i < n; i++) i];
''', 2);
  }

  void test_forElement_isTwo_fires() async {
    await _assertFiresAtLimit(
      '''
List<int> f(int n) => [for (var i = 0; i < n; i++) i];
''',
      'f',
      2,
    );
  }
}
