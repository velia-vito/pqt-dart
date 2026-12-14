# pqt_dart

Quality gates for Dart, delivered as an official [analyzer plugin](https://dart.dev/tools/plugins/writing-plugins).

`pqt_dart` registers complexity, coupling, cohesion, size, duplication, and
documentation gates as analyzer warning rules. They run on the analyzer's own
resolved AST, token stream, and element data — nothing the analyzer provides is
reimplemented. Diagnostics surface in IDEs and in `dart analyze`, and can be
suppressed per line with native `// ignore: pqt_dart/<code>` comments.

## Gates

| Rule | Check | Default |
| --- | --- | --- |
| `pqt_cognitive_complexity` | SonarSource cognitive complexity per function | ≤ 15 |
| `pqt_coupling` | distinct other class-like elements per class (resolved elements) | ≤ 10 |
| `pqt_cyclomatic_complexity` | independent paths per function (incl. `??`, ternary, cases) | ≤ 10 |
| `pqt_argument_count` | positional + named args per function | ≤ 5 |
| `pqt_statement_count` | statements per function | ≤ 40 |
| `pqt_halstead_volume` | V = N·log₂(n) from the token stream | ≤ 1000 |
| `pqt_call_nesting` | call-argument nesting depth (`f(g(h(x)))` = 3; fluent chains = 1) | ≤ 4 |
| `pqt_nesting` | control-flow block depth; `else if` adds no level | ≤ 4 |
| `pqt_doc_comment` | doc comment adjacency for named functions; existence for private/local named functions | any bad doc |
| `pqt_sloc` | lines of code per file (blanks/comment-only lines excluded) | ≤ 1000 |
| `pqt_duplication` | global duplicated-token share across the codebase | ≤ 5.0% |

All limits are configurable via `pqt_dart.yaml` at the analyzed project root.

## Documentation delegation

`pqt_doc_comment` is delta-only:

* existence of public-member docs → enable `public_member_api_docs`
* doc comment style (`///` vs `/** */`) → enable `slash_for_doc_comments`

(both are official Dart lints; `slash_for_doc_comments` is in the recommended
set, `public_member_api_docs` is opt-in.)

## Installation

Add to the analyzed project's `analysis_options.yaml`:

```yaml
analyzer:
  plugins:
    - pqt_dart
```

With a path dependency during development:

```yaml
analyzer:
  plugins:
    - path: ../pqt-dart
```

See the full configuration reference in the repository docs once the project
reaches its first release.

## License

UPL-1.0. See [LICENSE](LICENSE). Copyright (c) 2026 Velia Vito.