// Differential test suite pinning the EXISTING behavior of the
// statement-count gate. Each case group pins a boundary pair as TWO
// test methods: the _clean method asserts the fixture is clean at
// limit == expected; the _fires method asserts the lint fires on the
// function-name token at limit == expected - 1. One assertion per METHOD
// is load-bearing: within one test method the analyzer driver caches
// resolution by PATH (content never participates in invalidation), so a
// second assert in the same method re-serves the first's result. Each
// test method gets a fresh instance, a fresh in-memory filesystem, and a
// fresh driver (empty path-keyed cache), so a lone assertion always
// resolves with that method's registered rule + config. Spec mismatches
// are recorded as FINDINGS, not fixes.
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/statement_count_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DifferentialStatementCountTest);
  });
}

/// Builds a config that sets only the statement-count limit.
PqtConfig _statementConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  statement_count:
    limit: $limit
''');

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
class DifferentialStatementCountTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = StatementCountRule();
    super.setUp();
  }

  /// Registers the statement-count rule at [limit] and asserts that
  /// [source] produces no diagnostics.
  ///
  /// Called from exactly one test method per boundary pair: every test
  /// method gets a fresh instance, a fresh in-memory filesystem, and a
  /// fresh analysis driver, so this single assertion always resolves
  /// [source] with the rule registered here. Within one method the driver
  /// caches resolution by path, which is why each pair is split across
  /// two methods.
  Future<void> _assertCleanAtLimit(String source, int limit) async {
    rule = StatementCountRule(_statementConfigWithLimit(limit));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertNoDiagnostics(source);
  }

  /// Registers the statement-count rule at [limit] minus one and asserts
  /// the lint fires on the [name] token in [source].
  ///
  /// Mirrors [_assertCleanAtLimit]: the fires side lives in its own test
  /// method so the per-method, path-keyed resolution cache cannot serve
  /// the clean side's result.
  Future<void> _assertFiresAtLimit(
    String source,
    String name,
    int limit,
  ) async {
    rule = StatementCountRule(_statementConfigWithLimit(limit - 1));
    Registry.ruleRegistry.registerLintRule(rule);
    await assertDiagnostics(source, [lint(source.indexOf(name), name.length)]);
  }

  /// [name] must occur exactly once in the source (first occurrence wins).
  String _sinkFixture(String name, int count) {
    final statements = List.generate(count, (i) => '  sink($i);').join('\n');
    return '''
void $name() {
$statements
}

void sink(int x) {}
''';
  }

  // ---------------------------------------------------------------------
  // Default boundary pair at PURE DEFAULT (limit 40, no config swap).
  // ---------------------------------------------------------------------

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

  void test_pin_boundary_39_via_explicit_limit_clean() async {
    await _assertCleanAtLimit(_sinkFixture('beta', 39), 39);
  }

  void test_pin_boundary_39_via_explicit_limit_fires() async {
    await _assertFiresAtLimit(_sinkFixture('beta', 39), 'beta', 39);
  }

  void test_pin_boundary_40_via_explicit_limit_clean() async {
    await _assertCleanAtLimit(_sinkFixture('gamma', 40), 40);
  }

  void test_pin_boundary_40_via_explicit_limit_fires() async {
    await _assertFiresAtLimit(_sinkFixture('gamma', 40), 'gamma', 40);
  }

  void test_pin_boundary_41_via_explicit_limit_clean() async {
    await _assertCleanAtLimit(_sinkFixture('delta', 41), 41);
  }

  void test_pin_boundary_41_via_explicit_limit_fires() async {
    await _assertFiresAtLimit(_sinkFixture('delta', 41), 'delta', 41);
  }

  // ---------------------------------------------------------------------
  // Counting semantics: each fixture embeds one filler statement plus one
  // measured construct, so the real count is exactly the pinned value.
  // ---------------------------------------------------------------------

  void test_var_declaration_counts_one_clean() async {
    // Filler + one variable declaration = 2.
    await _assertCleanAtLimit('''
void epsilon(int x) {
  sink(x);
  int v = x;
}

void sink(int x) {}
''', 2);
  }

  void test_var_declaration_counts_one_fires() async {
    // Filler + one variable declaration = 2.
    await _assertFiresAtLimit(
      '''
void epsilon(int x) {
  sink(x);
  int v = x;
}

void sink(int x) {}
''',
      'epsilon',
      2,
    );
  }

  void test_multi_declarator_single_statement_counts_one_clean() async {
    // Filler + ONE statement with two declarators = 2.
    await _assertCleanAtLimit('''
void zeta(int x) {
  sink(x);
  int a = x, b = x;
}

void sink(int x) {}
''', 2);
  }

  void test_multi_declarator_single_statement_counts_one_fires() async {
    // Filler + ONE statement with two declarators = 2.
    await _assertFiresAtLimit(
      '''
void zeta(int x) {
  sink(x);
  int a = x, b = x;
}

void sink(int x) {}
''',
      'zeta',
      2,
    );
  }

  void test_expression_statements_each_count_one_clean() async {
    // Two expression statements, each 1 = 2 (no filler: both lines are the
    // measured construct).
    await _assertCleanAtLimit('''
void eta(int x) {
  sink(x);
  sink(x + 1);
}

void sink(int x) {}
''', 2);
  }

  void test_expression_statements_each_count_one_fires() async {
    // Two expression statements, each 1 = 2 (no filler: both lines are the
    // measured construct).
    await _assertFiresAtLimit(
      '''
void eta(int x) {
  sink(x);
  sink(x + 1);
}

void sink(int x) {}
''',
      'eta',
      2,
    );
  }

  void test_if_statement_and_inner_statements_clean() async {
    // FINDING: the group text implied a 2/1 pair, but the measured
    // construct itself is 3 — IfStatement + its two inner statements = 3
    // (the brace block itself does not count) — so the pair pins 3/2.
    // Name kept.
    await _assertCleanAtLimit('''
void theta(int x) {
  if (x > 0) {
    sink(x);
    sink(x + 1);
  }
}

void sink(int x) {}
''', 3);
  }

  void test_if_statement_and_inner_statements_fires() async {
    // FINDING: the group text implied a 2/1 pair, but the measured
    // construct itself is 3 — IfStatement + its two inner statements = 3
    // (the brace block itself does not count) — so the pair pins 3/2.
    // Name kept.
    await _assertFiresAtLimit(
      '''
void theta(int x) {
  if (x > 0) {
    sink(x);
    sink(x + 1);
  }
}

void sink(int x) {}
''',
      'theta',
      3,
    );
  }

  void test_for_header_declaration_excluded_clean() async {
    // ForStatement + inner statement = 2; the loop-header declaration
    // (`int i = 0`) is part of the header, NOT a separate statement.
    await _assertCleanAtLimit('''
void iota(int x) {
  for (int i = 0; i < 1; i++) {
    sink(x);
  }
}

void sink(int x) {}
''', 2);
  }

  void test_for_header_declaration_excluded_fires() async {
    // ForStatement + inner statement = 2; the loop-header declaration
    // (`int i = 0`) is part of the header, NOT a separate statement.
    await _assertFiresAtLimit(
      '''
void iota(int x) {
  for (int i = 0; i < 1; i++) {
    sink(x);
  }
}

void sink(int x) {}
''',
      'iota',
      2,
    );
  }

  void test_labeled_statement_counts_inner_only_clean() async {
    // ForStatement + IfStatement + ContinueStatement + BreakStatement = 4;
    // the LabeledStatement wrapper adds nothing.
    await _assertCleanAtLimit('''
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
''', 4);
  }

  void test_labeled_statement_counts_inner_only_fires() async {
    // ForStatement + IfStatement + ContinueStatement + BreakStatement = 4;
    // the LabeledStatement wrapper adds nothing.
    await _assertFiresAtLimit(
      '''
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
''',
      'kappa',
      4,
    );
  }

  void test_try_catch_finally_counting_clean() async {
    // TryStatement + try-body + catch-body + finally-body = 4; the catch
    // clause itself is not a statement. FINDING: the clause must be
    // `on int catch (e)` — catch parameters are bare identifiers and a
    // bare `catch (e)` infers Object, tripping the built-in
    // argument_type_not_assignable error on sink(e) on BOTH sides.
    await _assertCleanAtLimit('''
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
''', 4);
  }

  void test_try_catch_finally_counting_fires() async {
    // TryStatement + try-body + catch-body + finally-body = 4; the catch
    // clause itself is not a statement. FINDING: the clause must be
    // `on int catch (e)` — catch parameters are bare identifiers and a
    // bare `catch (e)` infers Object, tripping the built-in
    // argument_type_not_assignable error on sink(e) on BOTH sides.
    await _assertFiresAtLimit(
      '''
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
''',
      'lambda',
      4,
    );
  }

  void test_switch_case_bodies_counted_labels_not_clean() async {
    // SwitchStatement + two case bodies (sink + break each) = 5; case
    // labels and brace blocks are not statements.
    await _assertCleanAtLimit('''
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
''', 5);
  }

  void test_switch_case_bodies_counted_labels_not_fires() async {
    // SwitchStatement + two case bodies (sink + break each) = 5; case
    // labels and brace blocks are not statements.
    await _assertFiresAtLimit(
      '''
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
''',
      'mu',
      5,
    );
  }

  void test_return_counts_one_clean() async {
    // Filler + return = 2.
    await _assertCleanAtLimit('''
void nu(int x) {
  sink(x);
  return;
}

void sink(int x) {}
''', 2);
  }

  void test_return_counts_one_fires() async {
    // Filler + return = 2.
    await _assertFiresAtLimit(
      '''
void nu(int x) {
  sink(x);
  return;
}

void sink(int x) {}
''',
      'nu',
      2,
    );
  }

  void test_break_counts_one_clean() async {
    // FINDING: no loop-free break fixture exists in Dart, so the pair
    // necessarily counts the loop header: ForStatement + break = 2 (see
    // test_for_header_declaration_excluded for the declaration exclusion).
    // Pinned 2/1. Name kept.
    await _assertCleanAtLimit('''
void xi(int x) {
  for (;;) {
    break;
  }
}

void sink(int x) {}
''', 2);
  }

  void test_break_counts_one_fires() async {
    // FINDING: no loop-free break fixture exists in Dart, so the pair
    // necessarily counts the loop header: ForStatement + break = 2 (see
    // test_for_header_declaration_excluded for the declaration exclusion).
    // Pinned 2/1. Name kept.
    await _assertFiresAtLimit(
      '''
void xi(int x) {
  for (;;) {
    break;
  }
}

void sink(int x) {}
''',
      'xi',
      2,
    );
  }

  void test_continue_counts_one_clean() async {
    // FINDING: same loop-header caveat as test_break_counts_one — no
    // loop-free continue fixture exists. ForStatement + continue = 2,
    // pinned 2/1. Name kept.
    await _assertCleanAtLimit('''
void omicron(int x) {
  for (;;) {
    continue;
  }
}

void sink(int x) {}
''', 2);
  }

  void test_continue_counts_one_fires() async {
    // FINDING: same loop-header caveat as test_break_counts_one — no
    // loop-free continue fixture exists. ForStatement + continue = 2,
    // pinned 2/1. Name kept.
    await _assertFiresAtLimit(
      '''
void omicron(int x) {
  for (;;) {
    continue;
  }
}

void sink(int x) {}
''',
      'omicron',
      2,
    );
  }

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
    await _assertFiresAtLimit(
      '''
int pi(int x) => x;

void rho(int x) {
  sink(x);
  sink(x + 1);
}

void sink(int x) {}
''',
      'rho',
      2,
    );
  }

  // ---------------------------------------------------------------------
  // Scoping: closures fold into the enclosing function; nested named
  // functions are excluded from the parent and measured independently;
  // methods/constructors are measured; standalone closures are measured
  // on themselves.
  // ---------------------------------------------------------------------

  void test_closure_statements_fold_into_enclosing_function_clean() async {
    // Sigma: its declaration statement (1) + the folded closure body (2)
    // + the f() call (1) = 4. A folded closure reports on the enclosing
    // declaration only (no separate closure lint).
    await _assertCleanAtLimit('''
void sigma(int x) {
  final f = () {
    sink(x);
    sink(x + 1);
  };
  f();
}

void sink(int x) {}
''', 4);
  }

  void test_closure_statements_fold_into_enclosing_function_fires() async {
    // Sigma: its declaration statement (1) + the folded closure body (2)
    // + the f() call (1) = 4. A folded closure reports on the enclosing
    // declaration only (no separate closure lint).
    await _assertFiresAtLimit(
      '''
void sigma(int x) {
  final f = () {
    sink(x);
    sink(x + 1);
  };
  f();
}

void sink(int x) {}
''',
      'sigma',
      4,
    );
  }

  void test_nested_named_function_excluded_from_parent_clean() async {
    // Tau: only sink(x) + inner(x) = 2. The nested declaration wrapper and
    // inner's body are invisible to the parent (inner = 1 stays <= E - 1 so
    // the clean side stays quiet; were inner's body folded in, the count
    // would be 3 and the clean side would fire).
    await _assertCleanAtLimit('''
void tau(int x) {
  void inner(int y) {
    sink(y);
  }
  sink(x);
  inner(x);
}

void sink(int x) {}
''', 2);
  }

  void test_nested_named_function_excluded_from_parent_fires() async {
    // Tau: only sink(x) + inner(x) = 2. The nested declaration wrapper and
    // inner's body are invisible to the parent (inner = 1 stays <= E - 1 so
    // the clean side stays quiet; were inner's body folded in, the count
    // would be 3 and the clean side would fire).
    await _assertFiresAtLimit(
      '''
void tau(int x) {
  void inner(int y) {
    sink(y);
  }
  sink(x);
  inner(x);
}

void sink(int x) {}
''',
      'tau',
      2,
    );
  }

  void test_nested_named_function_measured_independently_clean() async {
    // Upsilon: 2 (sink + call), invisible to inner. Inner: 3 statements,
    // measured on its own -> clean at limit 3 on BOTH declarations.
    await _assertCleanAtLimit('''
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
''', 3);
  }

  void test_nested_named_function_measured_independently_fires() async {
    // Upsilon: 2 (sink + call), invisible to inner. Inner: 3 statements,
    // measured on its own -> lint at 'inner' only at limit 2.
    await _assertFiresAtLimit(
      '''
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
''',
      'inner',
      3,
    );
  }

  void test_methods_and_constructors_are_measured_clean() async {
    // Chi: constructor (2) and method chi (2) are both measured. The
    // unnamed constructor reports at its name — which is the class name —
    // so search for 'Chi()' to avoid matching 'class Chi'. Two targets
    // fire together, so the clean/fires sides carry the registration and
    // asserts inline instead of the single-name [_assertFiresAtLimit].
    rule = StatementCountRule(_statementConfigWithLimit(2));
    Registry.ruleRegistry.registerLintRule(rule);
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
    rule = StatementCountRule(_statementConfigWithLimit(1));
    Registry.ruleRegistry.registerLintRule(rule);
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
    await _assertCleanAtLimit(source, 2);
  }

  void test_standalone_closure_measured_on_itself_fires() async {
    // A top-level closure has no enclosing function: it is measured on
    // itself (2 statements) and reports at the closure expression.
    final closure = '''() {
  sink(0);
  sink(1);
}''';
    final source = 'final build = $closure;\n\nvoid sink(int x) {}\n';
    await _assertFiresAtLimit(source, closure, 2);
  }
}
