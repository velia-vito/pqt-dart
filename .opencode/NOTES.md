# pqt_dart — Verified Notes (API + environment facts)

Last updated: 2026-12-14 (post-spike). Every fact was looked up, read from
installed package source, or probed empirically this session.

## Environment

- SDK: Dart 3.15.0-253.0.dev (dev) (Sat Dec 12 2026) on windows_x64.
- Git identity: `velia-vito` <91265151+velia-vito@users.noreply.github.com>.
- Global git config: `commit.gpgsign=true` (`~/.gitconfig`), gpg.program
  `X:\Software\GnuPG\bin\gpg.exe` (GnuPG 2.5.24). Pinentry pops a GUI; user
  enters PIN; commit commands need long timeouts (up to 1h). Fallback
  passphrase offered by user in chat — NEVER stored in repo files.
- Pub cache: `C:\Users\Velia Vito\AppData\Local\Pub\Cache\hosted\pub.dev`.

## Package versions (pub.dev API, 2026-12-14)

| Package | Latest | SDK constraint |
| --- | --- | --- |
| analysis_server_plugin | 0.3.26 (2026-10-29, verified publisher tools.dart.dev) | ^3.13.0 |
| analyzer | 14.7.0 (14.8.0-dev in progress) | ^3.13.0 |
| analyzer_testing | 0.4.5 | ^3.13.0 |
| test_reflective_loader | 0.6.0 | ^3.5.0 |
| lints | 6.1.0 (dart-lang/core monorepo) | ^3.8.0 |
| test | 1.34.0 | ^3.11.0 |
| yaml | 3.1.4 · path 1.9.1 · collection 1.19.1 · meta 1.19.0 | — |

analysis_server_plugin 0.3.26 deps: analyzer 14.7.0, analyzer_plugin 0.14.20,
collection ^1.19.0, meta ^1.16.0, yaml ^3.1.0, yaml_edit ^2.2.0. BSD-3-Clause.
Dart 3.10 (Flutter 3.38)+; each SDK pins its own constraint (3.10 shipped
^0.3.0; may change per release). Changelog highlights: 0.2.0 big rename wave
(ErrorCode→DiagnosticCode, LintRule→AnalysisRule/MultiAnalysisRule,
NodeLintRegistry→RuleVisitorRegistry, LintRuleUnitContext→RuleUnitContext);
0.3.0 Plugin MUST implement `String get name` (+RuleContext.isInLibDir/package);
0.3.8 per-plugin rule namespacing `// ignore: plugin/rule` (needs Dart 3.12+);
0.3.15 Plugin.shutdown; 0.3.20 plugin-config bleed fix; 0.3.23 parse-only perf.

## Plugin framework API (docs + installed source)

Docs: `pkg/analysis_server_plugin/doc/{writing_a_plugin,writing_rules,testing_rules,using_plugins}.md`
(dart-lang/sdk main).

- `lib/main.dart` MUST define top-level `plugin`; analysis server imports it.
- `Plugin`: `String get name`, `FutureOr<void> register(PluginRegistry)`,
  `FutureOr<void> start()` (once per analysis context), `FutureOr<void> shutDown()`.
- `PluginRegistry extends RegistryBase`: `registerWarningRule` (enabled by
  default), `registerLintRule` (disabled by default), `registerAssist`,
  `registerFixForRule`. Registration kind ≠ severity (see LintCode below).
- Rule: `extends AnalysisRule`; `static const LintCode` (single instance =
  functional requirement for `// ignore:` matching; equality by
  lowerCaseUniqueName); `LintCode get diagnosticCode`; zero-param constructor
  `super(name:, description:)`; `registerNodeProcessors(RuleVisitorRegistry,
  RuleContext)`; one `_Visitor extends SimpleAstVisitor<void>`; report via
  `rule.reportAtNode(...)` family. `MultiAnalysisRule` for several codes.
- **LintCode** (analyzer 14.7.0 src/dart/error/lint_codes.dart):
  `const LintCode(name, problemMessage, {correctionMessage, uniqueName,
  severity = DiagnosticSeverity.INFO})`. **Set `severity:
  DiagnosticSeverity.WARNING` for fatal gates** (spike-proven: default INFO →
  exit 0 even as warning rule). `DiagnosticSeverity` exported by
  `package:analyzer/error/error.dart` (same import as LintCode). Messages
  support `{0}`, `{1}` interpolation placeholders (for dynamic gate values).
- Plugin code CANNOT `print` for debugging — log to a file; crashed plugin
  isolates show on analyzer diagnostics "plugins" page (IDE). CLI: silent.
  CONFIRMED: a compile error in the plugin = silent no-op (spike incident).

### RuleContext (analyzer 14.7.0 lib/analysis_rule/rule_context.dart)

```
List<RuleContextUnit> allUnits;      // defining unit + parts + augmentations
RuleContextUnit? currentUnit;        // null while node processors register
RuleContextUnit get definingUnit;
bool get isInLibDir;
bool get isInTestDirectory;
LibraryElement? get libraryElement;
WorkspacePackage? get package;      // null outside a package
TypeProvider get typeProvider;
TypeSystem get typeSystem;
bool isFeatureEnabled(Feature feature);

class RuleContextUnit { File file; String content; DiagnosticReporter diagnosticReporter; CompilationUnit unit; }
```

`WorkspacePackage` (lib/workspace/workspace.dart): `Folder get root`
(package root path — SPIKE-PROVEN: returned the analyzed package's root),
`bool get canHavePublicApi`, `bool contains(Source)`, `bool isInTestDirectory(File)`.
`LibraryElement.identifier` exists (e.g. `file:///X:/...`); `LibraryElement`
has NO `source` getter (spike compile error).

Root discovery DECISION: primary `context.package?.root.path`; fallback walk up
from `currentUnit.file.path` to nearest pubspec.yaml / pqt_dart.yaml / .git.
Note: nested packages (example/ with own pubspec) resolve to THEIR root —
per-package config semantics. Workspaces (analyzer/workspace) = future concern.

## Consumer configuration (using_plugins.md + spike)

- `plugins:` is a TOP-LEVEL section of `analysis_options.yaml` (legacy
  `analyzer: plugins:` nesting is the old analyzer_plugin system only). Cannot
  be configured in nested analysis options files.
- Values pubspec-style: version constraint (optionally `hosted:`), git URI, or
  path — **relative `path: ../` SPIKE-PROVEN working**.
- Per-plugin lint toggles: `diagnostics: {rule_1: true, rule_2: false}`.
- Warning rules on by default; lint rules need explicit enabling.
- Suppression SPIKE-PROVEN: `// ignore: pqt_dart/<code>` (leading line AND
  trailing comment), `// ignore_for_file: ...`.
- Analysis server RESTART required after `plugins:` changes.

## CLI behavior (dartdev — source-verified + spike-proven on 3.15-dev)

- Flags: `--[no-]plugins` ("defaults to true when the CI environment variable
  is set"), `--trust-plugins` (trust with current contents to execute code),
  `--always-trust-plugins`, `--never-trust-plugins`. >1 trust flag → usage error.
- dartdev resolver: explicit `--plugins/--no-plugins` wins; else never-trust →
  false; else **plugins ON when env `CI` is truthy** ('true'/'1'/'yes',
  case-insensitive); else null (server policy). Empirically on 3.15-dev the
  plugin LOADS AND RUNS even with plain analyze (no flags, no CI).
- Exit codes: success=0, infos=1, warnings=2, errors=3, crash=4.
  **`--fatal-warnings` defaults TRUE** on current SDK → warning-severity
  diagnostics exit 2 (SPIKE-PROVEN). `--fatal-infos` defaults false.
  `--no-fatal-warnings` → warnings non-fatal, exit 0 (SPIKE-PROVEN).
  Errors always fatal (exit 3 SPIKE-PROVEN via compile-error incident).
- Dart 3.11: plugin AOT-snapshot reuse (~10s/run saved). 3.12: `print`
  debugging in Plugins insights page.

## Testing harness (testing_rules.md, analyzer_testing 0.4.5)

- `@reflectiveTest class XTest extends AnalysisRuleTest`; `setUp()` sets
  `rule = XRule()` then `super.setUp()`.
- `await assertDiagnostics(src, [lint(offset, length)])`,
  `await assertNoDiagnostics(src)`; `error(CompileTimeError.X, off, len)`;
  multi-file `newFile`; stubs `newPackage('name')..addFile(...)` (call in
  setUp BEFORE super.setUp; bodies optional; `Object?` for types).
- Entrypoint: `defineReflectiveSuite(() { defineReflectiveTests(XTest); })`.
- Run: `dart test` or `dart --enable-asserts test/x_test.dart`.
- Since analyzer_testing 0.1.8: test analysis options default
  `propagate-linter-exceptions: true`. 0.4.0 breaking: experiments use
  `Feature` objects (`experimentalFeaturesForTests`, `writePackageConfig2`).

## Lint-set membership (lints master yaml, 6.1.0 assumed equivalent)

- `empty_catches`: CORE + recommended.
- `use_rethrow_when_possible`: recommended.
- `avoid_catches_without_on_clauses`, `avoid_print`, `only_throw_errors`,
  `avoid_positional_boolean_parameters`: NEITHER core nor recommended (optional).
- `public_member_api_docs`: opt-in, neither set. `slash_for_doc_comments`:
  recommended.
- The standard Dart linter has ZERO metric/complexity rules (full inventory:
  PLAN §4).

## Metrics research pointers (details in PLAN §4)

- Cognitive complexity semantics: Sonar S3776 + eslint-plugin-sonarjs +
  assay Dart port (run-based logical operators: +1 per identical-operator run).
- Cyclomatic (assay Dart): +1 per if/loop-kind/case/catch/conditional/&&/||/??;
  else/default/finally add nothing.
- MI: 171 − 5.2·ln(V) − 0.23·G − 16.2·ln(SLOC+1), ×100/171; bands 85/65.
- LCOM4: connected components, ideal 1 (Hitz & Montazeri 1995).
- GitClear 2026 verified: −35% cross-file calls, +81% duplication, +41%
  within-commit copy/paste, +47% error-masking, +15% churn, −74% legacy
  maintenance, −70% refactoring line-moves.
- Third-party prior art (NOT deps): assay 0.2.0, dart_code_linter 4.4.5,
  very_good_analysis 11.1.0, solo_lints 0.4.0, crap4dart 0.32.0. dart_code_metrics
  5.7.6 FROZEN (2023). `dimension` on pub.dev = Flutter CSS package, NOT metrics.
- UNVERIFIED (researcher budget): RFC primary definition source, Halstead Dart
  tokenization, MI 1995 original paper, bool-flag/TODO-density/await-in-loop
  precedent thresholds, labeled-jump cyclomatic convention in Dart tools.

## Analyzer 14.7.0 / Dart 3.15-dev gotchas (verified 2026-12-14, rule implementation)

- `FunctionExpression.parameters` and `MethodDeclaration.parameters` are
  `FormalParameterList?` (nullable under the V2 AST projection) — rule
  visitors must null-check before measuring.
- `ConstructorDeclaration.errorRange`: unnamed constructor → the class-name
  token only; named constructor → the full `C.name` span (typeName..name).
  Ideal diagnostic anchor for constructor reports.
- Named `this._field` initializing formals ARE legal on Dart 3.15-dev; the
  call site passes the public name (`paths:` for `this._paths`). The old
  "named parameters may not start with _" assumption is obsolete for this.
- Dart grammar: optional-positional `[...]` and named `{...}` parameters
  CANNOT mix in one formal-parameter list (empirically: expected_token error)
  — test fixtures must not combine them.
- Non-nullable optional-positional parameters need an explicit default
  (`[int b]` → built-in `missing_default_value_for_parameter`); rule fixtures
  must use `[int b = 2]` or `int? b`.
- Swapping rule instances inside tests: `Registry.ruleRegistry.registerLintRule
  (rule)` (import `package:analyzer/src/lint/registry.dart` +
  `// ignore: implementation_imports`) re-registers under the same rule name —
  enables per-test custom config without touching analysis options.
- `Declaration.declaredFragment?.element` resolves the declared element
  (e.g. `ConstructorFragment.element`) — used for cognitive-complexity
  recursion detection (`identifier.element == own element`).

## Open questions

- User fragment "also for local AI, I mean something like" — unclear; ask user
  before building anything AI-related.