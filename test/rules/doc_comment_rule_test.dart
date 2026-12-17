import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:pqt_dart/src/config.dart';
import 'package:pqt_dart/src/rules/doc_comment_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DocCommentRuleTest);
  });
}

/// Builds a config for the doc-comment gate with an explicit
/// `check_private`.
PqtConfig docConfig({bool checkPrivate = true}) => PqtConfig.parseYaml('''
gates:
  doc_comment:
    check_private: $checkPrivate
''');

/// Builds a config that disables the doc-comment gate.
PqtConfig docConfigDisabled() => PqtConfig.parseYaml('''
gates:
  doc_comment:
    enabled: false
''');

@reflectiveTest
class DocCommentRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = DocCommentRule();
    super.setUp();
  }

  /// Swaps the registered rule instance so a test can run with a custom
  /// config while keeping the same rule name (and analysis options).
  void _useRule(DocCommentRule rule) {
    this.rule = rule;
    Registry.ruleRegistry.registerLintRule(rule);
  }

  // ---------------------------------------------------------------------
  // Existence: private declarations require a doc comment
  // (check_private, default true). Public existence is delegated to
  // public_member_api_docs and must stay silent here.
  // ---------------------------------------------------------------------

  void test_private_top_level_function_without_doc_violates() async {
    final source = '''
void _helper() {}

void main() {
  _helper();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_helper'), '_helper'.length),
    ]);
  }

  void test_private_top_level_function_with_adjacent_doc_is_clean() async {
    // Parameters of a private function are private API too, so the
    // fixture documents them as well.
    await assertNoDiagnostics('''
/// Adds two numbers.
void _helper(
  /// The first operand.
  int a,
  /// The second operand.
  int b,
) {}

void main() {
  _helper(1, 2);
}
''');
  }

  void test_public_function_without_doc_is_clean() async {
    await assertNoDiagnostics('''
void helper() {}
''');
  }

  void test_local_function_without_doc_violates() async {
    final source = '''
void outer() {
  void inner() {}
  inner();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  void test_local_function_with_adjacent_doc_is_clean() async {
    await assertNoDiagnostics('''
void outer() {
  /// Runs the inner step.
  void inner() {}
  inner();
}
''');
  }

  void test_local_function_with_multiline_doc_is_clean() async {
    // Regression: `precedingComments` yields the FIRST comment of a
    // multi-line block; the rule must judge adjacency from the LAST
    // comment (the one closest to the declaration).
    await assertNoDiagnostics('''
void outer() {
  /// Runs the inner step.
  /// Explains what the inner step does.
  void inner() {}
  inner();
}
''');
  }

  void test_local_function_with_plain_comment_after_doc_violates() async {
    // A plain comment BELOW the doc block breaks adjacency: the doc is
    // no longer the last comment directly above the declaration.
    final source = '''
void outer() {
  /// Runs the step.
  // Wait, reconsidering.
  void inner() {}
  inner();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('inner'), 'inner'.length),
    ]);
  }

  void test_private_method_without_doc_violates() async {
    final source = '''
class C {
  void _m() {}
}

void main() {
  C()._m();
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('_m'), '_m'.length)]);
  }

  void test_private_class_members_without_doc_violates() async {
    // The class is private, so its members are private API too even
    // though their names do not start with an underscore.
    final source = '''
class _C {
  int foo() => 1;
}

void main() {
  _C().foo();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_C'), '_C'.length),
      lint(source.indexOf('foo'), 'foo'.length),
    ]);
  }

  void test_private_getter_setter_operator_constructor_violate() async {
    final source = '''
class C {
  C();

  C._nc();

  int get _g => 1;

  set _s(
    /// The value.
    int v,
  ) {}

  int operator +(int o) => 1;
}

void main() {
  final c = C();
  c._s = 2;
  c._g;
  c + 1;
  C._nc();
}
''';
    // The operator has a public name on a public class, so it (and its
    // parameter) stay clean; the setter's parameter is documented
    // because the enclosing setter is private. The named private
    // constructor reports at its full `C._nc` range.
    await assertDiagnostics(source, [
      lint(source.indexOf('_g'), '_g'.length),
      lint(source.indexOf('_s'), '_s'.length),
      lint(source.indexOf('C._nc'), 'C._nc'.length),
    ]);
  }

  void test_private_field_without_doc_violates() async {
    final source = '''
class C {
  int _x = 1;
}

void main() {
  C()._x;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('_x'), '_x'.length)]);
  }

  void test_top_level_variable_without_doc_violates() async {
    final source = '''
int _top = 1;

void main() {
  _top;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_top'), '_top'.length),
    ]);
  }

  void test_private_enum_constant_without_doc_violates() async {
    final source = '''
enum E { _a }

void main() {
  E._a;
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('_a'), '_a'.length)]);
  }

  void test_private_typedef_without_doc_violates() async {
    final source = '''
typedef _Alias = int;

int useIt(_Alias x) {
  return x;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_Alias'), '_Alias'.length),
    ]);
  }

  void test_private_formal_parameter_without_doc_violates() async {
    final source = '''
/// Does things.
void _f(int _x) {
  _x;
}

void main() {
  _f(1);
}
''';
    // The parameter itself is private (underscore) -> violation. The
    // enclosing function is documented, so the parameter is the only
    // report target.
    await assertDiagnostics(source, [lint(source.indexOf('_x'), '_x'.length)]);
  }

  void test_parameter_of_private_function_violates() async {
    final source = '''
/// Does things.
void _f(int x) {
  x;
}

void main() {
  _f(1);
}
''';
    await assertDiagnostics(source, [lint(source.indexOf('x'), 'x'.length)]);
  }

  void test_parameter_of_public_function_is_clean() async {
    await assertNoDiagnostics('''
void f(int x) {
  x;
}
''');
  }

  void test_private_formal_parameter_with_adjacent_doc_is_clean() async {
    await assertNoDiagnostics('''
/// Does things.
void _f(
  /// The operand.
  int _x,
) {
  _x;
}

void main() {
  _f(1);
}
''');
  }

  // ---------------------------------------------------------------------
  // Adjacency: a doc comment must be the last comment immediately above
  // the declaration. Blank lines and intervening comments violate — for
  // private and public declarations alike, and independent of
  // check_private.
  // ---------------------------------------------------------------------

  void test_blank_line_between_doc_and_declaration_violates() async {
    final source = '''
/// Doc.

void _helper() {}

void main() {
  _helper();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_helper'), '_helper'.length),
    ]);
  }

  void test_intervening_comment_between_doc_and_declaration_violates() async {
    final source = '''
/// Doc.
// note
void _helper() {}

void main() {
  _helper();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('_helper'), '_helper'.length),
    ]);
  }

  void test_multi_line_doc_adjacent_is_clean() async {
    await assertNoDiagnostics('''
/// Line one.
/// Line two.
void _helper() {}

void main() {
  _helper();
}
''');
  }

  void test_same_line_block_doc_is_clean() async {
    await assertNoDiagnostics('''
/** Doc. */ void _helper() {}

void main() {
  _helper();
}
''');
  }

  void test_annotation_between_doc_and_code_is_clean() async {
    // The doc comment must be adjacent to the declaration's metadata, not
    // to the code behind it — annotations are not comments.
    await assertNoDiagnostics('''
class Ann {
  const Ann();
}

/// Doc.
@Ann()
void _helper() {}

void main() {
  _helper();
}
''');
  }

  void test_check_private_false_silences_existence_but_not_adjacency() async {
    _useRule(DocCommentRule(docConfig(checkPrivate: false)));
    final source = '''
/// Doc.

void _helper() {}

void main() {
  _helper();
}
''';
    // Existence is off, but the blank line still violates adjacency.
    await assertDiagnostics(source, [
      lint(source.indexOf('_helper'), '_helper'.length),
    ]);
  }

  void test_check_private_false_allows_undocumented_private() async {
    _useRule(DocCommentRule(docConfig(checkPrivate: false)));
    await assertNoDiagnostics('''
void _helper() {}

void main() {
  _helper();
}
''');
  }

  void test_disabled_gate_reports_nothing() async {
    _useRule(DocCommentRule(docConfigDisabled()));
    final source = '''
/// Doc.

void _helper() {}

void _other() {}

void main() {
  _helper();
  _other();
}
''';
    await assertNoDiagnostics(source);
  }
}
