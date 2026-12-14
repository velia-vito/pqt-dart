# pqt_dart — Progress Board & Evidence Log

Resume checklist for a fresh session:
1. Read `.opencode/PLAN.md` (scope), this file (status), `.opencode/NOTES.md`
   (facts), `.opencode/CONVENTIONS.md` (binding process).
2. Check `.opencode/redteam/` for un-triaged findings.
3. `git log --oneline` — verify commit ledger below.
4. Resume at the first non-DONE phase.

## Phase board

| Phase | Status | Notes |
| --- | --- | --- |
| 0 — Reset & initialize | DONE | Directory was already empty. `git init -b main`. Commit 1 = LICENSE + README, signed ea4d2f1. |
| 1 — Integration spike | DONE | ALL proof gates passed (evidence below). Committed as feat(plugin) commit #3. |
| 2 — Config | NEXT | `pqt_dart.yaml` schema/defaults/validation + unit tests. |
| 3 — Per-file gates (TDD) | TODO | Includes Amendment-B metric commits (PLAN §4 verdicts). |
| 4 — Duplication + cache | TODO | |
| 5 — Integration & CI | TODO | |
| 6 — Docs & acceptance | TODO | |
| R0 red-team prep | RUNNING | `ses_d8b0d1afdffeLi91U9h0gku6RO` — harness + fixture ladder + perf scaffold under `.opencode/redteam/`. |
| R1 red team | TODO | Launch after Phase 1 commit (next main-agent action after commits land). |
| R2–R4 red team | TODO | Per PLAN §3. |
| Deep research (metrics/API) | DONE | Two researcher sessions; partial report folded into PLAN §4. Unverified items listed there (RFC primary source, Halstead Dart tokenization, MI 1995 paper, bool-flag precedent, TODO-density precedent, await-in-loop precedent). |

## Commit ledger

| # | Hash | Message | Evidence |
| --- | --- | --- | --- |
| 1 | ea4d2f1 (signed; originally fe2324a unsigned, amended with user PIN 2026-12-14 19:48 IST) | chore(repo): initialize repository with UPL-1.0 license and README | LICENSE (UPL-1.0 SPDX text) + README.md; `gpg: Good signature ... [ultimate]` |
| 2 | (pending) | chore(repo): add session artifacts, conventions, and changelog | .opencode/{PLAN,PROGRESS,NOTES,CONVENTIONS}.md + CHANGELOG.md + .gitignore |
| 3 | (pending) | feat(plugin): wire spike rule into dart analyze (phase-1 proof) | pubspec, lib/, example/, analysis_options.yaml + CHANGELOG entry |

History policy: never amend/rebase/squash to hide bugs (fix-forward only).
Authorized exception: signing the initial commit set at session start.

## Evidence log (commands + key output)

### 2026-12-14 — environment
- `dart --version` → `Dart SDK version: 3.15.0-253.0.dev (dev) (Sat Dec 12 16:08:35 2026 -0800) on "windows_x64"`.
- Directory empty; `git init -b main`. Identity: velia-vito.
- pub.dev API versions confirmed (NOTES.md table).

### 2026-12-14 — GPG incident + resolution
- First commit attempt FAILED: global `commit.gpgsign=true`; pinentry timed out.
- Interim repo-local override removed same day; user instruction: signing ON,
  user enters PIN, 1-hour commit timeouts, fallback passphrase offered in chat
  (never stored). Commit 1 amended to signed (ea4d2f1, Good signature).
- SESSION END TASK: revert timeout workarounds to defaults; record here.

### 2026-12-14 — Phase 1 spike artifacts
- `dart pub get` → 55 dependencies; example resolved too. Key versions in NOTES.md.
- Official docs fetched (writing_a_plugin/writing_rules/using_plugins/testing_rules).
- First example analyze runs: NO diagnostics — root cause: spike rule compile
  error (`LibraryElement.source` undefined) crashed the plugin isolate SILENTLY
  (risk confirmed real). Also `unnecessary_dev_dependency` warning (removed).
- Fixed: `libraryElement?.identifier`; dev-dep removed; `dart format` reformatted
  5 files (verify exit 0); LintCode upgraded to `severity: DiagnosticSeverity.WARNING`.

### 2026-12-14 — Phase 1 PROOF (all gates passed)
- Root `dart analyze`: 2 warnings (example fixtures), **exit=2**.
- example plain `dart analyze`: 2 warnings (bin/main.dart:3:3,
  bin/suppressed.dart:12:3), **exit=2** → fatal-warnings defaults true on 3.15-dev.
- example `CI=1`: fires. `--trust-plugins`: fires. `--always-trust-plugins`: fires.
  (Plugin loads on plain analyze without flags/CI on this SDK.)
- example `--no-fatal-warnings`: same 2 warnings, **exit=0**.
- Earlier info-severity runs: **exit=0** (info non-fatal); compile-error run:
  **exit=3** (errors fatal).
- Suppression PROVEN: `// ignore: pqt_dart/pqt_spike` leading + trailing both
  work; only unsuppressed `notSuppressed` reported.
- Relative plugin path `path: ../` WORKS.
- RuleContext probe (6 entries, `.opencode/spike-context.log`, gitignored):
  `package.root: X:\Projects\pqt-dart\example` for all example units;
  `currentUnit/definingUnit.file`, `allUnits`, `isInLibDir`,
  `isInTestDirectory`, `libraryElement.identifier` all populate.
  Root discovery DECISION: primary `context.package?.root.path`; fallback walk
  up from `currentUnit.file.path` to nearest pubspec.yaml/pqt_dart.yaml.
- PENDING confirmation: `--never-trust-plugins` (expect plugin NOT loaded) —
  run in pre-commit verification.

### Metrics research (2026-12-14, two researcher sessions)
- Verdicts folded into PLAN.md §4. Key: standard Dart linter has ZERO
  metric/complexity rules; `empty_catches` is CORE+recommended;
  `avoid_positional_boolean_parameters`/`avoid_print`/`avoid_catches_without_on_clauses`/
  `only_throw_errors` are optional (neither set); `use_rethrow_when_possible`
  recommended. GitClear 2026 figures verified. Third-party prior art: assay,
  dart_code_linter, very_good_analysis, solo_lints, crap4dart (not deps).
  `dimension` on pub.dev is NOT a Dart metrics tool (CSS package).

## Open questions
- User fragment "also for local AI, I mean something like" (2026-12-14) —
  interpretation unclear; possibly means "local tooling, not cloud AI".
  ASK the user before building anything AI-related.
- RESOLVED: relative `path:` works; trust-flag behavior pinned (see above).