import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/nesting_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(NestingRuleTest);
  });
}

/// Builds a config that sets only the nesting limit.
PqtConfig nestingConfigWithLimit(int limit) => PqtConfig.parseYaml('''
gates:
  nesting:
    limit: $limit
''');

@reflectiveTest
class NestingRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = NestingRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name.
  void _useLimit(int limit) {
    final rule = NestingRule(nestingConfigWithLimit(limit));
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  // ---------------------------------------------------------------------
  // Default limit (4)
  // ---------------------------------------------------------------------

  void test_depth_four_is_clean_at_default_limit() async {
    await assertNoDiagnostics('''
void alpha(bool a) {
  if (a) {
    if (a) {
      if (a) {
        if (a) {}
      }
    }
  }
}
''');
  }

  void test_depth_five_violates_default_limit() async {
    final source = '''
void beta(bool a) {
  if (a) {
    if (a) {
      if (a) {
        if (a) {
          if (a) {}
        }
      }
    }
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('beta'), 'beta'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Low-limit fixtures pinning the depth semantics
  // ---------------------------------------------------------------------

  void test_else_if_chain_does_not_add_levels() async {
    _useLimit(1);
    // if / else-if / else bodies are all one level deep -> clean at 1.
    await assertNoDiagnostics('''
void gamma(int a) {
  if (a == 1) {
  } else if (a == 2) {
  } else {
  }
}
''');
  }

  void test_else_body_is_same_level_as_if_body() async {
    _useLimit(1);
    // The if inside the else branch is two levels deep -> violation.
    final source = '''
void delta(bool a, bool b) {
  if (a) {
  } else {
    if (b) {}
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('delta'), 'delta'.length),
    ]);
  }

  void test_loops_nest() async {
    _useLimit(1);
    final source = '''
void epsilon() {
  for (var i = 0; i < 3; i++) {
    while (i > 0) {}
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('epsilon'), 'epsilon'.length),
    ]);
  }

  void test_try_catch_finally_are_transparent() async {
    _useLimit(1);
    // try/catch/finally do not add levels; the ifs sit one level deep.
    await assertNoDiagnostics('''
void zeta(bool a, bool b) {
  try {
    if (a) {}
  } catch (e) {
    if (b) {}
  } finally {
    if (a) {}
  }
}
''');
  }

  void test_switch_body_adds_one_level() async {
    _useLimit(1);
    final source = '''
void eta(int x) {
  switch (x) {
    case 1:
      if (x > 2) {}
      break;
    default:
      break;
  }
}
''';
    // switch body = 1, if body inside case = 2 -> violation at limit 1.
    await assertDiagnostics(source, [
      lint(source.indexOf('eta'), 'eta'.length),
    ]);
  }

  void test_nested_named_functions_restart_depth() async {
    _useLimit(1);
    // Outer has one loop (clean at 1); the nested named function has a
    // loop-in-loop (violation) measured independently.
    final source = '''
void theta() {
  for (var i = 0; i < 3; i++) {}
  void inner() {
    for (var j = 0; j < 3; j++) {
      while (j > 0) {}
    }
  }
  inner();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  void test_closure_bodies_count_toward_enclosing_function() async {
    _useLimit(1);
    final source = '''
void iota() {
  [1].forEach((x) {
    for (var i = 0; i < x; i++) {
      while (i > 0) {}
    }
  });
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('iota'), 'iota'.length),
    ]);
  }

  void test_methods_are_measured() async {
    _useLimit(1);
    final source = '''
class kappa {
  void lambda() {
    if (true) {
      if (true) {}
    }
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('lambda'), 'lambda'.length),
    ]);
  }

  void test_constructors_are_measured() async {
    _useLimit(1);
    final source = '''
class mu {
  mu() {
    if (true) {
      if (true) {}
    }
  }

  mu.named() {
    if (true) {
      if (true) {}
    }
  }
}
''';
    // The unnamed constructor reports at the class name; the named
    // constructor reports at its full 'mu.named' name.
    await assertDiagnostics(source, [
      lint(source.indexOf('mu()'), 'mu'.length),
      lint(source.indexOf('mu.named'), 'mu.named'.length),
    ]);
  }

  // ---------------------------------------------------------------------
  // Standalone function expressions.
  // ---------------------------------------------------------------------

  void test_standalone_closure_violates() async {
    _useLimit(1);
    final closure = '''(bool c, bool d) {
  if (c) {
    if (d) {}
  }
}''';
    final source = 'final check = $closure;\n';
    // Two nested if bodies: depth 2 > 1.
    await assertDiagnostics(source, [
      lint(source.indexOf(closure), closure.length),
    ]);
  }

  void test_closure_inside_named_function_reports_on_declaration_only() async {
    _useLimit(1);
    final source = '''
void host() {
  final f = (bool c, bool d) {
    if (c) {
      if (d) {}
    }
  };
}
''';
    // The closure folds into host's depth (2 > 1): one lint at the
    // declaration name.
    await assertDiagnostics(source, [
      lint(source.indexOf('host'), 'host'.length),
    ]);
  }
}
