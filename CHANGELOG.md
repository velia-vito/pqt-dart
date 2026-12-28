# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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

[Unreleased]: https://github.com/velia-vito/pqt-dart/compare/v1.0-rc...HEAD
[1.0.0-rc]: https://github.com/velia-vito/pqt-dart/releases/tag/v1.0-rc
