# pqt_dart

Quality gates for Dart, delivered as an official [analyzer plugin](https://dart.dev/tools/plugins/writing-plugins).

`pqt_dart` registers complexity, coupling, cohesion, duplication, size, and
documentation gates as analyzer warning rules. They run on the analyzer's own
resolved AST, token stream, and element data — nothing the analyzer provides is
reimplemented. Diagnostics surface in IDEs and in `dart analyze`, and can be
suppressed per line with native `// ignore: pqt_dart/<code>` comments.

## Installation

Add a top-level `plugins:` section to the analyzed project's
`analysis_options.yaml`:

```yaml
plugins:
  pqt_dart: ^0.1.0        # from pub.dev, once published
```

For a local checkout (development):

```yaml
plugins:
  pqt_dart:
    path: ../pqt-dart     # relative or absolute; resolved by the analysis server
```

### Trust

On the Dart **stable** channel (3.14.x) `dart analyze` runs configured
plugins automatically — no flags needed. CI should simply run
`dart analyze --fatal-infos <dir>`, one target per invocation
(multi-target invocations with plugins can intermittently drop
diagnostics).

Newer/dev-channel analyzers gate plugin execution behind an explicit
trust decision (plugins execute code): IDEs prompt on first use; the CLI
offers `--trust-plugins` (trust for this run), `--always-trust-plugins`
(trust and remember) and `--never-trust-plugins` (plugins never run — the
fixture analysis stays clean without them). These flags are a usage error
on stable.

Plugin warnings make `dart analyze` exit with code 2 (warnings are fatal
by default).

## Gates

| Rule | Measures | Default |
| --- | --- | --- |
| `pqt_cognitive_complexity` | SonarSource-style cognitive complexity per function | ≤ 15 |
| `pqt_coupling` | distinct other class-like elements referenced per class (resolved elements) | ≤ 10 |
| `pqt_cyclomatic_complexity` | independent paths per function (incl. `??`, ternary, cases) | ≤ 10 |
| `pqt_argument_count` | parameters per function (positional + named; `@override` members exempt) | ≤ 5 |
| `pqt_statement_count` | statements per function | ≤ 40 |
| `pqt_halstead_volume` | Halstead volume V = N·log₂(n) per function | ≤ 1000 |
| `pqt_call_nesting` | call-argument nesting depth (`f(g(h(x)))` = 3; fluent chains = 1) | ≤ 4 |
| `pqt_nesting` | control-flow block depth; `else if` adds no level | ≤ 4 |
| `pqt_doc_comment` | doc-comment adjacency; existence for private/local named functions | any bad doc |
| `pqt_sloc` | lines of code per file (blank/comment-only lines excluded) | ≤ 1000 |
| `pqt_maintainability_index` | maintainability index — a HIGH index is good | ≥ 40 |
| `pqt_class_cohesion` | LCOM4 connected components per class | ≤ 2 |
| `pqt_response_for_class` | distinct methods a declaration responds to (own + called) | ≤ 50 |
| `pqt_flag_arguments` | boolean-typed parameters per function (`@override` members exempt) | ≤ 1 |
| `pqt_debt_markers` | debt-marker comments per file (TODO/FIXME/HACK/XXX, case-sensitive, word-boundary) | ≤ 10 |
| `pqt_await_in_loop` | awaits inside loops per function | ≤ 0 (any) |
| `pqt_swallowed_errors` | swallowed exceptions (empty catch) per function | ≤ 0 (any) |
| `pqt_duplication` | duplicated-token share per file (k-gram fingerprints, cross-file and in-file) | ≤ 5.0% |

Numeric gates fire when the metric EXCEEDS the limit — except
`pqt_maintainability_index`, where the gate fires BELOW the limit.
`pqt_await_in_loop`, `pqt_swallowed_errors` and `pqt_flag_arguments`
additionally accept `limit: 0` ("fire on any occurrence"); every other
numeric limit must be positive. `pqt_maintainability_index` bounds its
limit to 1..100 (the index runs from 0 to 100, so a larger limit could
never fire), and `pqt_duplication`'s `min_tokens` has a floor of 2 (a
1-token window would make every shared token a "duplicate").
`pqt_argument_count` and `pqt_flag_arguments` exempt `@override`
members — their signature is dictated by the supertype.

## Configuration

Two sources tune the gates (every key optional; partial overrides merge onto
the defaults). If both exist, `pqt_dart.yaml` wins:

1. **`pqt_dart.yaml`** at the analyzed project's root — the dedicated config
   file:

   ```yaml
   paths:            # scope selectors: the files the gates apply to
     - lib
   exclude:          # applied after paths
     - '**/*.g.dart'
   gates:
     cognitive:      # numeric gates accept: enabled (bool), limit (int)
       limit: 20
     doc_comment:    # accepts: enabled, check_private (bool, default true)
       check_private: false
     duplication:    # accepts: enabled, limit_percent (num 0..100), min_tokens (int >= 2)
       limit_percent: 2.5
       min_tokens: 70
   ```

2. **The `pqt_dart:` section of `analysis_options.yaml`** at the project
   root — the same schema. The analyzer ignores unknown top-level sections,
   so the section coexists with the `plugins:` wiring:

   ```yaml
   plugins:
     pqt_dart:
       path: ../pqt-dart
   pqt_dart:
     gates:
       cognitive:
         limit: 20
   ```

   Only the root file is read: a `pqt_dart` section inside an `include:`-ed
   file is not resolved.

* Gate keys omit the `pqt_` prefix (diagnostic codes keep it:
  `// ignore: pqt_dart/pqt_cognitive_complexity`).
* **Scope**: a wildcard-free `paths`/`exclude` pattern is a
  segment-boundary path prefix (`lib` selects `lib/**` but never `libx/`);
  a pattern containing `*` or `?` is a segment-wise glob (`**` spans
  segments). Patterns match the path relative to the project root
  (case-sensitive). A library is in scope when its DEFINING file matches —
  parts follow their defining unit. In scope = selected by `paths` (when
  non-empty) AND not excluded. Out-of-scope files are skipped entirely.
* Malformed configuration (bad YAML, wrong types, out-of-range values,
  unknown keys) surfaces as a `pqt_config_error` diagnostic — plugins
  cannot print, so validation errors are reported through the analyzer.

### The `.pqt-cache/` directory

The duplication gate fingerprints every analyzed file (token k-grams, keyed
by content hash) and stores the entries in `.pqt-cache/` at the project
root — that is what makes cross-file clone detection possible without
re-tokenizing unchanged files. Add `.pqt-cache/` to your `.gitignore`. The
store is self-healing: corrupt entries are dropped, deleted files lose
their entries, and changed files are re-tokenized with a parse-only pass.
Writes are atomic (temp file + rename) and degrade safely to in-memory-only
when the cache cannot be written.

## Documentation delegation

`pqt_doc_comment` is delta-only:

* existence of public-member docs → enable `public_member_api_docs`
* doc comment style (`///` vs `/** */`) → enable `slash_for_doc_comments`

(both are official Dart lints; `slash_for_doc_comments` is in the recommended
set, `public_member_api_docs` is opt-in.)

## License

UPL-1.0. See [LICENSE](LICENSE). Copyright (c) 2026 Velia Vito.
