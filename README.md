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
  pqt_dart: ^1.0.0-rc     # from pub.dev, once published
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

Plugin warnings make `dart analyze` exit non-zero (code 2 for warnings,
which are fatal by default).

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
| `pqt_class_sloc` | lines of code per class-like declaration | ≤ 300 |
| `pqt_maintainability_index` | maintainability index — a HIGH index is good | ≥ 40 |
| `pqt_class_cohesion` | LCOM4 connected components per class (fields + method calls) | ≤ 2 |
| `pqt_response_for_class` | distinct methods a declaration responds to (own + called) | ≤ 50 |
| `pqt_flag_arguments` | boolean-typed parameters per function (`@override` members exempt) | ≤ 1 |
| `pqt_debt_markers` | debt-marker comments per file (TODO/FIXME/HACK/XXX, case-sensitive, word-boundary) | ≤ 10 |
| `pqt_ignore_budget` | inline `// ignore:` directives per file (`pqt_only: true` by default) | ≤ 3 |
| `pqt_magic_numbers` | unnamed non-trivial numeric literals per function | ≤ 0 |
| `pqt_await_in_loop` | awaits inside loops per function (loop headers excluded) | ≤ 0 (any) |
| `pqt_sync_in_async` | blocking sync `dart:io` calls inside `async` functions | ≤ 0 (any) |
| `pqt_unawaited_dependency` | unawaited `Future` calls in sync code or before dependent statements | ≤ 0 (any) |
| `pqt_swallowed_errors` | swallowed exceptions (empty catch) per function | ≤ 0 (any) |
| `pqt_duplication` | removable duplicated-token share per file (k-gram fingerprints, cross-file and in-file) | ≤ 5.0% |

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

## Rule reference

Every rule below documents what it measures, its YAML options, and why the
default sits where it does. Where an external standard exists, the default
is anchored to a published source (see [References](#references)); where it
does not, the section says so plainly instead of inventing a citation.

### `pqt_cognitive_complexity` — default 15

SonarSource-style cognitive complexity per function: each control-flow
break (`if`, loop, `switch`, `catch`, ternary, `when`-guard) costs +1 plus
its nesting depth; each `else if`, plain `else`, labeled `break`/`continue`,
recursion, and each maximal run of identical binary logical operators costs
a flat +1. Closures fold into the enclosing named function; nested named
functions are measured independently.

Options: `enabled`, `limit`.

```yaml
gates:
  cognitive:
    enabled: true
    limit: 15
```

Rationale: G. Ann Campbell (the metric's author) chose 15 empirically —
she borrowed McCabe's 10, found it "noisy" in practice, and landed on 15
(25 for C/C++, where pointer arithmetic inflates scores). See the SonarSource
cognitive-complexity whitepaper and the official thread on S3776's default
value [1][2].

### `pqt_coupling` — default 10

Per class-like declaration, the number of distinct OTHER class-like elements
it references, via resolved elements: every `NamedType`, instance creation,
dot shorthand, and extension `on` type. Member bodies and nested functions
count toward the enclosing declaration.

What comes with the platform does not count: every `dart:` library and Flutter
(`flutter`, `flutter_test`, `material_ui`, `cupertino_ui`). A `build` method
names a type for every row, gap and text, and an adapter for a browser one for
every kind of JavaScript value, which says nothing about how much of the project
the class depends on. A sealed type counts once together with its cases, because
Dart asks for all of them wherever the type is taken apart.

Options: `enabled`, `limit`.

```yaml
gates:
  coupling:
    enabled: true
    limit: 10
```

Rationale: Microsoft's code-metrics documentation quoting Shatnawi 2010
(citation key S2010) cites the published optimum "CBO = 9" [3]; 10 is the
nearest published round value. Honest note: pqt counts resolved type
references, which is not byte-identical to SonarQube's CBO — the anchor is
the published threshold band, not the counting recipe.

### `pqt_cyclomatic_complexity` — default 10

McCabe cyclomatic complexity: 1 + the number of decisions. Each `if`
(every `else if` is its own `if`), each loop kind, each `case` label, each
`catch`, each ternary, each `&&`/`||` occurrence, each `??`, and each
switch-expression arm adds +1; plain `else`, `default`, `finally` and `??=`
add nothing. A switch over an enum or a sealed type is one decision, plus one
per guarded arm: Dart asks for an arm per value, and McCabe himself excepts a
selection of independent cases from the limit [4]. Closures fold into the
enclosing named function; nested named functions measure independently.

Options: `enabled`, `limit`.

```yaml
gates:
  cyclomatic_complexity:
    enabled: true
    limit: 10
```

Rationale: McCabe's original 1976 measure [4]; the NASA/PROMISE and ICAI
2026 tables both use 10 — the strict end of the published 10–20 spread
[5]. JetBrains' own guidance calls the threshold subjective and
team-dependent [6]; 10 is the conservative published anchor.

### `pqt_argument_count` — default 5

Total formal-parameter count — required, optional positional and named.
Getters and setters never report. `@override` members are exempt: an
override's parameter list is dictated by the base-class signature, so
gating it would demand an API change the override cannot make alone. Named
parameters that only fill a field (`this.x`, `super.x`, or `: _x = x` for a
private one) do not count, and
`copyWith` is exempt: a data type or a widget has one per field, each named
where it is given. Positional ones count, since their order can be mixed up.
Every function expression is measured on its own parameters, wherever it appears.

Options: `enabled`, `limit`, optional `positional_limit`, optional `named_limit`.

When neither `positional_limit` nor `named_limit` is set, total parameters
(positional + named) are compared against `limit`. Primary constructors
(Dart 3.13+) are measured alongside ordinary constructors.

```yaml
gates:
  argument_count:
    enabled: true
    limit: 5
    # Optional split overrides:
    # positional_limit: 5
    # named_limit: 10
```

Rationale: the ICAI 2026 threshold table gives 5 as the general
argument-count threshold (student projects use a stricter 4) [5]. Rice,
Aftandilian, Jaspan, Johnston, Pradel & Arroyo-Paredes (OOPSLA 2017,
"Detecting Argument Selection Defects") report a marked rise in defects
past five arguments [7], directly supporting the default of 5. Stricter
published defaults exist (ESLint's `max-params` default 3 [8]); 5 is the
looser published anchor.

### `pqt_statement_count` — default 40

Every `Statement` node in the function body counts once (declarations,
expression statements, headers, `return`, …). Containers and decoration —
brace blocks, labels, case labels, catch clauses, loop-header declarations —
do not count. Closures fold into the enclosing named function; nested named
functions measure independently.

Options: `enabled`, `limit`.

```yaml
gates:
  statement_count:
    enabled: true
    limit: 40
```

Honest note: no published per-function statement standard exists. The
nearest anchor is ESLint's `max-statements`, default 10 [9]. 40 is a
deliberately loose pathology alarm — "this function is doing too much,"
not a style target.

### `pqt_halstead_volume` — default 1000

Halstead volume V = N·log₂(n) per function, where N is the operand +
operator token count and n the number of distinct operands + operators
(classical Halstead: punctuation/delimiters and non-operator keywords are
excluded from both N and n). Operands are identifiers, literals and
`true`/`false`/`null`; operators are the true operator set only. Doc
comments, annotations, and nested named functions are excluded; closure
tokens count toward the enclosing function.

Options: `enabled`, `limit`.

```yaml
gates:
  halstead_volume:
    enabled: true
    limit: 1000
```

Rationale: NASA's GSFC error-projection studies treat Halstead volume
above its critical level as the error-prone regime [10]; NASA's ISM
threshold tables place the volume bound around ≈1170. 1000 sits just below
that published order of magnitude.

### `pqt_call_nesting` — default 4

Call-argument nesting depth: a call-like expression roots a chain at depth
1 and every argument level adds 1, so `f(g(h(x)))` has depth 3. Receivers
do not nest — fluent chains `a.b().c()` have depth 1. Named arguments and
spreads are transparent. Closures count toward the enclosing named
function; nested named functions measure independently; super-constructor
invocations (initializer lists) are never measured.

The pieces of a widget tree add no level, because nesting them is how Flutter
describes a screen: objects of Flutter's (`Padding(…)`, `EdgeInsets.all(…)`) and
every call that returns a `Widget`, own widgets and helpers included. Other
calls inside of the tree nest as anywhere else, so
`Text(format(round(parse(x))))` has depth 3.

Options: `enabled`, `limit`.

```yaml
gates:
  call_nesting:
    enabled: true
    limit: 4
```

Rationale: the Linux kernel coding style caps nesting at 3 levels —
stricter than this gate [11]; Zolo and common lint defaults sit at 4
[12]. 4 is the loose published default; the kernel number shows the
direction.

### `pqt_nesting` — default 4

Control-flow block depth: the function body starts at 0; entering the body
of an `if`, loop, `switch`, or ternary branch adds one level. `else if`
chains add no level (every body in a chain sits at the first `if`'s body
depth). Collection `if`/`for` elements count like statement `if`s and
loops. `try`/`catch`/`finally` are transparent. Closures fold into the
enclosing named function; nested named functions restart the depth.

Options: `enabled`, `limit`.

```yaml
gates:
  nesting:
    enabled: true
    limit: 4
```

Rationale: ESLint's `max-depth` defaults to 4 [13]; Zolo publishes 4 as
its default within a 3–5 band [12]. Torvalds' style guide is stricter at 3
[11] — again, the anchor is the loose published default, and the stricter
camp shows the direction.

### `pqt_doc_comment` — `check_private: true`

Delta-only documentation gate (the checks existing lints do not cover):

- **Adjacency** (always on): an associated doc comment must be the last
  comment immediately above the declaration — no blank line or intervening
  comment. Annotations are not comments: `/// Doc.` directly above `@Ann()`
  is clean.
- **Existence** (gated by `check_private`, default true): private or local
  declarations (name starts with `_`, member of a private declaration,
  unnamed extension, or formal parameter of a private/local function)
  require an associated doc comment.

Super-formal parameters, inline closure/lambda parameters, inline
function-type (`typedef`/callback) parameters, and `@override` method
parameters (such as `build(BuildContext context)`) are exempt. An
`// ignore:` directive sitting between a doc comment and its declaration
does not break adjacency.

Options: `enabled`, `check_private`.

```yaml
gates:
  doc_comment:
    enabled: true
    check_private: true
```

Honest note: no external standard prescribes documenting private code —
this is a deliberate house rule, and the strictest setting. The delegated
public-API checks (`public_member_api_docs`, `slash_for_doc_comments`) are
standard Dart lints (see [Documentation delegation](#documentation-delegation)).

### `pqt_sloc` — default 1000

Lines of code per file: a line counts when at least one code token occupies
it. Blank and comment-only lines are excluded by construction (the main
token chain never contains comment tokens); a `//` inside a string is string
content and its lines count.

Options: `enabled`, `limit`.

```yaml
gates:
  sloc:
    enabled: true
    limit: 1000
```

Honest note: 1000 is a monster-file tripwire, not a style target — no
published standard endorses it. Stricter defaults exist: oxlint's
`max-lines` defaults to 300 [14]; DCM's per-file guidance is ≈60. If you
want them, lower the limit; the default only catches files that have
outgrown a single reviewer's attention.

### `pqt_class_sloc` — default 300

Lines of code per class-like declaration (reuses `codeLineCount` so blank
and comment-only lines are excluded just like `pqt_sloc`).

Options: `enabled`, `limit`.

```yaml
gates:
  class_sloc:
    enabled: true
    limit: 300
```

Honest note: no single universal per-class line limit exists; 300 matches
oxlint's `max-lines` default [14] as a pragmatic god-class alarm.

### `pqt_maintainability_index` — default 40 (fires BELOW)

The community-normalized Coleman-style index per function:

```
MI = (171 - 5.2*ln(V) - 0.23*G - 16.2*ln(S+1)) * 100 / 171
```

V is the Halstead volume and G the cyclomatic complexity already measured
by `pqt_halstead_volume` / `pqt_cyclomatic_complexity` (shared
tokenization — single source of truth), S is lines of code. Clamped to
0..100. A HIGH index is good; the gate fires below the limit.

Options: `enabled`, `limit` (bounded 1..100).

```yaml
gates:
  maintainability_index:
    enabled: true
    limit: 40
```

Rationale: Coleman et al. (IEEE Computer 1994) define the 0–171 scale with
quality bands at 85 and 65 [15][16]. Rescaled onto the 0–100 community
formula those bands land at ≈50 (green) and ≈38 (yellow floor); Microsoft's
rescaled band floor is 20 [17]. The default 40 sits between the rescaled
yellow floor and the green band — the published anchors bracket it from
both sides.

### `pqt_class_cohesion` — default 2

LCOM4 (Hitz & Montazeri 1995) per class-like declaration: the graph's
nodes are the declaration's own instance methods (getters, setters,
operators included; statics excluded), two methods are connected when they
access the SAME real instance field OR when one directly calls/references
the other (setter calls through an assignment included), and LCOM4 is the
number of connected components. Members without a body (`external`, abstract)
cannot touch a field, so they connect their callers but are not components of
their own. Neither is an `@override` that touches nothing of the declaration,
such as `bool get isSupported => true`: it answers a question of the supertype.
The getter and setter of a single field are left out as well: they are a
property, which is data like a public field.
Extensions in the same library work on the same private fields, so they connect
members too. Synthetic fields created for explicit getters/setters are filtered
out, so extensions and stateless classes carry no cohesion signal and are
skipped.

Options: `enabled`, `limit`.

```yaml
gates:
  class_cohesion:
    enabled: true
    limit: 2
```

Rationale: Hitz & Montazeri's graph-theoretic LCOM4 [18] is the measuring
stick; the ICAI 2026 table gives 1 as the general threshold (4 for student
projects) [5]. 2 is the pragmatic middle: it fires once a class has split
into clearly separate responsibilities, without demanding the LCOM4=1
purity that published research treats as an idealization.

### `pqt_response_for_class` — default 50

The response set (Chidamber & Kemerer 1994) per class-like declaration:
the UNION of the declaration's own methods and the distinct methods it
calls anywhere in its subtree (instance, static, inherited, null-aware and
extension-method calls all count). Own methods that are also called count
once. Documented limitation: getters read through property syntax
(`obj.length`) are not method invocations and never count.

Options: `enabled`, `limit`.

```yaml
gates:
  response_for_class:
    enabled: true
    limit: 50
```

Rationale: the C&K 1994 definition [19]; Embold's component-level default
is 50 [20]; DCM's is a stricter 40 [21]. Both published tools bracket the
default; 50 is the looser published anchor.

### `pqt_flag_arguments` — default 1 (zero allowed)

Boolean-typed parameters per function, counted by RESOLVED element type:
nullable `bool?` counts, typedef'd booleans count, field formals count
through the field's type; containers (`List<bool>`) and function types do
not. `@override` members are exempt (signature dictated by the supertype), and
so are `copyWith` and named parameters that only fill a field.

Options: `enabled`, `limit`, optional `positional_limit`, optional `named_limit`.

```yaml
gates:
  flag_arguments:
    enabled: true
    limit: 1
    # Optional split overrides:
    # positional_limit: 0
    # named_limit: 3
```

Rationale: Fowler's "Flag Argument" is qualitative — boolean parameters
hide two code paths behind one call site [22]; the Dart lint
`avoid_positional_boolean_parameters` encodes the same instinct [23]. No
numeric standard exists; the limit 1 default leaves room for one genuinely
mode-switching parameter, and the zero-allowed gate offers the strictest
published stance ("any flag merits a look").

### `pqt_debt_markers` — default 10

Debt-marker count per file: TODO, FIXME, HACK and XXX, matched
case-sensitively at word boundaries (the analyzer's own TodoFinder
convention, plus XXX). Each comment containing at least one marker counts
ONCE, however many markers it holds; markers inside string literals never
count. Reported once per file, at the first code token.

Options: `enabled`, `limit`.

```yaml
gates:
  debt_markers:
    enabled: true
    limit: 10
```

Honest note: no canonical per-file cap exists in the literature. The
calibration is empirical: the worst observed real-world file density is
≈9 markers (a large Microsoft test-suite file [24]); the default 10 leaves
headroom over the worst observed file while still alarming when markers
accumulate past every real-world sample.

### `pqt_ignore_budget` — default 3

Counts inline `// ignore:` and `// ignore_for_file:` comment directives per
file (doc comments and string literals are never counted). When `pqt_only`
is `true` (default), counts only suppressions targeting `pqt_dart/` or
`pqt_*` codes. The default of 3 preserves a small per-file escape hatch;
set `limit: 0` to forbid suppressions entirely.

Options: `enabled`, `limit`, `pqt_only` (bool, default `true`).

```yaml
gates:
  ignore_budget:
    enabled: true
    limit: 3
    pqt_only: true
```

### `pqt_magic_numbers` — default 0 (zero allowed)

Flags unnamed non-trivial numeric literals (`IntegerLiteral`/`DoubleLiteral`)
inside function bodies and closures. Exempts trivial constants (`-1`, `0`,
`1`, `2`, `-1.0`, `0.0`, `1.0`), `const`/`final` variable initializers
(including constructor calls like `final timeout = Duration(seconds: 30);`),
`const` constructors/literals, annotations, enum constants, and parameter
defaults. Test files (`test/`, `integration_test/`, `test_driver/`) are not
measured: numbers there are test data and expected results.

Options: `enabled`, `limit`.

```yaml
gates:
  magic_numbers:
    enabled: true
    limit: 0
```

### `pqt_await_in_loop` — default 0 (zero allowed)

An `await` counts when the ancestor chain from the await up to the measured
function hits a loop (for, for-in, while, do-while, collection-for) before
any function boundary. Once-per-loop header expressions (a `for-in`
iterable like `for (final x in await load())` and a C-style `for`
initializer) are excluded. A `for await` loop's implicit await counts when
nested inside another loop. Test files are not measured.

Only loops whose steps might be independent count, judged by the innermost
loop around the `await`. `Future.wait` could not replace a loop when

* the next step is not known yet (`while`, `do`, `await for`);
* a step can end the loop (`break`, `return`) or yields a value;
* a step uses what an earlier one changed: a variable or field from outside
  the loop that an awaited call or a condition reads;
* every step puts its own value into the same variable, so that the last one wins
  (`answer = await send(part)`);
* a step awaits a call only for its effect on an object that all steps share
  (`await session.insert(line)`, also with `.timeout(limit)` or `.toDart` behind
  it), or awaits `Future.delayed`.

The last point also lets independent writes to one object pass; the gate
prefers missing those to advising a reordering that breaks something.

Options: `enabled`, `limit`.

```yaml
gates:
  await_in_loop:
    enabled: true
    limit: 0
```

Rationale: qualitative — awaiting independent operations one after another
serializes their latencies; starting them all and awaiting together overlaps
them (the canonical Dart performance guidance [25]). No numeric standard
exists; the default 0 is the strictest stance — "any await-in-loop merits a
look" — and `limit: 0` is legal at this gate. `Future.wait` starts everything at
once, so a loop that can have hundreds of steps should go in batches.

### `pqt_sync_in_async` — default 0 (zero allowed)

Flags heavy blocking synchronous `dart:io` calls (`*Sync` data/mutation
methods and `sleep`, matched by resolved `dart:io` library URI) inside
`async` or `async*` function bodies. Cheap metadata calls recommended by
Dart's `avoid_slow_async_io` lint (`existsSync`, `statSync`, `typeSync`,
`isFileSync`, `isDirectorySync`, `isLinkSync`, `lastModifiedSync`,
`lastAccessedSync`, `lengthSync`) are exempt. Test files (`test/`,
`integration_test/`, `test_driver/`) are not measured: nothing else waits for
the event loop there, and inside `testWidgets` asynchronous file access never
finishes.

Options: `enabled`, `limit`.

```yaml
gates:
  sync_in_async:
    enabled: true
    limit: 0
```

### `pqt_unawaited_dependency` — default 0 (zero allowed)

Flags unawaited `Future`-returning calls that create ordering hazards:
calling a `Future`-returning function from synchronous code without
returning/assigning/wrapping in `dart:async`'s `unawaited(...)`, or firing
an unawaited `Future` inside an `async` function when subsequent statements
in the same block touch the same receiver, variable, parameter, or field
before it can return. A `Future` that is kept in a variable and awaited further
down runs alongside the code in between on purpose; that code may read the same
state, but not assign to it or call methods on it. Awaiting it through
`.timeout(limit)` or another method of `Future` is awaiting it.

Options: `enabled`, `limit`.

```yaml
gates:
  unawaited_dependency:
    enabled: true
    limit: 0
```

### `pqt_swallowed_errors` — default 0 (zero allowed)

A catch clause SWALLOWS the exception when its body is empty or
comment-only, or it declares an exception parameter that is never used AND
the body contains no `throw`/`rethrow` (closure-aware: a throw inside a
closure counts only when that closure is lexically invoked). Usage is
resolution-based, so deferred uses inside nested closures count. An empty body
is accepted when the clause names the one exception it is for (`on NotFound`,
not `on Exception`, `on Error` or `on Object`) and a comment in it says why
nothing has to be done. With such a comment, it may catch everything if the
`try` awaits a browser's promise (`await promise.toDart`), which is refused with a
JavaScript value that has no Dart type to name.

Options: `enabled`, `limit`.

```yaml
gates:
  swallowed_errors:
    enabled: true
    limit: 0
```

Rationale: the Dart lint `empty_catches` and clang-tidy's
`bugprone-empty-catch` both flag empty catches [23][26]; the rule extends
that instinct to unused-parameter catches. No numeric standard exists;
default 0 is the strictest stance.

### `pqt_duplication` — default 5.0% / 50 tokens

The duplicated-token share per file. The file is tokenized into the
analyzer's non-comment token chain; every window of `min_tokens` (default
50) consecutive tokens is hashed (FNV-1a 64-bit). A window is a clone when
another analyzed file shares the gram (cross-file, through `.pqt-cache/`)
or the file repeats it itself (in-file copy-paste).

What fires is duplication that can be removed:

* **Repeated control flow**: windows with branches, loops or error handling
  match when their keywords, literals and punctuation do, whatever the
  identifiers.
* **Renamed copies**: straight-line windows match when one turns into the
  other by renaming identifiers consistently. The same shape with values
  passed on differently is no copy.

What Dart, a supertype or a framework dictates is never compared: enum values,
fields without initializers, constructors without a body, `==`, `hashCode`,
`toString`, `toJson`, `fromJson`, `copyWith`, getters that only forward to
another member, one-expression functions that only copy an object field by
field, members without a body (`external`, abstract), and the signature of an
`@override`. The body of an override is compared.

Those tokens still count toward the total. Share = duplicated
tokens / total tokens × 100, reported once per file at the first duplicated
token, with the duplicated regions grouped by their containing functions.

Options: `enabled`, `limit_percent` (num 0..100), `min_tokens` (int ≥ 2).

```yaml
gates:
  duplication:
    enabled: true
    limit_percent: 5.0
    min_tokens: 50
```

Rationale: clone research reports typical duplicated shares of 5–15% for
real systems (Roy & Cordy's clone literature surveys [27][28]); 5.0% is the
strict end of that band — appropriate for a gate rather than a survey.
50-token minimum windows are mid-range of the published clone-size corpus
(30–100 tokens [28]); shorter windows would flag idiom noise.

### `pqt_config_error` (infrastructure, always on)

Not a quality gate: unusable `pqt_dart.yaml` or `analysis_options.yaml`
`pqt_dart:` configuration (bad YAML, wrong types, out-of-range values,
unknown keys) surfaces here as exactly ONE warning per analysis run,
because plugins cannot print. A missing config file is normal and stays
quiet.

Options: none (always on; not configurable under `gates:`).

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
  `// ignore: pqt_dart/pqt_cognitive_complexity`). Place `// ignore:` on the
  line directly above the reported anchor — for occurrence-anchored gates
  (`pqt_await_in_loop`, `pqt_flag_arguments`, `pqt_swallowed_errors`), that
  is the offending `await`, parameter, or `catch` clause rather than the
  enclosing function declaration.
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

## Dogfooding

This repository analyzes itself: `analysis_options.yaml` wires the plugin
with `paths: [lib]` and product defaults, so every gate runs on the
plugin's own source at product strictness. `lib/` passes all 23 gates
with 0 findings and 0 `// ignore:` suppressions.

Run the full local gate suite (matching CI: format, single-target
`analyze lib`, `analyze test`, and `dart test` including the `example/`
subprocess integration tests) with:

```sh
dart tool/verify.dart
```

## Examples

- [`example/clean/`](example/clean/) — configures the plugin with inline
  `pqt_dart:` defaults in `analysis_options.yaml` and analyzes exit 0.
- [`example/dirty/`](example/dirty/) — configures tuned limits in
  `pqt_dart.yaml` and intentionally triggers 10 curated `pqt_*` warnings
  (exit 2), including a verified `// ignore: pqt_dart/pqt_await_in_loop`
  suppression.

## References

[1] SonarSource — Cognitive Complexity whitepaper (G. Ann Campbell):
<https://www.sonarsource.com/docs/CognitiveComplexity.pdf>

[2] SonarSource community — "S3776: Reason for the current default value
of 15" (Ann Campbell: borrowed 10 from cyclomatic complexity, found it
noisy, landed on 15 empirically):
<https://community.sonarsource.com/t/s3776-reason-for-the-current-default-value-of-15/127103>

[3] Microsoft Learn — Code metrics: class coupling (quotes Shatnawi 2010,
citation key S2010, on the published optimum "CBO = 9"):
<https://learn.microsoft.com/en-us/visualstudio/code-quality/code-metrics-class-coupling>

[4] T. J. McCabe — "A Complexity Measure", IEEE Transactions on Software
Engineering SE-2(4), 1976 (the original cyclomatic-complexity paper).

[5] ICAI 2026 — threshold table for complexity metrics (cyclomatic 10,
argument count 5, cohesion 1/4):
<https://publikacio.uni-eszterhazy.hu/9437/1/ICAI2026-pp81-95.pdf>

[6] JetBrains — guidance on complexity thresholds ("subjective,
team-dependent"): JetBrains/code-analysis-tool ThresholdGuidance.

[7] A. Rice, E. Aftandilian, C. Jaspan, E. Johnston, M. Pradel,
Y. Arroyo-Paredes — "Detecting Argument Selection Defects" (OOPSLA 2017;
reports a marked rise in defects past five arguments):
<https://research.google/pubs/detecting-argument-selection-defects>

[8] ESLint — `max-params` (default 3) and its origin discussion:
<https://eslint.org/docs/latest/rules/max-params>,
<https://github.com/eslint/eslint/issues/115>; see also the Ultracite
length-limits research survey: <https://www.ultracite.ai/research/length-limits>

[9] ESLint — `max-statements` (default 10):
<https://eslint.org/docs/latest/rules/max-statements>

[10] NASA GSFC — Halstead error-projection study (volume above the
critical level marks the error-prone regime):
<https://ntrs.nasa.gov/citations/19820068864>

[11] Linus Torvalds — Linux kernel coding style §1 (nesting ≤ 3 levels):
<https://github.com/torvalds/linux/blob/master/Documentation/process/coding-style.rst>

[12] Zolo — "Nesting depth" (default 4, published band 3–5):
<https://zolo-lang.devzolo.com/blog/nesting-depth-en>

[13] ESLint — `max-depth` (default 4):
<https://eslint.org/docs/latest/rules/max-depth>

[14] oxlint — `max-lines` (default 300):
<https://oxc.rs/docs/guide/usage/linter/rules/eslint/max-lines>

[15] D. Coleman, D. Ash, B. Lowther, P. W. Oman — "Using metrics to
evaluate the maintainability of AT&T software" (IEEE Computer, 1994 —
the Coleman/Mi bands 85/65 on the 0–171 scale):
<https://www.ecs.csun.edu/~rlingard/comp589/ColemanPaper.pdf>

[16] P. W. Oman, J. Hagemeister — "Metrics for assessing a software
system's maintainability" (ICSM 1992):
<https://doi.org/10.1109/ICSM.1992.242525>

[17] A. van Deursen — "Think twice before using the Maintainability
Index" (the 0–171 → 0–100 rescaling and its band translation):
<https://avandeursen.com/2014-08-29/think-twice-before-using-the-maintainability-index/>

[18] M. Hitz, B. Montazeri — "Measuring Coupling and Cohesion in
Object-Oriented Systems" (1995 — the LCOM4 connected-components metric):
<http://www.isys.uni-klu.ac.at/PDF/1995-0043-MHBM.pdf>

[19] S. R. Chidamber, C. F. Kemerer — "A Metrics Suite for Object
Oriented Design" (IEEE TSE, 1994 — the RFC definition):
<https://sites.pitt.edu/~ckemerer/CK%20research%20papers/MetricForOOD_ChidamberKemerer94.pdf>

[20] Embold — metrics documentation (component-level RFC default 50):
<https://docs.embold.io/metrics>

[21] DCM — Response for a Class (default threshold 40):
<https://dcm.dev/docs/metrics/class/response-for-class>

[22] M. Fowler — "Flag Argument":
<https://martinfowler.com/bliki/FlagArgument.html>

[23] Dart lints — `avoid_positional_boolean_parameters`,
`empty_catches`: <https://dart.dev/lints/avoid_positional_boolean_parameters>,
<https://dart.dev/lints/empty_catches>

[24] microsoft/testfx#8053 (observed worst-case real-world debt-marker
density, ≈9 per file).

[25] kjk — Essential Dart, Performance ("don't serialize independent
work"):
<https://programming-books.arslexis.io/essential/dart/performance-0opvsc>

[26] clang-tidy — `bugprone-empty-catch`:
<https://clang-tidy.dev/clang-tidy/checks/bugprone/bugprone-empty-catch.html>

[27] M. Roy, R. J. Cordy — clone-literature surveys (typical duplicated
shares ≈5–15% of LOC in real systems; WCRE 2008 survey lineage).

[28] arXiv:2006.15682 — code-clone detection corpus study (minimum clone
sizes 30–100 tokens): <https://arxiv.org/abs/2006.15682>

## License

UPL-1.0. See [LICENSE](LICENSE). Copyright (c) 2026 Velia Vito.
