# pqt_dart — Progress Board

Resume: 1) read this file + `.opencode/PLAN.md` (frozen scope),
`.opencode/NOTES.md` (verified facts), `.opencode/CONVENTIONS.md` (frozen —
the operating rules below supersede it where they conflict). 2) Check
`.opencode/redteam/` for un-triaged findings. 3) `git log --oneline` vs the
ledger. 4) Resume at the first non-DONE phase.

## Current state (2026-12-15, Phase 5 DONE + scope feature DONE; surface 7 RUNNING)
- DONE: 24 commits (see ledger) — 17 gates + config-error rule + Phase 4
  (89e1441) + fix-forward ebe1050 (cohesion bare reads) + Phase 5
  (a29e73f example restructure; 2984984 integration suite + verify
  runner + CI) + the paths/exclude scope feature (cb990d2 matcher +
  c2b9bcb wiring: every gate now honors the config scope keys —
  closes the cross-cutting gap; semantics in config.dart docstring +
  NOTES DECISION). 330/330 tests green; format/analyze clean. Commits
  from #12 on are UNSIGNED (user directive 2026-12-15).
  Red-team status: coupling 5+5b CLOSED (0 breaks); surface 6 CLOSED
  (8/8 MATCH + 1 BREAK fixed: ebe1050; carried untested: MI == limit
  boundary, RFC static/inherited/extension calls — schedule later).
  Surface 7 (flag_arguments + debt_markers) RUNNING against snapshot
  2984984. Queued: surface 8 (await_in_loop + swallowed_errors +
  zero-limit config), surface 9 (duplication + cache). Batch-1 rules
  STILL unattacked: cognitive, nesting, argument_count,
  statement_count, call_nesting, config_error. NOTE: the scope feature
  (c2b9bcb) postdates the snapshot — surface 8/9 agents must be told
  the snapshot they attack (do NOT refresh mid-attack).
- EXACT NEXT STEP: adjudicate surface 7 when it returns (FINDINGS.md
  integrity check + fix-forward real breaks), then launch surface 8
  (AFTER refreshing the snapshot to c2b9bcb — never mid-attack), then
  surface 9; afterwards the batch-1 backlog surfaces. Red-team
  iteration loop (user directive): rounds attack the latest committed
  snapshot until a round finds NO new breaks; ONE surface per session
  (~20-call budget); mission = BREAK the tool; red-team records +
  moves on, NEVER diagnoses; main agent adjudicates + fix-forwards.
  APPEND-ONLY on FINDINGS.md (standing mitigation). After surface 9:
  Phase 6 (README, dogfood, CHANGELOG, evidence bundle).
- Snapshot worktree (temp\opencode\pqt-snapshot) is at 2984984;
  refresh to c2b9bcb only between surfaces (no red-team mid-attack).

## Operating rules (user directive 2026-12-14 — supersedes CONVENTIONS.md)
- Main agent = SOLE writer to lib/, test/, example/, root configs, git.
- Red-team subagents: fixtures + reports ONLY under `.opencode/redteam/
  <scope>/` (or temp); may run `dart analyze` against fixtures; NEVER touch
  product code, test/, example/, .gitignore, or git.
- Pipelined red-team: after committing a rule → spawn ONE background
  red-team for it → immediately start the next rule; when the next rule
  finishes, check the red-team result: break/hang/regression → fix-forward
  (tests + new signed commit) before proceeding; clean → launch the next
  red-team. No R0 prep; red-team only once real rules exist.
- No ceremonial teeth checks (TDD red→green suffices). CHANGELOG.md updated
  ONCE in Phase 6. Bookkeeping minimal: PLAN/CONVENTIONS frozen; NOTES.md =
  one bullet per verified gotcha; this file updated only at phase ends /
  before stopping.
- Commits: Conventional Commits; never amend/rebase/squash — fix-forward
  only. Pre-flight:
  `dart format lib test example` → `dart analyze --fatal-infos lib test` →
  `dart test`; never commit a red state. USER DIRECTIVE 2026-12-15:
  commits from #12 on are UNSIGNED (`git commit --no-gpg-sign`; global
  `commit.gpgsign=true` stays untouched — do not edit git config).
  Commits 1-11 remain signed.

## Phase board

| Phase | Status |
| --- | --- |
| 0 — init | DONE (ea4d2f1) |
| 1 — spike | DONE — proof compressed below; details in NOTES.md |
| 2 — config | DONE — commit #3 |
| 3 — per-file gates (TDD) | DONE (implementation) — batch-1 rules + all 5 Amendment-B groups committed (through 40bee17); red-team coverage: coupling CLOSED (0 breaks), MI/cohesion/RFC re-launched (surface 6), flag/debt/await/swallowed queued (surfaces 7/8), batch-1 remainder unattacked |
| 4 — duplication + cache | DONE (implementation, 89e1441) — fingerprint store + `.pqt-cache/` + parse-only rescan + %-gate; 301/301; red-team queued (surface 9) |
| 5 — integration & CI | DONE (a29e73f + 2984984) — dirty+clean example projects (spike fixture removed), subprocess analyze suite (dirty exit 2 + exact 10-code map + suppression proof; clean exit 0; --never-trust-plugins silence; --always-trust parity), tool/verify.dart, CI ubuntu+windows; suite 306/306 |
| 6 — docs & acceptance (+ CHANGELOG finalization) | TODO |

## Commit ledger

| # | Hash | Message |
| --- | --- | --- |
| 1 | ea4d2f1 (signed) | chore(repo): initialize repository with UPL-1.0 license and README |
| 2 | 6e5096a (signed) | chore(repo): add session artifacts, conventions, and changelog |
| 3 | 085d256 (signed) | feat(plugin): unified config and first three quality rules |
| 4 | 1c85a09 (signed) | feat(rules): cyclomatic complexity and statement count gates |
| 5 | 10d3a15 (signed) | feat(rules): halstead volume and call nesting gates |
| 6 | 7b95deb (signed) | fix(rules): halstead walk starts at first code token |
| 7 | db6f216 (signed) | test(config): make cache invalidation mtime-deterministic |
| 8 | e77f64b (signed) | feat(rules): doc comment and sloc gates |
| 9 | cca9654 (signed) | feat(rules): coupling gate |
| 10 | 0185451 (signed) | fix(rules): measure standalone function expressions |
| 11 | e42d7d3 (signed) | feat(rules): surface config errors as diagnostics |
| 12 | a3827de (unsigned) | refactor(rules): extract shared function-metric helpers |
| 13 | 16b77ac (unsigned) | feat(rules/maintainability_index): add maintainability index gate |
| 14 | 58d34b4 (unsigned) | docs(rules): correct errorRange comments in five rules |
| 15 | 75c320c (unsigned) | feat(rules): add class_cohesion and response_for_class gates |
| 16 | f157130 (unsigned) | feat(rules/flag_arguments): add boolean-parameter gate |
| 17 | fd0d098 (unsigned) | feat(rules/debt_markers): add per-file debt-marker gate |
| 18 | 40bee17 (unsigned) | feat(rules): add await_in_loop and swallowed_errors gates |
| 19 | 89e1441 (unsigned) | feat(rules): add duplication gate with fingerprint cache |
| 20 | ebe1050 (unsigned) | fix(rules): count bare instance-field reads as cohesion accesses |
| 21 | a29e73f (unsigned) | feat(example): replace spike fixture with dirty + clean consumer projects |
| 22 | 2984984 (unsigned) | test(integration): add subprocess analyze proof, verify runner and CI |
| 23 | cb990d2 (unsigned) | feat(support): add scope pattern matcher for paths/exclude |
| 24 | c2b9bcb (unsigned) | feat(rules): enforce paths/exclude scope in every gate |

History policy: never amend/rebase/squash to hide bugs (fix-forward only).

## Incident log

### 2026-12-14 parallel-writer collision — RESOLVED
A third actor (NOT the red-team subagent) wrote a competing implementation
into the working tree (18:22:35 uniform batch + 19:50 incremental): deleted
spike files, overwrote config_test/.gitignore/main.dart, added config_store,
pqt_config_access, cognitive/nesting rules + tests, example fixture. Per
user directive: R0 stopped; the parallel architecture was verified sound
against PLAN §2/§6 and SALVAGED; unified PqtConfig API; main agent
implemented argument_count_rule from the parallel test spec; fixed two
invalid fixtures (NOTES gotchas: `[...]`+`{...}` mixing illegal;
non-nullable optional positional needs a default); `.opencode/` un-ignored.
Containment rules above prevent recurrence.

### 2026-12-14 GPG incident — RESOLVED
pinentry timed out on the first commit; interim override removed same day;
commit 1 amended to signed at the user's PIN. SESSION-END TASK: revert
timeout workarounds to defaults; record here.

## Phase-1 spike proof (compressed; facts in NOTES.md)
Plugin loads under plain `dart analyze` on 3.15-dev (no flags/CI); warnings
exit 2 (`--fatal-warnings` defaults true), `--no-fatal-warnings` → 0; errors
exit 3; `// ignore: pqt_dart/<code>` leading + trailing works; relative
`path: ../` works; `context.package.root` = analyzed package root; plugin
compile error = SILENT no-op (always `dart analyze lib` before committing).

## Open questions
- (none — user answered "ignore it" to the local-AI fragment, 2026-12-15)