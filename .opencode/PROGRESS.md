# pqt_dart — Progress Board

Resume: 1) read this file + `.opencode/PLAN.md` (frozen scope),
`.opencode/NOTES.md` (verified facts), `.opencode/CONVENTIONS.md` (frozen —
the operating rules below supersede it where they conflict). 2) Check
`.opencode/redteam/` for un-triaged findings. 3) `git log --oneline` vs the
ledger. 4) Resume at the first non-DONE phase.

## Current state (2026-12-14, end of Phase 2)
- DONE: unified config layer (PqtConfig / ConfigStore / pqtConfigFor) + 3
  rules (cognitive, nesting, argument_count) — 70/70 tests green, analyze
  clean, commit #3.
- EXACT NEXT STEP: Phase-3 TDD for `pqt_cyclomatic_complexity` +
  `pqt_statement_count` (PLAN §6 functions-gate group), then halstead +
  call_nesting → doc_comment + sloc → coupling → Amendment-B groups.
- After each rule commit: launch its background red-team (rules below) and
  immediately start the next rule.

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
- Commits: GPG-signed (pinentry popup; ~1h timeout), Conventional Commits;
  never amend/rebase/squash — fix-forward only. Pre-flight:
  `dart format lib test example` → `dart analyze --fatal-infos lib test` →
  `dart test`; never commit a red state.

## Phase board

| Phase | Status |
| --- | --- |
| 0 — init | DONE (ea4d2f1) |
| 1 — spike | DONE — proof compressed below; details in NOTES.md |
| 2 — config | DONE — commit #3 |
| 3 — per-file gates (TDD) | IN PROGRESS — cognitive/nesting/argument_count done (commit #3); remaining: cyclomatic + statement_count → halstead + call_nesting → doc_comment + sloc → coupling → Amendment-B groups (PLAN §6) |
| 4 — duplication + cache | TODO |
| 5 — integration & CI | TODO |
| 6 — docs & acceptance (+ CHANGELOG finalization) | TODO |

## Commit ledger

| # | Hash | Message |
| --- | --- | --- |
| 1 | ea4d2f1 (signed) | chore(repo): initialize repository with UPL-1.0 license and README |
| 2 | 6e5096a (signed) | chore(repo): add session artifacts, conventions, and changelog |
| 3 | (this commit — hash recorded in next ledger update) | feat(plugin): unified config and first three quality rules |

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
- User fragment "also for local AI, I mean something like" — unclear; ask
  before building anything AI-related.