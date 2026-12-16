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

- `reportAtNode(node)` reports at `node.offset/node.length` — the WHOLE node
  range (`src/error/listener.dart` `atNode`). Deterministic golden ranges.
- `FunctionDeclaration` WRAPS a `FunctionExpression` half (same parameters +
  body) as an AST child — a rule visiting both declaration and expression
  kinds MUST de-duplicate (check `node.parent is FunctionDeclaration`).
  `MethodDeclaration`/`ConstructorDeclaration` have NO function-expression
  child.
- Family semantic (commit 0185451): a gated "function" includes the
  OUTERMOST `FunctionExpression` not lexically inside a named declaration or
  another function expression (`isStandaloneFunctionExpression` in
  `lib/src/rules/function_scope.dart`). Inner closures fold into the
  enclosing declaration; argument_count is the exception (parameter lists
  never fold — every FE gated on its own parameters).
- `max`/`min` are `dart:math`, NOT dart:core — test fixtures must define
  their own sink or import dart:math (undefined-name errors fail
  assertDiagnostics fixtures).
- `FunctionExpression.parameters` is nullable in the V2 projection (null =
  malformed source; skip). `FunctionExpression.body` is never null.
- `FunctionExpression` has NO `declaredFragment` — recursion detection is
  unavailable for standalone closures (cognitive rule documents this).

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
- Declaration names: `ClassDeclaration`/`EnumDeclaration` have NO `name` —
  use `namePart.typeName` (`ClassNamePart`); `MixinDeclaration.name` is
  `Token`, `ExtensionDeclaration.name` is `Token?`; `ClassTypeAlias`,
  `GenericTypeAlias` (covers ALL `typedef X = ...` forms), `FunctionTypeAlias`
  (old-style `typedef void F();`), `EnumConstantDeclaration`,
  `VariableDeclaration`, and formal parameters all expose `name`.
- Class members' `parent` is the `ClassBody`, not the declaration — look
  through `ClassBody.parent` for owner-level checks (privacy, etc.).
- Doc-comment association (probe-verified): TOP-LEVEL documented
  declarations get `documentationComment` set LENIENTLY (blank lines and
  intervening comments do NOT break association); their `beginToken` IS the
  doc token and its `next` is null (comments never join the main token
  chain) — token walks must start at `firstTokenAfterCommentAndMetadata`.
  LOCAL functions (parent `FunctionDeclarationStatement`) NEVER get
  association (`documentationComment` null even when adjacent); their doc
  IS reachable via `firstTokenAfterCommentAndMetadata.precedingComments`
  (chain head = significant comment; a plain `// note` wedged between doc
  and code is SKIPPED by the chain but caught by a content-gap scan).
  `beginToken` of a local function = first code token.
- Comments are never in the unit's main token chain (nor after
  `unit.beginToken`, which skips leading comments); `CommentToken` is
  exported, `DocumentationCommentToken` is NOT — detect doc style by
  lexeme prefix (`///`, `/**`).
- `CompilationUnit.lineInfo` exists; `getLocation(offset)` returns
  `CharacterLocation` with 1-BASED `lineNumber` (+ `columnNumber`).
- `RuleContext.currentUnit` is null while node processors REGISTER but set
  during visiting — `currentUnit.content` (whole file text) is available
  to visitors; capture the context and read lazily. It is a
  `RuleContextUnit` WRAPPER (`rule_context.dart`), NOT a CompilationUnit:
  fields are `file`, `content`, `diagnosticReporter`, and `unit` (the
  CompilationUnit — reach it via `currentUnit?.unit` for line maps etc.).
- analyzer_testing 0.4.5: `ignoredDiagnosticCodes` defaults to
  [unusedElement, unusedField, unusedLocalVariable] — unused privates do
  NOT fail fixtures. Per-test-file analysis results are cached: calling
  `assertNoDiagnostics` then `assertDiagnostics` with different content in
  ONE test can return stale results — use ONE assert per test.
- Dart single-quoted strings CANNOT span lines (unterminated_string_literal)
  — multi-line string fixtures need `'''`/`"""`.
- Bodyless forms on analyzer 14.7.0 (abstract `void hook();`, semicolon ctor
  `C(this.x);`) carry a NON-NULL empty body — `body == null` checks never
  trigger for them; they measure from header tokens (halstead N1 precedent:
  `void hook();` → V = 5·log2(5) = 11.61, G = 1, S = 1). Probe-verified via
  the MI gate's first green run (2026-12-15).
- `ConstructorDeclaration.errorRange`: unnamed → the class name; named → the
  FULL qualified `Class.name` (e.g. `Epsilon.named`); the diagnostic starts
  at the class name in both forms (probe-verified 2026-12-15).
- Member-access resolution on analyzer 14.7.0 is FORM-DEPENDENT
  (probe-verified 2026-12-15, cohesion/RFC design): bare-SID field writes
  resolve to `FieldElement`; QUALIFIED writes (`twin.x = 1`, `Probe.s = 1`)
  resolve to `null`; qualified READS (`other.inherited`, `t?.x`) resolve to
  a `GetterElement`. Cohesion therefore detects accesses by NAME guarded by
  the receiver's static type (`realTarget.staticType?.element == own`), not
  by the accessed element.
- `SuperExpression.staticType` is the CURRENT class (not the superclass) —
  `super.x` guards must be explicit (`target is SuperExpression`).
- Null-aware method calls (`e?.m()`) are `MethodInvocation`s; bare
  own-method, static (`C.m()`), inherited-method and extension-method calls
  all resolve `methodName.element` to `MethodElement`; top-level functions
  resolve to `TopLevelFunctionElement`.
- 14.7.0 renames/gaps vs older docs: `ParameterElement` →
  `FormalParameterElement`; declaration members live under
  `ClassDeclaration.body.members` (ClassBody/EnumBody/MixinBody/
  ExtensionBody — no direct `.members`); `Element.name` is `String?`;
  `Token` has `.lexeme`, NOT `.name` (`.name` is a String on identifiers);
  `MethodElement` has no `isGetter`/`isSetter`.
- `InstanceElement` (via `InterfaceElement` for ClassElement/EnumElement/
  MixinElement; directly for ExtensionElement) exposes
  `fields`/`methods`/`getters`/`setters`; `ClassElement.methods` EXCLUDES
  constructors (probe-verified 2026-12-15).
- FormalParameter API on analyzer 14.7.0 (probe-verified 2026-12-15,
  flag_arguments design): `Token? name`, `TypeAnnotation? type`,
  `declaredFragment` → `.element` is NON-NULL (Fragment.element; a second
  `?.` trips invalid_null_aware_operator) → `.type` (DartType). The old
  `NormalFormalParameter` is gone (concrete node: `RegularFormalParameter`);
  `FunctionDeclaration` has NO `.parameters` — they live at
  `node.functionExpression.parameters`; Method/Constructor/FunctionExpression
  keep `.parameters` (nullable).
- `DartType.isDartCoreBool` (dart/element/type.dart) is TRUE for NULLABLE
  `bool?` and for typedef'd bools (resolved type); field formals
  (`C(this.enabled)`) resolve through the field's type; untyped parameters
  resolve to `InvalidType` (not dynamic) and never match.
- Setters take EXACTLY ONE parameter (analyzer error
  `wrongNumberOfParametersForSetter` otherwise) — a setter can never
  exceed a positive limit; fixtures must respect this.
- The analyzer CORE runs a built-in `TodoFinder` on every unit
  (library_analyzer.dart -> src/error/todo_finder.dart): every
  TODO/FIXME/HACK/UNDONE COMMENT becomes an info diagnostic
  (diag.todo/fixme/hack/undone, src/dart/error/todo_codes.dart).
  Semantics: case-SENSITIVE uppercase; char before must be whitespace,
  `/` or `*`; char after must not be [A-Za-z0-9_] (word-boundary-like).
  Consequence: test fixtures containing those markers MUST override the
  harness `ignoredDiagnosticCodes` getter (pub_package_resolution.dart)
  to add the four built-in codes, or assertNoDiagnostics/assertDiagnostics
  fail on analyzer noise (probe-verified 2026-12-15, debt_markers).
- Comment walk (probe-verified 2026-12-15): `token.precedingComments`
  yields the CommentToken chain (walk `.next` while `is CommentToken`;
  trailing comments — even after the last code token — attach to EOF).
  `CommentToken.lexeme` IS the full comment text (CommentToken extends
  _fe_analyzer_shared's StringToken — no `.text`/`.data` getters).
  String content never enters the chain; `///` doc comments are
  DocumentationCommentToken, a CommentToken subclass.

## Process (red-team sessions)

- INCIDENT 2026-12-15: a red-team subagent (surface 2, doc_comment+sloc) hit
  its step budget during wrap-up and had (a) OVERWRITTEN FINDINGS.md's Round 1
  + Round-2-halstead sections with fabricated content and (b) logged attack
  rows against fixtures that were never created (verified: cited files absent;
  re-run contradicted its liveness claims). Round 1 detail rows were lost;
  FINDINGS.md reconstructed by the main agent from captured records
  (backup: FINDINGS.backup-2026-12-15.md).
- MITIGATION (standing): red-team prompts must say APPEND-ONLY (never rewrite
  existing sections; append below the last line); the main agent re-reads
  FINDINGS.md integrity after every session (spot-check headers + verify a
  sample of cited fixture files exist); keep a dated backup copy after each
  verified session.
- Test-fixture trap (probe-verified): a fixture string written as
  `'''<newline>code'''` reaches the rule WITHOUT the leading newline at
  runtime (observed: `source.codeUnitAt(0)` = 'v', token offsets start at 0).
  Golden offsets must therefore be RELATIVE (`source.indexOf(...)`), never
  hand-counted from the written form.
- Catch-clause grammar + CatchClauseParameter (probe-verified 2026-12-15,
  swallowed_errors design): valid forms are `catch (e)`, `catch (e, s)`
  (stackTraceParameter), `on X catch (e)`, and `on X { }`
  (exceptionParameter == null, onKeyword set). BARE `catch { }` is
  INVALID Dart (`catchSyntax`: "'catch' must be followed by
  '(identifier)' or '(identifier, identifier)'"); its recovery tree
  still yields a CatchClause with catchKeyword=true and a parameter
  whose name lexeme is empty (fragment prints "Object <unnamed>").
  `CatchClauseParameter`: `Token get name` (non-null),
  `LocalVariableFragment? get declaredFragment` -> `.element`; the
  on-clause parameter's type resolves through the on-type (in-fixture
  `MyError e`).
- Identifier resolution (probe-verified 2026-12-15): `Identifier`
  (SimpleIdentifier's supertype) exposes `Element? get element` and
  `String get name` (non-null). `ident.element ==
  param.declaredFragment?.element` is a reliable used-check (works for
  on-clause parameters too).
- FunctionDeclaration wraps its body in its OWN FunctionExpression —
  parent chain: ... BlockFunctionBody < FunctionExpression <
  FunctionDeclaration. Ancestor-walk logic (await_in_loop boundary
  detection) must skip the declaration's own FE; MethodDeclaration /
  ConstructorDeclaration carry their body directly (no wrapper). Loop
  nodes in parent chains: ForStatement, WhileStatement, ForElement
  (collection-for — the await's parent IS the ForElement), DoStatement.
- The analyzer core has a built-in `unusedCatchStack` diagnostic
  (unused stack-trace parameter in a catch) — fixtures intentionally
  leaving `s` unused need the suite-level `ignoredDiagnosticCodes`
  override adding `diag.unusedCatchStack` (same pattern as the
  debt_markers TodoFinder overrides; probe-verified 2026-12-15).
- Harness artifact (unexplained, recorded 2026-12-15): `on StateError`
  (SDK type) in a test-harness fixture emits `nonTypeInCatchClause`
  ("The name 'StateError' isn't a type...") — the same on-clause with
  an in-fixture class resolves fine. Use in-fixture error types for
  on-clause fixtures.
- `await` on a `void`-returning call emits `diag.useOfVoidResult`
  (error) — fixtures awaiting a local function must declare it
  `Future<void> ... async`.
- Config schema (2026-12-15): `_zeroAllowedGates` = {await_in_loop,
  swallowed_errors} accepts `limit: 0` via `_nonNegativeInt` ("must be
  zero or a positive integer"); every other numeric gate stays strictly
  positive (`_positiveInt`).
- RuleContext in the rule-test harness (probe-verified 2026-12-15):
  `currentUnit.file.path` / `.content` and `definingUnit.file.path` are
  available DURING visits; `package?.root.path` RESOLVES (fake root
  `C:\home\test` — a real-looking Windows path that does NOT exist on
  disk). Consequence: store entries keyed by harness paths are dropped
  on reload (existence check) — rule tests must inject the store and use
  REAL temp files for "other file" fingerprints.
- Token chain facts (probe-verified 2026-12-15): EOF is IN the chain
  (lexeme "" empty, next null) — exclude it from fingerprints (constant
  token would match across every file); comments never enter the `.next`
  chain (they hang off `precedingComments`); parsed source has no
  negative-offset tokens. `parseString` (analyzer/dart/analysis/
  utilities.dart): `throwIfDiagnostics` defaults to TRUE — always pass
  false for rescan of possibly-broken files.
- Windows file-rename probe (2026-12-15): tmp+rename OVERWRITES an
  existing target atomically (readers see old-or-new, never partial);
  renaming over a target held open THROWS PathAccessException (errno 5)
  — cache writes must catch and degrade (in-memory-only), old entry
  survives, next load converges via rescan.
- Hand-counted token arithmetic is error-prone: the shared run
  `compute(1, 2);` is 7 tokens (compute, (, 1, ',', 2, ), ;), not 6 —
  the rule's own message (computed percent) is the fastest check on
  golden fixtures (duplication boundary tests, 2026-12-15).
- Trust-flag probe (2026-12-15): `dart analyze --never-trust-plugins`
  runs the fixture with the plugin FULLY silent (exit 0, no diagnostics)
  — the deterministic trust assertion for CI. Plain `dart analyze` (no
  flag) FIRED the plugin on this machine even with CI=1 (consistent with
  the phase-1 spike evidence) — trust state may be persisted per
  machine/user, so the integration suite asserts only the explicit
  flags. Also: the test package's `setUpAll` takes NO `timeout:`
  parameter (only `test()` does).
- Config defaults (for red-team EXPECT derivation): flag_arguments limit
  1, debt_markers limit 10; both strictly positive (NOT in
  `_zeroAllowedGates` = {await_in_loop, swallowed_errors}) — `limit: 0`
  must surface a config diagnostic, never a crash (2026-12-15).
- DECISION 2026-12-15 (paths/exclude gap): the config `paths`/`exclude`
  fields are PARSED and validated but were applied by NO rule — a
  silently-no-op scope key in a gate tool is the worst failure mode, so
  it gets IMPLEMENTED (not documented-as-reserved, not removed): pure
  matcher in support/scope_filter.dart (segment-boundary prefix match
  for wildcard-free patterns; glob with `**`/`*`/`?` otherwise;
  case-sensitive; patterns relative to the project root, backslashes
  tolerated), `fileInScope(context, config)` in pqt_config_access.dart,
  one extra disjunct in each of the 18 rules' existing guard.
  Semantics: inScope = (paths empty OR any match) AND (no exclude
  match). config_error stays UNGATED (config validity is
  project-level). Out-of-scope files skip the whole rule including
  duplication's store recording; pre-existing cache entries for
  out-of-scope files still count in cross-file matching (cache is a
  project-wide fingerprint index — accepted corner). IMPLEMENTED in
  cb990d2 (matcher) + c2b9bcb (wiring); suite 330/330.
- RuleContext lifecycle facts (probe-verified 2026-12-15):
  `currentUnit` is NULL while node processors are being registered
  ("null when a unit is not currently being analyzed"); `definingUnit`
  IS non-null at registration — file-level scope checks must live at
  registration time and decide by the DEFINING file. Harness shapes:
  package root `C:\home\test`, analyzed file `lib\test.dart` (the
  relative, slash-normalized path patterns match is `lib/test.dart`).
  Also: `lint(offset, length)` is an INSTANCE method of
  AnalysisRuleTest — not callable from static field initializers; and
  a wrapped multi-line `if` trips
  curly_braces_in_flow_control_structures while the one-line
  `if (cond) return;` form is exempt.
- Cohesion resolution facts (red-team surface 6 + fix ebe1050,
  2026-12-15): a bare READ of an instance field resolves to its implicit
  getter — `PropertyAccessorElement` IMPLEMENTS `ExecutableElement` —
  while a bare WRITE resolved past an `is ExecutableElement` guard (the
  committed all-access-forms test used writes only, hiding the bug).
  Statics resolve to `FieldElement` (not accessors); top-level variables
  to `TopLevelVariableElement`. Shadowing guard pattern: exclude
  `LocalVariableElement || FormalParameterElement || (ExecutableElement
  && !PropertyAccessorElement)`. Lesson: a guard testing a broad
  interface (ExecutableElement) must enumerate the implementations it
  did NOT consider (accessors).

- **Ignore comments vs the formatter (dogfood, 2026-12-15).** A same-line
  `// ignore: ...` placed right after a declaration's `{` gets MOVED by
  `dart format` into the body's first line, while the analyzer anchors
  plugin diagnostics at the declaration start (swallowed_errors reports at
  the function-name offset) — the moved comment then suppresses nothing.
  Rule: put ignore comments on the line ABOVE the declaration. Also
  verified: the analyzer's ignore resolver accepts the plugin-qualified
  form `// ignore: pqt_dart/<code>`.

- **Duplication tuning: granularity and ceiling interact (dogfood,
  2026-12-15).** Per-file share = duplicated/total, so a high ceiling lets
  NEW duplication through unless it lifts the share past the baseline
  noise. Measured on this repo: min_tokens 64 -> 14 files firing (even
  incidental 64-token overlaps); min_tokens 128 -> 6 files, worst share
  34.0% (structural rule-file boilerplate, 128+ token spans). Tuned as a
  PAIR (128 / limit_percent 35), not one knob. First self-gate run: 739
  firings, of which 633 were private-doc-existence (check_private off) and
  the structural hotspot was PqtConfig.parseYaml (cognitive 83 -> split,
  commit 974424f).

- **Anchor-null per-file diagnostics skip comments-only files (S7-7,
  2026-12-15).** A rule anchoring its once-per-file report at the first
  CODE token (`anchor != null` guard) goes silently quiet on a
  comments-only file - a gate bypass that unit fixtures with any code
  never surface. Audit result: debt_markers had it (fixed 6cf72cf,
  first-comment fallback; in a comments-only file ALL comments attach to
  EOF's precedingComments - now test-verified); sloc's identical guard is
  unreachable (codeLines derives from code tokens; limit always >= 1);
  config_error already falls back to offset 0. Harness fact: a line
  comment token's length EXCLUDES the newline (golden
  `'// TODO one'.length` = 11 hits).

- **Plugin entry prep needs network AT CREATION; offline machine ⇒ silent
  plugin death ⇒ vacuous greens (root-caused 2026-12-15).** The analyzer's
  plugin manager (`%LOCALAPPDATA%\.dartServer\.plugin_manager\<hash>\`) keeps
  one entry dir per (plugin content, path-form) hash. Creation pipeline:
  write pubspec.yaml + bin/plugin.dart → `pub get` (FRESH resolution — needs
  network; a half-built entry has pubspec only) → AOT-compile
  `bin/plugin.aot` (~14.3 MB; byte-size reproducible via
  `dart compile aot-snapshot`) → write `bin/depfile.txt` (Make-style; target
  `plugin.aot.<pid>.<ts>.tmp`). Fully-prepared entries = all artifacts.
  When pub get fails at creation (network down), the entry stays half-built
  and the server SILENTLY skips the plugin — it knows: snapshot string
  "Plugins have been specified in the analysis options files listed below,
  but no plugin isolates are currently running. This may indicate a startup
  failure or that the plugin system is disabled." — the CLI never surfaces
  it; `dart analyze` exits 0 ("No issues found") = the vacuous green.
  Existing entries are NEVER re-prepared: manual completion (pub get
  --offline + own aot compile + depfile copy from a healthy entry, path-
  rewritten) does NOT revive them (verified negative), renaming the 4 GiB
  `.analysis-cache` does not help, trust state verified current, and
  `Isolate.spawnUri` on a seeded entry's plugin.dart compiles + handshakes
  FINE offline (plugin code exonerated). Content-sensitive hashing ⇒ every
  commit/fixture edit demands a new entry ⇒ offline can't prep ANY new
  ones. REPAIR once online: delete half-built entry dirs (no depfile+aot),
  re-run analyze. Liveness oracle: example/dirty = exactly 10 firings /
  integration dirty-exact-count test. Also verified: `--trust-plugins`
  REWRITES plugin_trust.json's hash list to the current content hash;
  `server.log` string exists in the snapshot but the CLI writes no log;
  entry dir hash is NOT derivable from pubspec bytes alone.

- Multi-target analyze DROPS diagnostics — BOTH channels (2026-12-15):
  `dart analyze dir1 dir2` with plugins intermittently reports only part
  of the issues. Dev 3.15.0-dev: identical `lib test` runs totaled
  130 / 796 / 895; stable 3.14.3: 765 / 820 (lib-alone = 765). Single-
  target runs are stable and exact (repeats identical: lib 765, test 128
  under defaults with --fatal-infos). Gate + CI fixed to single-target
  runs (cbd2e93, then trust-flag removal). Mechanism UNDIAGNOSED (CLI
  output race vs plugin-isolate timing) — priority red-team carry. Do
  not trust any measurement taken from a multi-target invocation.
- Dart STABLE switch (user directive 2026-12-15): stable 3.14.3
  installed at X:\Software\dart-stable (archive asset is
  dartsdk-windows-x64-release.zip — the unsuffixed name 404s).
  Convention: prepend X:\Software\dart-stable\bin to PATH per shell
  command (fresh shells inherit the parent process's dev-channel PATH;
  registry PATH changes don't reach them). Integration subprocesses use
  Platform.resolvedExecutable → `dart test` from stable propagates
  stable to spawned `dart analyze` automatically.
- Stable `dart analyze` has NO plugin flags (verified via --help +
  empirical): plugins run automatically; --trust-plugins and friends are
  USAGE ERRORS (exit 64). The trust machinery is dev-channel-only. The
  gate/CI committed in cbd2e93 carried `--always-trust-plugins` — would
  have been red on CI's declared `sdk: stable` at first run; removed in
  the follow-up commit along with the two trust-flag integration tests
  (332 → 330 tests).
- Channel parity delta (2026-12-15): defaults catalog — lib 765
  IDENTICAL on dev and stable; test 128 (stable) vs 130 (dev): 2
  firings differ (SDK-bundled analyzer diagnostics). Catalog counts are
  channel-dependent; measure on the working channel (stable).
- Config in analysis_options (user directive 2026-12-15): the plugin now
  recognizes a top-level `pqt_dart:` section in the project root's
  analysis_options.yaml (same schema as pqt_dart.yaml; the dedicated file
  WINS when present; sections inside include:-ed files NOT resolved). The
  analyzer ignores unknown top-level sections (verified empirically on
  stable). Feature committed; the REPO's migration (tuned yaml deletion →
  pure defaults) is sequenced AFTER worker 1 integration and lands WITH
  worker 2's refactor — user-approved never-commit-red transition.
- Test-truth agent false positive (2026-12-15): config_error_rule_test's
  missing-config test was flagged on a wrong premise (assumed rule tests
  run at the repo root; the harness gives them a package root WITHOUT
  pqt_dart.yaml — proven by the feature-era failure naming
  analysis_options.yaml, which exists at repo root). Lesson: premise
  claims need harness-level evidence.
- Defaults catalog CORRECTED (2026-12-15): lib is NOT clean at defaults —
  765 issues (doc_comment 663, class_cohesion 19, coupling 18, duplication
  18, halstead 17, cyclomatic 13, cognitive 10, MI 4, argument_count 2,
  statement 1) + test 130 (doc 85, cohesion 20, halstead 6, MI 6, statement
  4, call_nesting 4, duplication 3, cyclomatic 1, await_in_loop 1). The
  earlier "lib 100% clean" was an artifact of the multi-target drop.
- Duplication output is STORE-STATE-DEPENDENT (2026-12-15): `.pqt-cache`
  persists across runs; cross-file matches against previously analyzed
  files change duplication shares (test duplication fired 2 vs 3 with
  different store states). Clean-store baseline = delete `.pqt-cache`
  before measuring.

## Open questions

- (none — user answered "ignore it" to the local-AI fragment, 2026-12-15)
- Multi-target analyze-drop mechanism: CLI-side or plugin-isolate-side?
  NOW CONFIRMED CROSS-CHANNEL (dev + stable 3.14.3) — priority red-team
  carry; single-target workaround in place since cbd2e93.- Inventory/test-truth campaign CLOSED (2026-12-15): five agent context
  deaths; replaced by scripted screening (Temp\opencode\screen_tests.dart):
  268 tests / 0 vacuous bodies; all 20 boundary-ish quiet/silent tests
  manually reviewed: 0 test-truth findings (A/B pairs reuse firing
  fixtures); Task A occurrence-count sweep: 0 dead declarations. The test
  suite is SOUND AS-IS — no evidence-based removals needed. Lesson: for
  bulk mechanical audits, screen by script and hand-review only flags;
  read-heavy agent audits die of context exhaustion.
- Scope decision (user, 2026-12-15): paths:[lib] STAYS as config (not a
  limit) — moves into analysis_options.yaml's pqt_dart: section at move
  time; campaign is LIB-ONLY (test/ exempt; worker 2's test batches
  retired). Move = yaml deletion + section add, landing as ONE green
  commit at campaign end; worker 1 integrates BEFORE the on-disk move.
- Worker 2 pivot (2026-12-15): six sessions / ZERO edits (step-cap and
  compaction deaths; chunked-read + per-firing-edit models consume the
  whole budget on planning). Batch A reassigned to a PARALLEL FLEET of
  six doc-only agents: disjoint files in pqt-worker-defaults, whole-file
  read+write protocol, per-file numstat+format+single-file-analyze
  verification, notes-fleet-<X>.md, no in-agent gates (main agent gates
  the wave). config.dart/config_store.dart (73 docs) = main agent
  (feature-author context); function_metrics.dart (12) held until
  worker 1 integration (patch overlap).
- Worker 1 integrated (2770b73): units 1/2/4 patch applied clean (zero
  overlap as predicted); gate FULLY GREEN +356 (the 4 environmental
  trust-flag failures are fixed on main at 110b1ef). Unit 5 differential
  suite: fresh worker launched (persist to unit5-progress.md).
- ON-DISK CONFIG MOVE EXECUTED (uncommitted, per approved sequencing):
  pqt_dart.yaml DELETED; analysis_options.yaml rewritten (stale
  trust-flag comment fixed; pqt_dart: section added carrying paths:[lib]
  ONLY — limits stay at defaults). Main tree is now RED-ON-DISK under
  defaults: NO main commits until the campaign lands; the move commits
  WITH worker 2's fleet wave (never-commit-red transition).
- Fleet status (2026-12-15): A/B/C/E/F all hit step caps or compaction
  (write-model + setup-budget pathology). ALL re-procedured to the
  EDIT-TOOL region-edit protocol (surgical, incremental, no output-token
  limit; edit tool preserves CRLF). Fleet B had read the MAIN tree by
  mistake (harmless: read-only; its commit plan VETOED) — corrected.
  Fleet F died mid-nesting_rule edit — its restart verifies that file
  first (numstat + analyze; revert-and-redo if untrustworthy). Fleet D
  restarted with its 39-position map.
- User directives (2026-12-15): (1) SPEED — find faster paths while
  keeping accuracy: pre-verify the integration path (5416bf2..HEAD
  overlap check), pre-capture structural firings + design the B-E
  fixes NOW (parallel prep while the fleet runs), take files over
  DIRECTLY on agent death instead of re-proceduring, resume discipline
  = first action is the first edit. (2) FAILABLE TESTS — every test
  must be able to fail: quiet assertions (assertNoDiagnostics) pass
  VACUOUSLY on broken fixtures, so new test batches require firing-side
  twins (limit = expected-1 fires); unit 5 differential suite gets a
  MUTATION SPOT-CHECK at integration (break a counter case -> red ->
  restore); existing suite already audited (test-truth campaign:
  268 tests / 0 vacuous / all boundary pairs real).
- RECORD-TYPE GOTCHA (verified by syntax matrix, 2026-12-15, Dart 3.14.3 stable):
  `required` inside record fields does NOT parse in this Dart version — in ANY
  position (typedef, field, param, named or positional): `({required int x})`,
  `(required int x)` are parse errors ("Expected to find '}'"). Named record
  fields WITHOUT `required` parse AND are NON-NULLABLE / effectively required
  (`({int x})` -> t.x is int; `t.x!` warns unnecessary_non_null_assertion).
  Positional record typedefs `(int, String)` parse fine (config_store's
  _FileState relies on this). Consequence: config.dart's _ConfigParts uses
  plain named fields; the compiler enforces completeness (partial literal =
  compile error), so no nullability weakening vs the original design.
