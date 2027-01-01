# zuraffa_mutation_gate

The single 100% mutation gate for the Zuraffa v8 repos: `zorphy`, `zuraffa_core`
and `zuraffa_codegen`. One scope model, one shard model, one grader.

A repo keeps its `mutation-scope.xml` (the `zuraffa_mutation_test` format);
this package reads it, partitions it, runs or reads the sweep, and grades the
xunit report.
The repos then differ only in their manifest and their shard count.

## Install

```yaml
dev_dependencies:
  zuraffa_mutation_gate: ^0.1.0
```

## Use

```bash
# Sweep the whole scope and gate at 100%
dart run zuraffa_mutation_gate:zmutation_gate

# Gate one slice of 12
dart run zuraffa_mutation_gate:zmutation_gate --shard 3/12 --out mutation-out/shard-3

# Print the manifest a slice would run against
dart run zuraffa_mutation_gate:zmutation_gate --emit-shard-config 3/12

# Grade an existing report (no sweep)
dart run zuraffa_mutation_gate:zmutation_gate --report mutation-out/mutation-test.xunit.xml

# Mass-weighted partition, so an expensive file cannot sit behind a cheap one
dart run zuraffa_mutation_gate:zmutation_gate --shard 3/12 --weights mutation-weights.txt

# Cap one shard's mutant mass: a heavier file is divided into line ranges
dart run zuraffa_mutation_gate:zmutation_gate --shard 3/32 \
  --weights mutation-weights.txt --shard-budget 228

# Survey: name every survivor and the text it changed, grading nothing
dart run zuraffa_mutation_gate:zmutation_gate --survey --file lib/src/plugins/di/di_plugin.dart \
  --command "dart test test/plugins/di/di_plugin_test.dart"
```

# Sweep only what a push touched, instead of the whole scope
dart run zuraffa_mutation_gate:zmutation_gate --base "$BEFORE" --head "$AFTER" \
  --emit-changed-config changed-scope.xml
dart run zuraffa_mutation_test -f all -o mutation-out changed-scope.xml

`--emit-changed-config` writes the same manifest with only the scoped files the
diff touches, commands and exclusions carried through. A post-merge sweep costs
the diff then, not the scope — which is the difference between minutes and
running into GitHub's six-hour per-job cap on a wide scope.

`--changed-only --base <ref>` does that slicing inline: the sweep runs against
the diff's subset (manifest promotions included), so a PR job costs the diff
while a master/nightly sweep keeps the full scope by omitting the flag.
`--require-report` still wins over the empty-slice skip: when the diff touches
nothing scoped, the run keeps the full scope and demands the evidence, exactly
as the plain `--base` path does.

### Local scope: changed by default, full only on request

Local automation is changed-scope by default. A full-scope local sweep (the
whole scope, a `--shard` of it, `measure`, or a whole-scope `--survey`) is
refused **before** any source is mutated or test starts, with a message naming
both ways out:

```bash
# the changed slice, proven from git
dart run zuraffa_mutation_gate:zmutation_gate --changed-since origin/master --run

# or take the full local run deliberately, once
dart run zuraffa_mutation_gate:zmutation_gate --allow-local-full --run
```

`--changed-since <ref>` is the gate's spelling of the engine's: the files
changed between the merge base of `<ref>` and HEAD and HEAD itself
(`git diff merge-base(<ref>, HEAD)..HEAD`), swept as the changed slice.
`--changed-only --base <ref>` is the same slice through the older spelling. The consent is per invocation: it is never read
from a config file, an environment variable or a persisted default. Hosted CI
(`GITHUB_ACTIONS=true`) needs neither flag, and a report-only grade, the dry
census and the planning/emitting commands stay usable locally.

`--fail-fast` stops a federated `--run` at the first failing package. Without
it every package still runs and the whole report is printed, and the worst
package exit code wins (`2` over `1`).

`--json` prints ONE machine document for every subcommand that answers on
stdout: `--list-scope`, `--emit-shard-plan`, `--survey`, `--aggregate-shards`,
a routed sweep, a graded report and the diff skip. A failed evidence grade also
writes the full survivor list to `<out>/mutation-survivors.json`, while stdout
stays a readable excerpt.

`--inert-exclusions` lists the `<exclude><regex>` proofs that no longer match
any scoped source; each proof may carry `reason=` and `owner=` attributes, and
`--strict` makes an inert proof a failure.

`--shard-budget <n>` caps the mutant mass of one shard. A file heavier than
the budget is divided into `(file, line-range)` units, using the per-line
census `--measure-weights` writes as `# mutant-line <path> <line> <count>`
rows and the span rows `# mutant-span <path> <start> <end>` that say how far
each mutant reaches, and the emitted shard manifest narrows the file with one
`<file>…<lines begin="…" end="…"/>…</file>` entry per shard carrying every
range it owns. A range boundary is only placed where no mutant crosses it, so
a multi-line mutant is never rejected by both neighbours. The shard's file
list is unchanged — a split file is listed by every shard that owns a range of
it — so `--aggregate-shards` still checks the union against the scope exactly.
A table with no per-line or no span rows for a heavy file, a per-line sum that
disagrees with the file total, or a budget no packing can meet is a
configuration error (exit 2), never a silently heavier shard.

### The ratchet's two queues: `--registry` and `--swept`

`zmutation_gate ratchet` works a backlog down unattended in measured batches.
Which backlog is the repo's choice, and the two are not interchangeable:

```bash
# A declared backlog: each row is a file somebody decided is out of the sweep
# for now, with its reason. A clean batch promotes the file into the manifest
# and lowers `mutationBacklogBudget`.
dart run zuraffa_mutation_gate:zmutation_gate ratchet --budget 60 --max-files 2

# A swept LEDGER: each row is a file a sweep already graded with zero
# survivors. The queue is then the inversion — every SCOPED file the ledger
# does not name — and a clean batch appends itself to the ledger and lowers
# the constant that counts the gap.
dart run zuraffa_mutation_gate:zmutation_gate ratchet \
  --swept mutation-swept.txt --budget-constant mutationUngradedBudget
```

The distinction matters because the two numbers answer different questions. A
registry row is a **declared exemption**; a scoped file missing from the ledger
is **work nobody has done yet**. zorphy read `mutationBacklogBudget = 0` as
"nothing outstanding" while 103 of its 210 scoped files had never been graded —
the registry was simply empty. `--budget-constant` exists so each queue carries
its own ceiling and neither can stand in for the other.

Both queues lower a constant declared in the repo's inventory test. Two repos
keep that test somewhere other than `test/mutation_scope_inventory_test.dart`,
and two keep their backlog under a name other than
`mutation-sweep-backlog.txt`; `--inventory` and `--registry` name them, so a repo
with its own layout needs no fork of this command:

```bash
dart run zuraffa_mutation_gate:zmutation_gate ratchet \
  --registry mutation-scope-exempt.txt \
  --inventory test/release/mutation_scope_inventory_test.dart \
  --budget-constant mutationBacklogBudget --budget 60
```

A ledger row enters only after that file's sweep came back clean, and a batch
that finds a survivor appends nothing and reverts the tree. Ledger paths are
repo-root-relative (`pkg/lib/a.dart`, and `../sibling/lib/b.dart` resolves to
`sibling/lib/b.dart`), which is what lets one queue compare a federated
manifest's entries against its rows.

### Cross-package manifests: one spelling in, one spelling out

A package manifest may reach into a sibling package
(`<file>../zorphy_annotation/lib/src/a.dart</file>`), and that spelling is
correct from the package directory. `zuraffa_mutation_test` 2.x refuses any
`<file>` carrying a `..` segment, so the gate translates before a sweep: entries
are folded against the manifest's directory and re-spelled from the repository
root (each command's `working-directory` moves with them), and report rows are
mapped back to the manifest's spelling for grading, measured weights and ledger
appends. A manifest that never leaves its package is swept and emitted exactly
as before. `--emit-shard-config` and `--emit-changed-config` therefore write
repository-root-relative paths: run the emitted config from the repository
root.

### Subcommands: `exclusions` and `issues`

Two lanes that used to be a script in each repo's own adapter now live here,
because each of them reads the same report and rewrites the same manifest the
gate already owns.

`exclusions` is the bounded replacement for a per-repo `EXCLUDES=( ... )` array.
A file is out of the sweep for exactly one honest reason — its sweep never
returns, so `zuraffa_mutation_test` can never produce a verdict on it — and that
reason is a measurement:

```bash
# Every declared exclusion, with the verdict behind it. --strict fails an
# unprobed row, so the queue only ever shrinks.
dart run zuraffa_mutation_gate:zmutation_gate exclusions --strict --budget 0

# Probe one file: sweep it alone, bounded, record the verdict, and promote it
# into the manifest when nothing survived.
dart run zuraffa_mutation_gate:zmutation_gate exclusions \
  --probe zorphy/lib/src/emission/lens_emitter.dart --probe-timeout 900
```

`mutation-exclusions.txt` holds `<path><TAB><reason>`; a row without a reason is
a configuration error, never a silent exemption. `mutation-exclusion-probes.txt`
records `<path><TAB><verdict><TAB><mutants><TAB><survivors><TAB><seconds>` per
probe, so `timeout`, `excluded`, `no-report` and `promotable` are read from the
ledger instead of re-derived. A `promotable` verdict removes the row from the
registry, adds the file to `mutation-scope.xml` and re-measures the weights in
the same command.

`issues` files the survivors a graded report names — one issue per mutant, not
per file:

```bash
dart run zuraffa_mutation_gate:zmutation_gate issues \
  --report mutation-out/mutation-test.xunit.xml [--label mutation-survivor] \
  [--dry-run] [--json]
```

Identity is a 16-hex marker in the issue body, derived from the path, line,
mutator and mutated text: a nightly rerun comments on the issue already tracking
that mutant instead of opening a duplicate, and `--dry-run` prints the survivor
list without touching the tracker.

## Federated workspaces

A monorepo roots each package at its own `pubspec.yaml`. Declare the routing in
the scope manifest:

```xml
<package root="packages/foo_platform_interface"
         test-command="flutter test --concurrency=2"/>
```

or let `--auto-workspace` discover it from the root `workspace:` entries and
every `packages/*` directory carrying a `pubspec.yaml` (a Flutter package gets
`flutter test --concurrency=2`, a plain Dart package `dart test -j 2`). An
explicit `<package>` block wins per root. `--run` then sweeps each package's
files in that package's own directory with its own command and aggregates the
reports into one verdict, so a mutant in `packages/foo/lib/` is graded by
`packages/foo`'s suite instead of a root suite that never imports it.

`--min-kill-rate <0..100>` (default `100`) is the floor a diff-only Tier 2/3 PR
gate may lower. A diff that touches no scoped `lib/` file prints
`SKIPPED: diff touches no scoped files` and exits `0`; an empty report never
passes on the rate alone.

`--survey` answers the follow-up question a red shard leaves behind: *which*
mutants survived, and *what* did each one change. It sweeps `--file` (or the
whole scope), prints `file:line  mutator` with the `was:`/`now:` texts from the
report, and exits `1` when anything survived. It is the one command a
contributor needs to turn "a shard is red" into a diff; slicing the cost with
the file's own mirror test makes a whole-file probe cheap enough to run in a
loop, and any mutant a mirror test kills is killed by the full scope command
too.

`--command-timeout SECONDS` (or `MUTATION_COMMAND_TIMEOUT`) bounds the test
command each mutant runs **in the manifest this run emits**, so the scope file
itself is never edited. With neither set, nothing is rewritten and every
`<command>` keeps the `timeout` its own scope declares — `zuraffa_core` ships
`timeout="900"`, so the default is that 900, resolved from the manifest rather
than hard-coded here. A command declaring no bound gets the requested one rather
than being left unlimited.

Raising it is what a machine running several sweeps at once needs: one mutant
under contention is not one mutant on an idle box, and a bound that is generous
alone turns verdicts into timeouts when eight shards share eight cores. Lowering
it is the complement — fail fast on a command that hangs instead of holding a
shard for fifteen minutes.

Exit codes: `0` pass, `1` gate failure (a mutant survived), `2` configuration
error (missing or malformed manifest, malformed report, or a scope that resolves
to zero files).

## Zero-config: `--auto-scope`

A repo that has not curated a manifest yet still gets a scope that is exactly
"the sources a human wrote":

```bash
dart run zuraffa_mutation_gate:zmutation_gate \
  --auto-scope --auto-workspace --changed-only --base origin/master
```

`--auto-scope` walks `lib/**/*.dart` (every federated package's `lib/` too with
`--auto-workspace`) and excludes, deterministically:

- generated outputs: `*.zorphy.dart`, `*.g.dart`, `*.zfa.dart`, `*.freezed.dart`
  and any file opening with `// GENERATED BY zuraffa_codegen`
  (`--include-generated` keeps the generated files);
- export-only barrel libraries: a file whose statements are only `export`s (a
  `library` directive is allowed beside them), which declares no behaviour for
  a mutant to change.

`--changed-only` narrows the scope to the files the `--base`/`--head` diff
touches (a manifest promotion counts as touched), and a diff that touches none
skips the sweep with exit 0. The synthesized scope carries a `<commands>` block
and the workspace routing, so it can be swept, sharded or emitted like any
manifest.

## Scaffolding: `init` and `sync`

```bash
# First manifest, caller workflow, and optionally the measured weights
zmutation_gate init [--workspace] [--weights] [--no-workflow] [--force] [--ref <ref>]

# Reconcile an existing manifest with the tree
zmutation_gate sync [--workspace] [--dry-run] [--ref <ref>]
```

`init` writes the canonical `mutation-scope.xml` (the auto scope above),
`.github/workflows/mutation.yml` (a ten-line PR caller of the reusable
workflow), `.github/workflows/mutation-certification.yml` (the post-merge +
daily caller, with its shared concurrency group) and, with `--weights`, the
mutant-mass table measured by a census. It refuses to overwrite without
`--force`, and `--force` is idempotent: the same tree writes the same bytes.
`sync --workflow` reconciles both callers with the canonical bytes (and
`--dry-run` prints what it would write).

`sync` updates the manifest in place: it adds newly created hand-written files,
prunes entries whose file is gone (a ghost sweeps nothing and reports green over
an empty slice), and surfaces `<exclude><regex>` proofs that no longer mask
anything. Comments, commands and package blocks are carried through byte for
byte; a manifest already in sync is not rewritten.

## CI: the reusable mutation workflow

`.github/workflows/reusable-mutation.yml` is a `workflow_call` template with an
explicit minimal `permissions: contents: read` and SHA-pinned actions, so
consumer repos keep no duplicated YAML:

```yaml
jobs:
  mutation:
    uses: arrrrny/zuraffa_mutation_gate/.github/workflows/reusable-mutation.yml@master
    with:
      mode: diff
      auto-scope: true
```

Inputs: `mode` (`diff` | `sharded` | `files`), `files` (the exact list for
`mode: files`), `auto-scope`, `auto-workspace`, `shards`,
`min-kill-rate`, `aggregate-shards`, `base-ref`, `scope`, `weights`, `flutter`,
`engine-args`, `certify`. The optional `engine-args` string is split into engine arguments
for both diff and sharded sweeps. Recommended fast PR defaults:
`--select-tests=imports --fail-fast-tests --cache .dart_tool/mutation_cache -f json`.
The grading steps read the format recorded by the sweep and select
`mutation-test-report.json` for JSON or `mutation-test.xunit.xml` otherwise.
`flutter` (`auto` | `true` | `false`, default `auto`) provisions the Flutter SDK
instead of the standalone Dart SDK when the caller's manifests declare a Flutter
dependency or `environment.flutter`; `auto` reads the root `pubspec.yaml`, every
`workspace:` member and every `packages/*` package, since a pub workspace
resolves them all from the root. A pure-Dart caller keeps the Dart SDK.
`diff` emits the changed slice and sweeps it; `sharded` expands `shards` into a matrix,
sweeps and grades each shard, then (with `aggregate-shards`) grades the
downloaded artifacts together via `--aggregate-shards --shards <n>
--expect-head <sha>`. Every sweeping job restores the tree it mutated with
`tree-guard --restore`. With `certify: true` (and a caller granting
`statuses: write`) a passing aggregate posts a `mutation/certification` commit
status on the exact HEAD it graded: `scope=full shards=<n>/<n> kill=100
head=<sha> complete=true`. A failed, partial or canceled run posts nothing.

### Bounded file-set dispatch (`mode: files`)

When the set to sweep is a specific list rather than a diff or a weight shard
(one `builder_core` set, say), pass `mode: files` and a `files` input; the job
emits a manifest of exactly those files with the gate's `--files` /
`--emit-files-config` and sweeps and grades that set and nothing more:

```yaml
uses: arrrrny/zuraffa_mutation_gate/.github/workflows/reusable-mutation.yml@master
with:
  mode: files
  files: |
    packages/zorphy/lib/src/builder_core.dart
    packages/zorphy/lib/src/graph.dart
```

Locally the same dispatch is the gate's own flags: `--files <path>[,<path>...]`
(repeatable, newline/comma separated) with `--emit-files-config <out>` writes a
manifest of exactly those files, routed to their packages, and exits; sweep and
grade that manifest as usual. A listed path that does not exist is a usage
error (exit 2), and an empty `--files` with `--emit-files-config` is too.

### Sustained/background runs and the engine stall detector

A sweep runs the mutation engine as a child; a silent run (no progress, no live
test child, no output) used to hang it indefinitely. The engine now carries a
run-level stall detector (#2674, arrrrny/zuraffa_mutation_test) that kills a
silent no-child run and reports the last mutant, instead of waiting on an
external watchdog. The gate's engine dev-dependency is
`zuraffa_mutation_test ^2.0.13`, the first published release carrying the
detector (it pinned the fix commit `c483c896` while 2.0.13 was unpublished);
a consumer's CI sweep uses the caller's `zuraffa_mutation_test` version, so
bump that dev-dependency to `^2.0.13` or later to pick the detector up in the
caller's sweeps. A bounded sweep
(`mode: files`, or any slice) then runs to completion, or terminates with a
clear stall report, without a per-call foreground cap.

### Hosted certification: one reusable workflow, three modes

`.github/workflows/reusable-certification.yml` is the fleet's certification
entrypoint:

- `mode: changed` — the fast PR slice (the `diff` sweep).
- `mode: post-merge` — full unit/coverage certification of the latest HEAD,
  then the full-scope sharded sweep unless that exact HEAD was certified in
  the last 24 hours.
- `mode: daily` — the backstop sweep under the same 24-hour rule.

The skip decision is `zmutation_gate certify`, and it is deliberately narrow:
it skips **only** when a successful, complete, full-scope aggregate grade
exists for the **exact current HEAD** and is less than `max-age-hours` (24)
old. Missing evidence, a canceled or failed run, a changed-slice report, a
partial shard set, a stale head marker and an expired grade all run the
sweep:

```bash
# the decision on its own, against a statuses document
gh api "repos/$REPO/commits/$HEAD/statuses?per_page=100" > statuses.json
dart run zuraffa_mutation_gate:zmutation_gate certify \
  --head "$HEAD" --statuses statuses.json --max-age-hours 24
# -> run=true|false, reason=...
```

Evidence is selected per kind, never "the newest run": a newer changed-slice
run cannot shadow an earlier merge's full grade, and cannot stand in for a
missing one. The canonical caller keeps one ref-scoped concurrency group with
`cancel-in-progress: true`, so consecutive merges cancel the superseded run --
and a canceled run is never success evidence.

### The tree guard: the one authority for a clean sweep

`zuraffa_mutation_test` rewrites the source it judges in place, so a sweep that
crashes, times out or is interrupted leaves a mutant behind — and a leftover
mutant reads
as the ORIGINAL, so the real source is then reported as a survivor. The gate
guards itself before every sweep, and the same guard is callable:

```bash
# refused (3), and names every file: the slice is not clean
dart run zuraffa_mutation_gate:zmutation_gate tree-guard --path zorphy/lib

# put the slice back from git; 4 when it cannot, never a cheerful 0
dart run zuraffa_mutation_gate:zmutation_gate tree-guard --path zorphy/lib --restore

# check, run the sweep, restore, and exit with the sweep's own status
dart run zuraffa_mutation_gate:zmutation_gate tree-guard --path zorphy/lib \
  --exec -- dart run zuraffa_mutation_test zorphy/batch.xml -f all -o mutation-out
```

`--path` scopes the guard to the slice a sweep mutates, so an unrelated edit
elsewhere in the tree does not block it; no `--path` guards the whole work tree.
The wrapped command runs where the caller stands, as the shell guard it replaces
did. Exit codes are the ones that guard used, so an adapter can drop the script
and call this instead: `0` clean, `2` usage, `3` already dirty or *cannot tell*,
`4` could not restore. A guard that cannot read the tree is never reported as
clean — an empty `git status` from a broken git is indistinguishable from a
clean tree.

### Onboarding tiers

**Tier 1 — kernels (Scope, Core, Codegen, Zorphy): strict.** A committed
`mutation-scope.xml` + `mutation-weights.txt` and a 100% kill rate across every
shard.

```yaml
with:
  mode: sharded
  auto-scope: false
  shards: 6
  min-kill-rate: 100
```

**Tier 2 — federated plugins and packages: the PR diff at 100%, plus a weekly
full sweep.**

```yaml
with:
  mode: diff
  auto-scope: true
  auto-workspace: true
  min-kill-rate: 100
# and a weekly scheduled run with mode: sharded on the default branch
```

**Tier 3 — apps (`zik_zak`, `zuraffa_browser`): the ratchet.** Judge the
hand-written adapters, presenters and widgets, skip generated
entities/usecases/X-Ray code, and raise the floor as the ratchet lands.

```yaml
with:
  mode: diff
  auto-scope: true
  min-kill-rate: 90
```

## What it refuses to do

- **Report green over an empty scope.** A manifest that names no existing file is
  a configuration error, not a pass. `ghostEntries` and `inertExclusions` expose
  the two ways a manifest rots: an entry that no longer exists, and an
  equivalent-mutant proof whose source changed shape.
- **Hide a file that produced no mutant.** `--strict` fails on a scoped file that
  the report never mentions — the failure mode a file-count partition hides,
  because the shard looks clean when nothing ran.
- **Partition by file count when mass is known.** With weights, files are placed
  heaviest-first onto the lightest shard (LPT); without weights the partition is
  a deterministic round-robin.

## Library

```dart
import 'package:zuraffa_mutation_gate/zuraffa_mutation_gate.dart';

final scope = MutationScope.parse(File('mutation-scope.xml').readAsStringSync());
final files = scope.resolve(candidates);
final plan = ShardPlan.partition(files: files, count: 12);
final grade = MutationGrade.parse(report).withScope(plan.shards[3]);
if (!grade.passed) exit(1);
```

## Relation to the repos

The gate does not decide *what* is worth mutating — the manifest does. A
generated file that no kernel test can kill belongs outside the manifest, covered
by the generator's own contract suite, not inside it with one exclusion proof per
survivor.
