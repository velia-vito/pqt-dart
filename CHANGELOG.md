# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `pqt_class_sloc` gate (default limit 300).
- `pqt_sync_in_async` and `pqt_unawaited_dependency` async safety gates
  backed by `lib/src/support/async_analysis.dart` (default limit 0).
- `pqt_magic_numbers` (default limit 0) and `pqt_ignore_budget` (default
  limit 3, `pqt_only: true`).
- Optional `positional_limit` and `named_limit` config overrides on
  `argument_count` and `flag_arguments`.
- Dart 3.13 `PrimaryConstructorDeclaration` support in `function_gate` and
  `function_scope`.

### Changed

- `pqt_duplication` reports only duplication that can be removed. Code that
  Dart, a supertype or a framework dictates (data-type members, bodiless
  members, `@override` signatures) is never compared, and straight-line code
  matches only when identifiers are renamed consistently. Repeated control
  flow still matches whatever the identifiers (fingerprint v5).
- `pqt_magic_numbers` and `pqt_sync_in_async` no longer measure test files
  (`test/`, `integration_test/`, `test_driver/`).
- `pqt_await_in_loop` counts only loops whose steps might be independent, and
  no longer measures test files.
- `pqt_argument_count` and `pqt_flag_arguments` no longer count named
  parameters that only fill a field, and leave `copyWith` out.
- `pqt_coupling` no longer counts Flutter's types, and counts a sealed type
  once together with its cases.
- `pqt_class_cohesion` leaves out overrides that touch nothing of the
  declaration, and lets extensions of the same library connect members.
- `pqt_unawaited_dependency` accepts code that only reads the same state while a
  kept `Future` runs, if that is awaited further down.
- `pqt_swallowed_errors` accepts an empty clause that names one certain
  exception and explains itself in a comment.
- `pqt_cyclomatic_complexity` (and with it `pqt_maintainability_index`) counts
  a switch over an enum or a sealed type as one decision, plus one per guard.
- `pqt_coupling` no longer counts any type of the Dart SDK, as it already did
  for `dart:core` and Flutter.
- `pqt_call_nesting` adds no level for the pieces of a widget tree.
- `pqt_class_cohesion` leaves out properties: getters and setters that touch a
  single field and nothing else.
- `pqt_swallowed_errors` accepts an explained catch of everything around a
  browser's promise.
- `pqt_await_in_loop` advises batches where a loop can have many steps.

### Fixed

- `pqt_coupling`: no longer counts `Future` and `Stream`, which `dart:core`
  re-exports.
- `pqt_class_cohesion`: assigning to an own setter connects the two members,
  and members without a body are no longer components of their own.
- `pqt_duplication`: full-scope cold discovery, same-session pruning of
  deleted/out-of-scope files, persistence of rescanned entries to disk, and
  skipping uniform repetitive declaration/list windows (fingerprint v3).
- `pqt_config_error`: per-package report latch instead of process-global.
- `pqt_doc_comment`: exempt inline closure, `GenericFunctionType`, and
  `@override` method parameters while keeping private declarations required.
- `pqt_cognitive_complexity`: plain `else` adds flat +1 per SonarSource.
- `pqt_class_cohesion`: exclude synthetic getter/setter fields and add
  method-to-method call edges for true LCOM4.
- `pqt_halstead_volume`: align `N` and `n` (exclude punctuation/non-operators
  from both).
- `pqt_await_in_loop`: exclude once-per-loop `for-in` iterables and C-style
  `for` initializers.
- Citations [3], [7], and [16] in `README.md` / `lib/src/config.dart`, plus
  misplaced `codeLineCount` doc comment in `function_metrics.dart`.
- `pqt_argument_count` and `pqt_flag_arguments`: a named parameter that an
  initializer stores in a private field (`: _x = x`) only fills a field too.
- `pqt_await_in_loop`: loops in which the last answer wins have to run in order.
- `pqt_await_in_loop`: a call for its effect is still one with `.timeout(limit)`
  or `.toDart` behind it.
- `pqt_unawaited_dependency`: `await future.timeout(limit)` awaits the future.

## [1.0.0-rc] - 2026-12-29

### Added

- Analyzer plugin (`pqt_dart`) implementing 18 quality gates
  (`pqt_cognitive_complexity`, `pqt_coupling`, `pqt_cyclomatic_complexity`,
  `pqt_argument_count`, `pqt_statement_count`, `pqt_halstead_volume`,
  `pqt_call_nesting`, `pqt_nesting`, `pqt_doc_comment`, `pqt_sloc`,
  `pqt_maintainability_index`, `pqt_class_cohesion`,
  `pqt_response_for_class`, `pqt_flag_arguments`, `pqt_debt_markers`,
  `pqt_await_in_loop`, `pqt_swallowed_errors`, `pqt_duplication`) plus the
  `pqt_config_error` infrastructure diagnostic.
- Config loading and validation from either `pqt_dart.yaml` or the
  `pqt_dart:` section of `analysis_options.yaml`, including `paths`/`exclude`
  prefix and glob scoping.
- Persistent parse-only `.pqt-cache/` fingerprint store (format v2) for
  cross-file duplication detection with counterpart file reporting.
- Shared rule scaffolding (`rule_scaffold.dart`, `class_gate.dart`,
  `function_gate.dart`) and `tool/verify.dart` gate runner.
- `example/clean` and `example/dirty` consumer fixtures with subprocess
  integration tests and differential metric test suites.
- Repository initialization: UPL-1.0 `LICENSE` and `README.md`.

### Changed

- Refactored rule implementations and plugin registration to pass all 18
  gates on `lib/` at unmodified product defaults (0 findings, 0
  `// ignore:` suppressions).
- Documented researched source citations for every gate default in
  `lib/src/config.dart` and `README.md`.

### Fixed

- Placed `// ignore: pqt_dart/pqt_await_in_loop` on the `await` line inside
  `example/dirty/lib/dirty.dart` so the integration fixture again verifies
  line-level suppression (10 expected warnings).

[Unreleased]: https://github.com/velia-vito/pqt-dart/compare/v1.0.0-rc.1...HEAD
[1.0.0-rc]: https://github.com/velia-vito/pqt-dart/releases/tag/v1.0.0-rc.1
