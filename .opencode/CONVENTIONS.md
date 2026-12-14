# pqt_dart — Session Conventions

These conventions are binding for every session working on this repository.

## Commit messages (standardized format)

Conventional Commits, lowercase imperative summary ≤ 72 chars:

```
<type>(<scope>): <summary>

<body: why + what, wrapped at ~72 cols. Reference evidence/decisions.>
```

- **Types**: `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `chore`, `ci`.
- **Scopes**: `repo`, `plugin`, `config`, `rules/<gate>`, `duplication`,
  `cache`, `docs`, `ci`, `example`.
- Examples:
  - `feat(rules): add SonarSource cognitive complexity gate`
  - `test(rules): golden diagnostics for nesting edge matrix`
  - `fix(duplication): heal corrupt .pqt-cache instead of crashing`
  - `chore(repo): add session notes and changelog`

## History policy (binding)

- **Never retroactively erase bugs.** No amending, rebasing, or squashing to
  hide or clean up mistakes. A buggy commit stays in history; the fix is a
  NEW commit that references it. (Exception explicitly authorized by the user:
  signing the initial commit set at session start.)
- Every commit must pass, with output recorded in `.opencode/PROGRESS.md`:
  `dart format --set-exit-if-changed lib test tool example` →
  `dart analyze --fatal-infos lib test tool` → `dart test` (and example
  integration where relevant). Red states are never committed. NOTE:
  `example/` dirty fixtures intentionally violate gates (they are evidence) —
  exempt from the analyze scope; record expected exit codes in PROGRESS.md
  instead. NEVER run repo-wide format/analyze over `.opencode/` (red-team
  territory).
- **CHANGELOG.md is updated in the same commit** as any user-visible change.
  100% maintenance is mandatory.

## Git / signing

- Commit signing is ON (global `commit.gpgsign=true` in `~/.gitconfig`).
- The user enters the GPG PIN via the pinentry popup; commit commands must use
  a long timeout (up to 1 hour) so the popup does not time out.
- If pinentry fails outright, the user has offered a fallback passphrase in
  chat — do NOT store it in any file; ask for it again at runtime if needed.
- At the end of the session, revert any timeout/workaround edits to defaults
  and record the reset in `.opencode/PROGRESS.md`.

## Artifacts

- ALL session notes, plans, progress, research, and red-team artifacts live
  under `.opencode/` in the repository root and are committed:
  - `.opencode/PLAN.md` — the master plan (source of truth for scope).
  - `.opencode/PROGRESS.md` — phase board, evidence log, commit ledger.
  - `.opencode/NOTES.md` — verified API/environment facts.
  - `.opencode/CONVENTIONS.md` — this file.
  - `.opencode/redteam/round-N/` — adversarial test reports + fixtures.
- `.pqt-cache/` (duplication cache) stays gitignored.

## Testing discipline

- Strict TDD per rule: golden `lint(offset, length)` fixtures written first,
  watched failing, then implemented green (per official `analyzer_testing`
  harness: `AnalysisRuleTest` + `@reflectiveTest`).
- Boundary pairs for every numeric gate (limit passes / limit+1 fails).
- Teeth check per phase: deliberately perturb a threshold once, show the suite
  failing, revert — proving the tests detect regressions.