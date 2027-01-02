import 'package:pqt_dart/src/rules/statement_count_rule.dart';

import 'rule_test_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialStatementCountTest);
  });
}

/// Differential (boundary-pair) suite for the statement-count rule.
///
/// Discipline:
/// - [AnalysisRuleTest] subclass; setUp installs a PURE-DEFAULT rule, so a
///   test that never swaps the rule runs against `PqtConfig.defaults()`
///   (statement_count limit 40).
/// - Each boundary pair is TWO test methods ([_assertCleanAtLimit] /
///   [_assertFiresAtLimit]): CLEAN at limit == E, FIRING at limit == E - 1
///   (the gate fires when the metric exceeds the limit, so the fixture's
///   real count must equal E exactly). One assertion per method is
///   load-bearing — see the file header for the per-method caching
///   mechanism.
/// - Every fixture is free of every built-in diagnostic except
///   unused_element / unused_field / unused_local_variable (auto-ignored):
///   types check, no dead code, matching labels, and `sink` is used by
///   every statement so nothing dangles.
/// - Limits must be positive, hence every pinned E is >= 2. In
///   multi-function fixtures every non-target function's count stays
///   <= E - 1 on both sides.
/// - Scorer semantics: every `Statement` node counts once. Not counted:
///   `Block`, `LabeledStatement` wrappers, case labels, catch clauses,
///   loop-header declarations, `FunctionDeclarationStatement` wrappers
///   (nested functions are measured independently). Arrow bodies are 0
///   statements.
@reflectiveTest
class DifferentialStatementCountTest extends PqtRuleTest {
  DifferentialStatementCountTest()
    : super('statement_count', StatementCountRule.new);

  String _sinkFixture(String name, int count) {
    final statements = List.generate(count, (i) => '  sink($i);').join('\n');
    return '''
void $name() {
$statements
}

void sink(int x) {}
''';
  }

  void test_default_boundary_forty_clean_at_pure_default() async {
    await assertNoDiagnostics(_sinkFixture('alpha', 40));
  }

  void test_default_boundary_forty_one_lints_at_pure_default() async {
    final source = _sinkFixture('alpha', 41);
    await assertDiagnostics(source, [
      lint(source.indexOf('alpha'), 'alpha'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Boundary triple at 39 / 40 / 41 via explicit limits.
  // ---------------------------------------------------------------------

  void test_pin_boundary_39_via_explicit_limit_clean() =>
      assertAtMost(39, _sinkFixture('beta', 39));

  void test_pin_boundary_39_via_explicit_limit_fires() =>
      assertAtLeast(39, _sinkFixture('beta', 39), 'beta');

  void test_pin_boundary_40_via_explicit_limit_clean() =>
      assertAtMost(40, _sinkFixture('gamma', 40));

  void test_pin_boundary_40_via_explicit_limit_fires() =>
      assertAtLeast(40, _sinkFixture('gamma', 40), 'gamma');

  void test_pin_boundary_41_via_explicit_limit_clean() =>
      assertAtMost(41, _sinkFixture('delta', 41));

  void test_pin_boundary_41_via_explicit_limit_fires() =>
      assertAtLeast(41, _sinkFixture('delta', 41), 'delta');

  // ---------------------------------------------------------------------
  // Counting semantics: each fixture embeds one filler statement plus one
  // measured construct, so the real count is exactly the pinned value.
  // ---------------------------------------------------------------------

  // Filler + one variable declaration = 2.
  static const _varDeclarationCountsOne = '''
void epsilon(int x) {
  sink(x);
  int v = x;
}

void sink(int x) {}
''';

  void test_var_declaration_counts_one_clean() =>
      assertAtMost(2, _varDeclarationCountsOne);

  void test_var_declaration_counts_one_fires() =>
      assertAtLeast(2, _varDeclarationCountsOne, 'epsilon');

  // Filler + ONE statement with two declarators = 2.
  static const _multiDeclaratorSingleStatementCountsOne = '''
void zeta(int x) {
  sink(x);
  int a = x, b = x;
}

void sink(int x) {}
''';

  void test_multi_declarator_single_statement_counts_one_clean() =>
      assertAtMost(2, _multiDeclaratorSingleStatementCountsOne);

  void test_multi_declarator_single_statement_counts_one_fires() =>
      assertAtLeast(2, _multiDeclaratorSingleStatementCountsOne, 'zeta');

  // Two expression statements, each 1 = 2 (no filler: both lines are the
  // measured construct).
  static const _expressionStatementsEachCountOne = '''
void eta(int x) {
  sink(x);
  sink(x + 1);
}

void sink(int x) {}
''';

  void test_expression_statements_each_count_one_clean() =>
      assertAtMost(2, _expressionStatementsEachCountOne);

  void test_expression_statements_each_count_one_fires() =>
      assertAtLeast(2, _expressionStatementsEachCountOne, 'eta');

  // FINDING: the group text implied a 2/1 pair, but the measured
  // construct itself is 3 — IfStatement + its two inner statements = 3
  // (the brace block itself does not count) — so the pair pins 3/2.
  // Name kept.
  static const _ifStatementAndInnerStatements = '''
void theta(int x) {
  if (x > 0) {
    sink(x);
    sink(x + 1);
  }
}

void sink(int x) {}
''';

  void test_if_statement_and_inner_statements_clean() =>
      assertAtMost(3, _ifStatementAndInnerStatements);

  void test_if_statement_and_inner_statements_fires() =>
      assertAtLeast(3, _ifStatementAndInnerStatements, 'theta');

  // ForStatement + inner statement = 2; the loop-header declaration
  // (`int i = 0`) is part of the header, NOT a separate statement.
  static const _forHeaderDeclarationExcluded = '''
void iota(int x) {
  for (int i = 0; i < 1; i++) {
    sink(x);
  }
}

void sink(int x) {}
''';

  void test_for_header_declaration_excluded_clean() =>
      assertAtMost(2, _forHeaderDeclarationExcluded);

  void test_for_header_declaration_excluded_fires() =>
      assertAtLeast(2, _forHeaderDeclarationExcluded, 'iota');

  // ForStatement + IfStatement + ContinueStatement + BreakStatement = 4;
  // the LabeledStatement wrapper adds nothing.
  static const _labeledStatementCountsInnerOnly = '''
void kappa(int x) {
lab:
  for (;;) {
    if (x > 0) {
      continue lab;
    } else {
      break lab;
    }
  }
}

void sink(int x) {}
''';

  void test_labeled_statement_counts_inner_only_clean() =>
      assertAtMost(4, _labeledStatementCountsInnerOnly);

  void test_labeled_statement_counts_inner_only_fires() =>
      assertAtLeast(4, _labeledStatementCountsInnerOnly, 'kappa');

  // TryStatement + try-body + catch-body + finally-body = 4; the catch
  // clause itself is not a statement. FINDING: the clause must be
  // `on int catch (e)` — catch parameters are bare identifiers and a
  // bare `catch (e)` infers Object, tripping the built-in
  // argument_type_not_assignable error on sink(e) on BOTH sides.
  static const _tryCatchFinallyCounting = '''
void lambda(int x) {
  try {
    sink(x);
  } on int catch (e) {
    sink(e);
  } finally {
    sink(x);
  }
}

void sink(int x) {}
''';

  void test_try_catch_finally_counting_clean() =>
      assertAtMost(4, _tryCatchFinallyCounting);

  void test_try_catch_finally_counting_fires() =>
      assertAtLeast(4, _tryCatchFinallyCounting, 'lambda');

  // SwitchStatement + two case bodies (sink + break each) = 5; case
  // labels and brace blocks are not statements.
  static const _switchCaseBodiesCountedLabelsNot = '''
void mu(int x) {
  switch (x) {
    case 1:
      sink(x);
      break;
    default:
      sink(x + 1);
      break;
  }
}

void sink(int x) {}
''';

  void test_switch_case_bodies_counted_labels_not_clean() =>
      assertAtMost(5, _switchCaseBodiesCountedLabelsNot);

  void test_switch_case_bodies_counted_labels_not_fires() =>
      assertAtLeast(5, _switchCaseBodiesCountedLabelsNot, 'mu');

  // Filler + return = 2.
  static const _returnCountsOne = '''
void nu(int x) {
  sink(x);
  return;
}

void sink(int x) {}
''';

  void test_return_counts_one_clean() => assertAtMost(2, _returnCountsOne);

  void test_return_counts_one_fires() =>
      assertAtLeast(2, _returnCountsOne, 'nu');

  // FINDING: no loop-free break fixture exists in Dart, so the pair
  // necessarily counts the loop header: ForStatement + break = 2 (see
  // test_for_header_declaration_excluded for the declaration exclusion).
  // Pinned 2/1. Name kept.
  static const _breakCountsOne = '''
void xi(int x) {
  for (;;) {
    break;
  }
}

void sink(int x) {}
''';

  void test_break_counts_one_clean() => assertAtMost(2, _breakCountsOne);

  void test_break_counts_one_fires() => assertAtLeast(2, _breakCountsOne, 'xi');

  // FINDING: same loop-header caveat as test_break_counts_one — no
  // loop-free continue fixture exists. ForStatement + continue = 2,
  // pinned 2/1. Name kept.
  static const _continueCountsOne = '''
void omicron(int x) {
  for (;;) {
    continue;
  }
}

void sink(int x) {}
''';

  void test_continue_counts_one_clean() => assertAtMost(2, _continueCountsOne);

  void test_continue_counts_one_fires() =>
      assertAtLeast(2, _continueCountsOne, 'omicron');

  // ---------------------------------------------------------------------
  // Arrow bodies.
  // ---------------------------------------------------------------------

  void test_arrow_body_zero_observable_only_via_firing_sibling() async {
    // An arrow body has 0 statements: `pi` stays CLEAN at limit 1 while
    // its sibling (2 statements) fires. Exact-zero is unobservable at the
    // gate because limits must be positive, so this is the strongest
    // available statement ("no more than 0", relative to a firing twin):
    // the exact-list assert doubles as the clean-side proof (no lint at
    // `pi`). Harness note, not a lib finding.
    await assertAtLeast(2, '''
int pi(int x) => x;

void rho(int x) {
  sink(x);
  sink(x + 1);
}

void sink(int x) {}
''', 'rho');
  }

  // ---------------------------------------------------------------------
  // Scoping: closures fold into the enclosing function; nested named
  // functions are excluded from the parent and measured independently;
  // methods/constructors are measured; standalone closures are measured
  // on themselves.
  // ---------------------------------------------------------------------

  // Sigma: its declaration statement (1) + the folded closure body (2)
  // + the f() call (1) = 4. A folded closure reports on the enclosing
  // declaration only (no separate closure lint).
  static const _closureStatementsFoldIntoEnclosingFunction = '''
void sigma(int x) {
  final f = () {
    sink(x);
    sink(x + 1);
  };
  f();
}

void sink(int x) {}
''';

  void test_closure_statements_fold_into_enclosing_function_clean() =>
      assertAtMost(4, _closureStatementsFoldIntoEnclosingFunction);

  void test_closure_statements_fold_into_enclosing_function_fires() =>
      assertAtLeast(4, _closureStatementsFoldIntoEnclosingFunction, 'sigma');

  // Tau: only sink(x) + inner(x) = 2. The nested declaration wrapper and
  // inner's body are invisible to the parent (inner = 1 stays <= E - 1 so
  // the clean side stays quiet; were inner's body folded in, the count
  // would be 3 and the clean side would fire).
  static const _nestedNamedFunctionExcludedFromParent = '''
void tau(int x) {
  void inner(int y) {
    sink(y);
  }
  sink(x);
  inner(x);
}

void sink(int x) {}
''';

  void test_nested_named_function_excluded_from_parent_clean() =>
      assertAtMost(2, _nestedNamedFunctionExcludedFromParent);

  void test_nested_named_function_excluded_from_parent_fires() =>
      assertAtLeast(2, _nestedNamedFunctionExcludedFromParent, 'tau');

  // Upsilon: 2 (sink + call), invisible to inner. Inner: 3 statements,
  // measured on its own -> clean at limit 3 on BOTH declarations.
  static const _nestedNamedFunctionMeasuredIndependently = '''
void upsilon(int x) {
  void inner(int y) {
    sink(y);
    sink(y + 1);
    sink(y + 2);
  }
  sink(x);
  inner(x);
}

void sink(int x) {}
''';

  void test_nested_named_function_measured_independently_clean() =>
      assertAtMost(3, _nestedNamedFunctionMeasuredIndependently);

  void test_nested_named_function_measured_independently_fires() =>
      assertAtLeast(3, _nestedNamedFunctionMeasuredIndependently, 'inner');

  void test_methods_and_constructors_are_measured_clean() async {
    // Chi: constructor (2) and method chi (2) are both measured. The
    // unnamed constructor reports at its name — which is the class name —
    // so search for 'Chi()' to avoid matching 'class Chi'. Two targets
    // fire together, so the clean/fires sides carry the registration and
    // asserts inline instead of the single-name [_assertFiresAtLimit].
    useLimit(2);
    await assertNoDiagnostics('''
class Chi {
  Chi() {
    sink(0);
    sink(1);
  }

  void chi() {
    sink(2);
    sink(3);
  }
}

void sink(int x) {}
''');
  }

  void test_methods_and_constructors_are_measured_fires() async {
    // Chi: constructor (2) and method chi (2) are both measured. The
    // unnamed constructor reports at its name — which is the class name —
    // so search for 'Chi()' to avoid matching 'class Chi'.
    useLimit(1);
    final source = '''
class Chi {
  Chi() {
    sink(0);
    sink(1);
  }

  void chi() {
    sink(2);
    sink(3);
  }
}

void sink(int x) {}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('Chi()'), 'Chi'.length),
      lint(source.indexOf('chi'), 'chi'.length),
    ]);
  }

  void test_standalone_closure_measured_on_itself_clean() async {
    // A top-level closure has no enclosing function: it is measured on
    // itself (2 statements) and reports at the closure expression.
    final closure = '''() {
  sink(0);
  sink(1);
}''';
    final source = 'final build = $closure;\n\nvoid sink(int x) {}\n';
    await assertAtMost(2, source);
  }

  void test_standalone_closure_measured_on_itself_fires() async {
    // A top-level closure has no enclosing function: it is measured on
    // itself (2 statements) and reports at the closure expression.
    final closure = '''() {
  sink(0);
  sink(1);
}''';
    final source = 'final build = $closure;\n\nvoid sink(int x) {}\n';
    await assertAtLeast(2, source, closure);
  }
}
