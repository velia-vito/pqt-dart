# pqt_dart — Master Plan (v2.2, amended 2026-12-15)

Source of truth for scope. Read together with `.opencode/PROGRESS.md` (status),
`.opencode/NOTES.md` (verified facts), `.opencode/CONVENTIONS.md` (binding
process rules). Amendment history at the bottom.

## 1. Deliverable

`pqt_dart` analyzer plugin (official `analysis_server_plugin` framework) —
quality gates registered as WARNING rules (on by default; LintCode severity
must be `DiagnosticSeverity.WARNING` to be fatal — spike-proven), all limits
configurable via `pqt_dart.yaml` at the analyzed project root (discovered via
`RuleContext.package.root.path`, spike-proven), per-file opt-out via native
`// ignore: pqt_dart/<code>` (spike-proven, leading + trailing). Rules run on
the analyzer's own resolved AST/token/comment/element data — nothing the
analyzer provides is reimplemented.

## 2. Gates (baseline — locked set from v1 plan)

| Rule | Check | Default |
| --- | --- | --- |
| `pqt_cognitive_complexity` | SonarSource cognitive complexity per function | ≤ 15 |
| `pqt_coupling` | distinct other class-like elements per class (resolved elements) | ≤ 10 |
| `pqt_cyclomatic_complexity` | independent paths per function (incl. `??`, ternary, cases) | ≤ 10 |
| `pqt_argument_count` | positional + named args per function | ≤ 5 |
| `pqt_statement_count` | statements per function | ≤ 40 |
| `pqt_halstead_volume` | V = N·log₂(n) from token stream | ≤ 1000 |
| `pqt_call_nesting` | call-argument nesting depth (`f(g(h(x)))`=3; fluent chains = 1) | ≤ 4 |
| `pqt_nesting` | control-flow block depth; `else if` adds no level | ≤ 4 |
| `pqt_doc_comment` | delta-only: adjacency for named functions; existence for private/local named functions (`checkPrivate`, default true). Public existence → delegate to `public_member_api_docs`; style → delegate to `slash_for_doc_comments` | any bad doc |
| `pqt_sloc` | lines of code per file from token map (blanks/comment-only excluded; `//` inside raw strings handled) | ≤ 1000 |
| `pqt_duplication` | global duplicated-token share; content-hash-keyed k-gram token-fingerprint store in `.pqt-cache/` at project root; only changed files re-tokenized (parse-only); clones matched across files; figure reported on files containing clones; gitignored; corrupt/missing cache self-heals | ≤ 5.0% |

Global duplication via `.pqt-cache/` is a recorded user decision (delta-only
docs decision also recorded).

## 3. Amendment A — Red-team subagent (adversarial, exclusive)

A dedicated subagent exists EXCLUSIVELY to try to break pqt_dart: propose
increasingly messed-up edge cases that either break it or slow it down
significantly enough to be noticeable. Steady-state concurrency policy (user,
2026-12-14): max 2 subagents, target 1 (red-team) + main agent working in
parallel; nobody idle if avoidable.

### Role & constraints
- Never modifies product code (`lib/`, `test/`, `pubspec.yaml`, `example/`,
  `analysis_options.yaml`, `CHANGELOG.md`, `tool/`, `.github/`).
- Works exclusively under `.opencode/redteam/round-N/` (reports + fixtures).
- Never commits; never state-changing git. Findings go to the main agent,
  which triages and fix-forwards (CONVENTIONS.md history policy).

### Launch points (rounds)
- **R0** — prep: harness + fixture ladder + perf scaffold (RUNNING,
  `ses_d8b0d1afdffeLi91U9h0gku6RO`).
- **R1** — after Phase 1 spike commit (attack skeleton + config discovery).
- **R2** — after each Phase 3 rule commit group (attack gates as they land).
- **R3** — after Phase 4 (attack duplication gate + `.pqt-cache/`).
- **R4** — final acceptance after Phase 6 (full regression + perf re-run).

### Per-round protocol
1. Receive: current gate table, config schema, proven invocation facts,
   performance budgets (below).
2. Generate escalating attack suites (ladder below) as Dart fixtures +
   project-level probes; run `dart analyze` with the plugin; measure wall
   time; inspect for plugin-isolate crashes (diagnostics page / stderr),
   false positives/negatives, hangs, unbounded memory.
3. Report `.opencode/redteam/round-N/report.md`: attack | fixture | expected
   vs actual | verdict (BREAK/SLOW/PASS/PENDING-LIVE) | severity | repro.
4. Main agent triages → fix-forward commits → re-run round suite for
   verification. Round passes when all attacks PASS or carry documented,
   user-approved exceptions.

### Escalation ladder (increasingly messed-up)
1. **Syntax oddities**: empty functions; nested/local functions; generators;
   `async*`/`sync*`; extension members; enum/mixin members; records & patterns;
   switch expressions; null-aware chains; cascades; typedefs; extension types;
   factory/const/external constructors; getters/setters/operators.
2. **Source oddities**: BOM; mixed CRLF/LF; no trailing newline; zero-width,
   RTL-override, combining characters in identifiers/strings/comments; unicode
   identifiers; extreme line length; huge raw strings containing `//`, `/*`,
   doc-comment lookalikes; interpolation torture; misplaced `///`; `/** */`
   spanning declarations; comments between doc comment and declaration.
3. **Structural extremes**: ~1000-deep nesting; 10k-line files; 500-parameter
   functions; `f(g(h(...)))` chains 1000 deep; 1000-clause `&&`/`||` runs;
   1000-case switches; deep recursion; 500-member classes; inheritance
   diamonds; generic monstrosities; `dynamic`/`Never`/function-type soup.
4. **Project-level**: 500–5000 generated files for duplication+cache; cache
   deleted/corrupt/truncated/locked mid-write; read-only directories; non-UTF8
   bytes; symlinks/junctions; paths with spaces/unicode/`#`; case-only
   renames; minified single-line files; build_runner-style generated code;
   concurrent re-analysis after one-line edits.
5. **Performance budgets** (SLOW verdict if exceeded): example `dart analyze`
   ≤ 10 s; per-file overhead per gate ≤ 5 ms; cache build on 1000 files ≤ 30 s;
   incremental re-analysis after 1-line edit ≤ baseline + 1 s; no unbounded
   memory growth across 100 re-analyses.

## 4. Amendment B — Expanded metrics (research verdicts, 2026-12-14)

Research subagent report (partial, budget-capped) folded in. Overlap conclusion:
**the standard Dart linter has ZERO metric/complexity rules** — all gates below
are implemented by pqt_dart (none delegate except where noted). Third-party
prior art (NOT dependencies, noted for defaults cross-check): assay 0.2.0
(cognitive 15 strict / cyclomatic rec 15 strict 10 / max_nesting_depth /
max_parameters ~6 / function 60 file 600 / duplicated_code), dart_code_linter
4.4.5 DCM-fork (cyclomatic 20 / halstead-volume / maintainability-index /
maximum-nesting-level 5 / number-of-parameters 4 / LOC-SLOC), very_good_analysis
11.1.0 (bool params, TODO format, error-handling lints), solo_lints 0.4.0
(catch_without_check, ignore_failure_hides_bugs), crap4dart 0.32.0 (CRAP+coverage).
NOTE: pub.dev `dimension` is a Flutter CSS package, NOT a Dart metrics tool.

| New rule | Definition (verified unless noted) | Default | Overlap / delegation |
| --- | --- | --- | --- |
| `pqt_maintainability_index` | MI = 171 − 5.2·ln(V) − 0.23·G − 16.2·ln(SLOC+1), normalized ×100/171 → 0–100, per function. Bands: ≥85 highly maintainable, 65–85 moderate, <65 low (verified). Original 1995 paper not fetched — `ln(SLOC+1)` variant is community standard. | ≥ 40 (headroom decision; 65 = moderate-band floor; configurable) | None in standard linter. DCL implements it. |
| `pqt_class_cohesion` | LCOM4 (Hitz & Montazeri 1995): connected components of methods sharing instance-field access; 1 = fully cohesive. | ≤ 2 | None in standard linter or third-party tools found. |
| `pqt_response_for_class` | RFC (Chidamber & Kemerer 1994, textbook — NOT primary-verified this session): own methods + distinct methods called. | ≤ 50 (generous; empirical values unverified) | DCL has number-of-methods/weight-of-class (related, not RFC). |
| `pqt_flag_arguments` | bool parameters (positional + named) per function. | ≤ 1 | Standard lint `avoid_positional_boolean_parameters` exists but is in NEITHER core nor recommended set (optional) and covers positional only; ours adds named + count semantics. README notes the official lint. |
| `pqt_debt_markers` | TODO/FIXME/HACK/XXX comments per file. | ≤ 10 | No precedent threshold found (`flutter_style_todos` is format-only, VGA-enabled). Judgment default. |
| `pqt_await_in_loop` | `await` inside a loop body (for/for-in/while/do/await-for), function-local scope. | ≤ 0 | No standard lint; closest discussion dart-lang/linter#891. Message suggests Future.wait for independent iterations. |
| `pqt_swallowed_errors` | Delta over `empty_catches` (CORE+recommended): catch that is empty/comment-only, OR declares exception param never referenced with no rethrow/throw in body. | ≤ 0 | Delegates truly-empty catches to core `empty_catches`; ours adds comment-only + unused-param variants. `use_rethrow_when_possible` is recommended-set. |

Verified metric semantics for baseline rules (fold into implementations):
- **Cognitive complexity** (Sonar): flow break +1 (if/loops/catch/switch/
  labeled jumps/ternary); nesting +1 per enclosing block (if branches, loop
  bodies, catch bodies, switch cases nest; `try`/`finally` bodies do NOT);
  `else` +1; hybrid `else if` flat +1 NO nesting penalty; runs of IDENTICAL
  consecutive binary logical operators: +1 per run (`a&&b&&c`=+1, `a&&b||c`=+2);
  labeled break/continue +1; recursion increments (S3776) — parse-only impls
  miss self-recursion; we can resolve elements, so count it. Default 15
  (25 only for C/C++/ObjC — not applicable).
- **Cyclomatic** (assay Dart convention): start 1; +1 per if (incl. else-if,
  if-case, if-element), each loop kind, each case, each catch, each conditional
  expression, each `&&`/`||`/`??`. `else`/`default`/`finally` add nothing.
  Labeled jumps/recursion: unverified in assay — Sonar counts labeled jumps;
  DECISION: count labeled break/continue +1 (align with cognitive), document.
- **GitClear 2026** figures verified: cross-file calls −35%, duplication +81%,
  within-commit copy/paste +41%, error-masking +47%, churn +15%, legacy
  maintenance −74%, refactoring line-moves −70%. Statically measurable per-repo
  without git history: duplication, error-masking density, cross-file call
  connectivity (future gate candidate). Churn/legacy/refactor-trend need git
  history → out of plugin scope; optional `tool/` script someday.

Considered & deferred: DIT/NOC (mixins distort in Dart), Martin instability
(package-level, future), magic numbers (noisy, no precedent), cross-file reuse
proxy (future, GitClear-measurable), LCOM original pre-4 variant (LCOM4 chosen).

## 5. Repository layout

```
LICENSE                      # UPL-1.0, "Copyright (c) 2026 Velia Vito"
README.md
CHANGELOG.md                 # Keep a Changelog; 100% maintenance
pubspec.yaml                 # deps: analysis_server_plugin, analyzer, yaml, path, collection
                             # dev:  analyzer_testing, test_reflective_loader, test, lints
analysis_options.yaml        # include: package:lints/recommended.yaml
lib/main.dart                # required entry point (top-level `plugin`)
lib/src/pqt_plugin.dart      # registers all rules
lib/src/config.dart          # pqt_dart.yaml schema/defaults/validation
lib/src/rules/*.dart         # one file per rule
lib/src/support/             # token classification, line-map, fingerprint store, cache
example/                     # consumer fixture (dirty + clean) with plugins: entry
test/                        # reflective rule tests, config tests, cache tests, integration
tool/verify.dart             # one-shot format+analyze+test+integration runner
.github/workflows/ci.yml     # Linux+Windows: format, analyze, test, integration
.opencode/                   # session artifacts (PLAN/PROGRESS/NOTES/CONVENTIONS/redteam)
```

## 6. Execution phases (testing-driven: red → green → proof → commit)

- **Phase 0 — Reset & initialize.** DONE (directory was already empty;
  `git init -b main`; commit 1 = LICENSE + README, signed ea4d2f1).
- **Phase 1 — Integration spike.** DONE — all proof gates passed 2026-12-14
  (evidence in PROGRESS.md): pub get ✓; rule fires in `dart analyze` (plain,
  CI=1, --trust-plugins, --always-trust-plugins) ✓; relative `path: ../` ✓;
  warning severity → exit 2 (fatal-warnings default true), --no-fatal-warnings →
  0, error → 3, info → 0 ✓; `// ignore: pqt_dart/pqt_spike` leading+trailing ✓;
  RuleContext.package.root discovery ✓. Committed as feat(plugin) commit.
- **Phase 2 — Config.** NEXT. `pqt_dart.yaml`: paths/globs, per-gate
  enabled+limit, `checkPrivate`, doc-style expectations; defaults = gate
  tables (§2 + §4); validation errors surface as diagnostics (plugins can't
  print). Pure unit tests.
- **Phase 3 — Per-file gates, strict TDD** (golden `lint(offset, length)`
  fixtures first, watched failing, then green):
  - Commit: cognitive + nesting rules
  - Commit: functions gate (cyclomatic, argument count, statement count)
  - Commit: halstead volume + call nesting rules
  - Commit: delta-only doc comment + sloc rules
  - Commit: coupling rule
  - Commits: Amendment-B metrics (MI, cohesion, RFC, flag args, debt markers,
    await-in-loop, swallowed errors) — one commit per related group.
- **Phase 4 — Duplication.** Fingerprint store + `.pqt-cache/` + rescan +
  global-% gate. Tests: multi-file `newFile` fixtures, temp-dir cache tests
  (invalidation, corrupt-cache recovery, % math).
- **Phase 5 — Integration & CI hardening.** Dirty + clean example projects;
  subprocess `dart analyze` tests: dirty → non-zero with expected per-code
  counts; clean → exit 0; suppression proven; trust flags exercised.
  `tool/verify.dart` + GitHub Actions.
- **Phase 6 — Docs & acceptance.** README (setup, trust flags, config
  reference, FULL gate table incl. Amendment B, doc-lint delegation,
  `.pqt-cache` notes), dogfood run, CHANGELOG finalized, final evidence
  bundle.

Red-team rounds R0–R4 interleave per §3.

## 7. Testing & proof protocol ("proof, not hope")

1. Golden diagnostics per rule (exact offsets/lengths) + `assertNoDiagnostics`
   controls + boundary pairs (limit passes / limit+1 fails).
2. Edge matrix: else-if free nesting; hybrid else-if cognitive; ternary/`??`/
   logical runs; empty functions (Halstead n≥1); fluent chains = depth 1;
   raw-string `//` for SLOC; blank-line-between-doc rejection (probe-verified);
   private-function doc scope; getter/setter handling (config).
3. Teeth checks per phase: perturb a threshold once, show suite failing, revert.
4. Every commit pre-flight (scoped per CONVENTIONS.md): format → analyze
   (product code) → test (+ example integration where relevant) — output
   recorded in PROGRESS.md. Red never committed.
5. CI as standing proof: Linux + Windows re-runs everything.
6. Final acceptance evidence: `git log --oneline` (commit 1 = LICENSE+README,
   signed), full verify output, dirty/clean `dart analyze` runs, dogfood run,
   `dart pub deps` official-only tree, red-team final report.

## 8. Risks (contained)

- Plugin trust/CI-env behavior varies across SDK versions — spike pinned
  3.15-dev behavior (plain analyze loads plugins); README will document
  per-version invocation; `--never-trust-plugins` behavior to confirm.
- Analyzer version lockstep (14.7.0 ↔ SDK ≥3.13; we're 3.15-dev ✓) — pinned
  constraints; CI catches drift. Researcher notes 3.15-dev may eventually need
  analysis_server_plugin 0.3.27-dev/analyzer 14.8.0-dev — pin current, monitor.
- Plugin-isolate failures are silent — integration tests + analyzer
  diagnostics page during development. Spike compile error DID manifest as
  silent no-op — proves the risk is real; pre-commit `dart analyze lib` gates it.
- GPG signing blocks automated commits — long timeouts + user PIN; fallback
  passphrase available from user at runtime (never stored in repo).
- Metric defaults for new gates (MI 40, RFC 50, debt markers 10) are judgment
  calls without empirical Dart data — flag in README, tune via dogfood/red-team.

## 9. Completion plan & acceptance (v2.2, 2026-12-15)

Phases 1–5 DONE (29 commits, latest `5416bf2`). Plugin-death crisis closed:
root cause environmental (machine offline; plugin-entry prep needs network at
creation), half-built entries purged, re-prepped online — liveness oracle
re-proven (example/dirty = exactly 10 firings, exit 2; suite 332/332).
Remaining work is fixed in this order; evidence lands in PROGRESS.md and the
audit ledger `.opencode/AUDIT.md`.

### 9.1 Acceptance directives (user, 2026-12-15)

1. **Default-pass dogfood.** The repo's own gates must pass with ZERO
   firings on DEFAULT LIMITS: single-target analyze runs
   (`dart analyze --fatal-infos lib` + `... test` — multi-target
   invocations drop diagnostics on BOTH channels, see NOTES.md; no trust
   flags: stable auto-trusts). The committed raised limits
   (cognitive 30, cyclomatic 25, halstead 3000, MI 30, statement 50,
   coupling 30, cohesion 30, argument_count 7, duplication 128/35,
   `check_private: false`) are REJECTED as cheating — `pqt_dart.yaml`
   gets deleted and product code refactored (TDD batches, fix-forward
   commits) until default limits yield zero firings. SCOPE SETTING
   (user decision 2026-12-15): `paths: [lib]` is not a limit — it moves
   to a `pqt_dart:` section in `analysis_options.yaml` (the analyzer
   ignores unknown top-level sections; the plugin reads the section —
   commit df89f16), keeping test/ exempt (fixture-noise rationale in
   the old yaml comments stands). Campaign = lib-only firings. Scope
   note: example/dirty keeps firing exactly 10 and example/clean keeps
   exiting 0 — those are integration oracles, untouched by this
   directive.
2. **Test validity.** Every test must actually test: a real
   assertion/verification call present AND capable of going red under
   targeted mutation of the covered behavior. Tests that pass only by
   fiddling limits (config tuned to dodge the behavior under test) are
   broken tests → fix or replace. Dead tests are removed ONLY with
   recorded evidence: (a) body contains no assertion/verification call,
   or (b) the test stays green under mutation of the behavior it covers.
   No arbitrary removal.
3. **Spec double-verification.** Every metric formula and increment model
   re-checked against §2/§4 definitions; real divergences get
   fix-forward TDD commits (red watched first).
4. **Spec-conformance differential (red-team extension, user
   2026-12-15).** Spec-vs-impl mismatch IS a bug. Red team gains two
   attack classes: (a) **differential metric probes** — paired fixtures
   differing by exactly one construct must move the REPORTED metric by
   exactly the spec delta (adding one `if` → cyclomatic +1 exactly;
   plain `else`/`default`/`finally` → +0; each `&&`/`||`/`??` → +1;
   labeled break/continue → +1 per §4 DECISION; if-element → +1 per
   §4; …); (b) **test-truth audit** — tests that pass for the wrong
   reason (golden on the wrong node, boundary that never crosses,
   config that dodges the behavior under test, assertions that would
   pass if the rule were deleted) are bugs. Running sessions re-tasked;
   folded into every future surface.

### 9.2 Remaining sequence

- **A. Audit** — every lib function + every test vs spec; dead
  declarations / vacuous tests inventoried (ledger in `.opencode/AUDIT.md`).
- **B. Fix-forward** — audit findings + spec divergences, strict TDD
  (red state watched, then green), one commit per coherent finding.
- **C. Dead-test removal** — evidence recorded in the ledger first,
  then removal, then gate green.
- **D. Defaults campaign** — neutralize tuning yaml → measure firings →
  refactor in TDD batches → re-measure; iterate until zero.
- **E. Red-team rounds** — surface 8 (running), surface 9, batch-1
  backlog; adjudicate + fix-forward; iterate until a round finds zero
  NEW break-finds.
- **F. Phase 6 finalization** — CHANGELOG.md (once), PROGRESS.md
  phase-end rows, evidence bundle (git log, verify output, dirty/clean
  runs, default-pass dogfood run, `dart pub deps`, red-team final report).

Worker pipeline (user, 2026-12-15): two fix workers run in isolated git
worktrees under Temp\opencode and deliver patch proposals ONLY
(`.opencode/workers/<name>/`: PROPOSAL.md + incremental notes + final
patch + gate evidence). The main agent stays the SOLE writer and
commiter of the product tree: applies proposals fix-forward, re-runs
the gate, commits.

Commit rules unchanged (CONVENTIONS.md): Conventional Commits,
fix-forward only (no amend/rebase/squash), never commit red, gate =
format → analyze (single-target plain runs for `lib` and `test`) →
test;
commits from #12 onward with `git commit --no-gpg-sign` (user directive,
2026-12-15; global `commit.gpgsign` untouched).

## Amendment history

- **v2.2 (2026-12-15)**: Completion directives folded in (§9):
  default-pass dogfood acceptance (raised-limit tuning yaml rejected;
  refactor until zero firings on pure defaults), test-validity audit +
  evidence-only dead-test removal, spec double-verification of every
  measurement, red-team differential spec-conformance extension
  (directive 4: exact-delta probes + test-truth audit; spec-vs-impl
  mismatch = bug), two-worktree fix-worker pipeline, fixed remaining
  sequence A–F. Plugin-death root cause closed (environmental; entries
  purged + re-prepped online, liveness re-proven).
- **v2.1 (2026-12-14)**: Phase 1 spike PROVEN (severity/exit-code/suppression/
  root-discovery facts); Amendment B research verdicts folded in (§4: MI, LCOM4,
  RFC, flag args, debt markers, await-in-loop, swallowed errors with verified
  definitions + overlap audit); steady-state concurrency policy (≤2 subagents,
  target red-team + main agent parallel); LintCode severity/interpolation facts.
- **v2 (2026-12-14)**: Amendment A (red-team subagent, exclusive adversarial
  role, rounds, escalation ladder, perf budgets), Amendment B (expanded metrics
  research), session conventions (signed commits, CHANGELOG 100%, Conventional
  Commits, `.opencode/` artifacts, fix-forward history policy).
- **v1**: initial locked plan (delta-only docs, `.pqt-cache/` duplication,
  11 gates / 13 rules, phases 0–6, proof protocol).