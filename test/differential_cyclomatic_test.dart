import 'package:pqt_dart/src/rules/cyclomatic_complexity_rule.dart';

import 'rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialCyclomaticTest);
  });
}

@reflectiveTest
class DifferentialCyclomaticTest extends PqtRuleTest {
  DifferentialCyclomaticTest()
    : super('cyclomatic_complexity', CyclomaticComplexityRule.new);

  static const _ifIsTwo = '''
int f(int x) {
  if (x > 0) {
    return 1;
  }
  return 0;
}
''';

  void test_if_is_two_clean() => assertAtMost(2, _ifIsTwo);

  void test_if_is_two_fires() => assertAtLeast(2, _ifIsTwo, 'f');

  static const _elseIfChainIsThree = '''
int f(int x) {
  if (x > 0) {
    return 1;
  } else if (x > 1) {
    return 2;
  }
  return 0;
}
''';

  void test_elseIfChain_isThree_clean() => assertAtMost(3, _elseIfChainIsThree);

  void test_elseIfChain_isThree_fires() =>
      assertAtLeast(3, _elseIfChainIsThree, 'f');

  // The embedded `if` would fire at limit 1, so a miscounted else (+1) is
  // detected: expected stays 2, twin limits 2/1.
  static const _plainElseIsZeroOverIfBaseline = '''
int f(int x) {
  if (x > 0) {
    return 1;
  } else {
    return 2;
  }
}
''';

  void test_plainElse_isZeroOverIfBaseline_clean() =>
      assertAtMost(2, _plainElseIsZeroOverIfBaseline);

  void test_plainElse_isZeroOverIfBaseline_fires() =>
      assertAtLeast(2, _plainElseIsZeroOverIfBaseline, 'f');

  static const _forLoopIsTwo = '''
int f(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += i;
  }
  return sum;
}
''';

  void test_forLoop_isTwo_clean() => assertAtMost(2, _forLoopIsTwo);

  void test_forLoop_isTwo_fires() => assertAtLeast(2, _forLoopIsTwo, 'f');

  static const _whileLoopIsTwo = '''
int f(int n) {
  var sum = 0;
  while (n > 0) {
    sum += n;
    n--;
  }
  return sum;
}
''';

  void test_whileLoop_isTwo_clean() => assertAtMost(2, _whileLoopIsTwo);

  void test_whileLoop_isTwo_fires() => assertAtLeast(2, _whileLoopIsTwo, 'f');

  static const _doLoopIsTwo = '''
int f(int n) {
  var sum = 0;
  do {
    sum += n;
  } while (n > 0);
  return sum;
}
''';

  void test_doLoop_isTwo_clean() => assertAtMost(2, _doLoopIsTwo);

  void test_doLoop_isTwo_fires() => assertAtLeast(2, _doLoopIsTwo, 'f');

  // Two case members count +1 each; default counts +0. Baseline 1 + 2 = 3.
  static const _switchTwoCasesPlusDefaultIsThree = '''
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
''';

  void test_switchTwoCasesPlusDefault_isThree_clean() =>
      assertAtMost(3, _switchTwoCasesPlusDefaultIsThree);

  void test_switchTwoCasesPlusDefault_isThree_fires() =>
      assertAtLeast(3, _switchTwoCasesPlusDefaultIsThree, 'f');

  // Default-only switch adds +0, so the score comes solely from the
  // embedded `if` (which would fire at limit 1 if default miscounted +1).
  static const _switchDefaultOnlyIsZero = '''
int f(int x) {
  switch (x) {
    default:
      if (x > 0) {
        return 1;
      }
  }
  return 0;
}
''';

  void test_switchDefaultOnly_isZero_clean() =>
      assertAtMost(2, _switchDefaultOnlyIsZero);

  void test_switchDefaultOnly_isZero_fires() =>
      assertAtLeast(2, _switchDefaultOnlyIsZero, 'f');

  static const _switchExpressionNonWildcardArmsEachCount = '''
int f(int x) => switch (x) {
  1 => 10,
  2 => 20,
  _ => 0,
};
''';

  void test_switchExpressionNonWildcardArms_eachCount_clean() =>
      assertAtMost(3, _switchExpressionNonWildcardArmsEachCount);

  void test_switchExpressionNonWildcardArms_eachCount_fires() =>
      assertAtLeast(3, _switchExpressionNonWildcardArmsEachCount, 'f');

  // try +0, catch +1: baseline 1 + 1 = 2.
  static const _tryCatchOnlyCatchCounts = '''
int f() {
  try {
    return 1;
  } catch (e) {
    return 0;
  }
}
''';

  void test_tryCatch_onlyCatchCounts_clean() =>
      assertAtMost(2, _tryCatchOnlyCatchCounts);

  void test_tryCatch_onlyCatchCounts_fires() =>
      assertAtLeast(2, _tryCatchOnlyCatchCounts, 'f');

  // finally +0; embedded `if` keeps the twin pair honest at limits 2/1.
  static const _finallyIsZero = '''
int f() {
  try {
    return 1;
  } finally {
    if (1 == 1) {
      print('always');
    }
  }
}
''';

  void test_finally_isZero_clean() => assertAtMost(2, _finallyIsZero);

  void test_finally_isZero_fires() => assertAtLeast(2, _finallyIsZero, 'f');

  static const _ternaryIsTwo = '''
int f(int x) => x > 0 ? 1 : 0;
''';

  void test_ternary_isTwo_clean() => assertAtMost(2, _ternaryIsTwo);

  void test_ternary_isTwo_fires() => assertAtLeast(2, _ternaryIsTwo, 'f');

  // FINDING: the previous comment claimed a run of identical binary
  // operators counts once per run; the rule counts each `&&` +1
  // individually (no run folding). Baseline 1 + 2 = 3. Name kept.
  static const _andRunIsTwo = '''
void f(int x, int y) {
  print(x > 0 && y > 0 && x < 10);
}
''';

  void test_andRun_isTwo_clean() => assertAtMost(3, _andRunIsTwo);

  void test_andRun_isTwo_fires() => assertAtLeast(3, _andRunIsTwo, 'f');

  // FINDING: as test_andRun_isTwo, each `||` counts +1 individually (no
  // run folding). Baseline 1 + 2 = 3. Name kept.
  static const _orRunIsTwo = '''
void f(int x, int y) {
  print(x > 0 || y > 0 || x < 10);
}
''';

  void test_orRun_isTwo_clean() => assertAtMost(3, _orRunIsTwo);

  void test_orRun_isTwo_fires() => assertAtLeast(3, _orRunIsTwo, 'f');

  static const _nullCoalescingIsTwo = '''
int f(int? x) => x ?? 0;
''';

  void test_nullCoalescing_isTwo_clean() =>
      assertAtMost(2, _nullCoalescingIsTwo);

  void test_nullCoalescing_isTwo_fires() =>
      assertAtLeast(2, _nullCoalescingIsTwo, 'f');

  // ??= adds +0; embedded `if` keeps the pair honest at limits 2/1. No
  // `!` on `x`: promotion after ??= makes the analyzer's own
  // unnecessary_non_null_assertion lint fire on it.
  static const _nullCoalescingAssignmentIsZero = '''
int f(int? x) {
  x ??= 0;
  if (x > 0) {
    return 1;
  }
  return 0;
}
''';

  void test_nullCoalescingAssignment_isZero_clean() =>
      assertAtMost(2, _nullCoalescingAssignmentIsZero);

  void test_nullCoalescingAssignment_isZero_fires() =>
      assertAtLeast(2, _nullCoalescingAssignmentIsZero, 'f');

  // FINDING: a labeled `break` counts +1 (main commit 2770b73, "count
  // labeled breaks and collection elements"). Baseline 1 + outer for +
  // inner for + if + labeled break = 5. Name kept for stability.
  static const _labeledBreakIsThree = '''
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
''';

  void test_labeledBreak_isThree_clean() =>
      assertAtMost(5, _labeledBreakIsThree);

  void test_labeledBreak_isThree_fires() =>
      assertAtLeast(5, _labeledBreakIsThree, 'f');

  // FINDING: a labeled `continue` counts +1 (as labeled breaks, commit
  // 2770b73). Baseline 1 + for + if + labeled continue = 4. Name kept.
  static const _labeledContinueIsThree = '''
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
''';

  void test_labeledContinue_isThree_clean() =>
      assertAtMost(4, _labeledContinueIsThree);

  void test_labeledContinue_isThree_fires() =>
      assertAtLeast(4, _labeledContinueIsThree, 'f');

  static const _ifElementIsTwo = '''
List<int> f(int x) => [if (x > 0) 1, 0];
''';

  void test_ifElement_isTwo_clean() => assertAtMost(2, _ifElementIsTwo);

  void test_ifElement_isTwo_fires() => assertAtLeast(2, _ifElementIsTwo, 'f');

  static const _forElementIsTwo = '''
List<int> f(int n) => [for (var i = 0; i < n; i++) i];
''';

  void test_forElement_isTwo_clean() => assertAtMost(2, _forElementIsTwo);

  void test_forElement_isTwo_fires() => assertAtLeast(2, _forElementIsTwo, 'f');
}
