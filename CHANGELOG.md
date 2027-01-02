## [0.20.7]

### Fixed

- Regenerated `lib/src/shard_aggregate.zorphy.dart` with nested nullable
  `resolvePath` arms (via the zorphy #1757 emitter fix) and added regression
  tests so nested nullable `/evidence/*` paths resolve cleanly (issues #205,
  #211; PRs #210, #212).

## [0.20.6]

### Fixed

- Ratchet batch test commands narrowed to the suites importing the promoted
  files (`select-tests="imports"` + the `{tests}` placeholder) so a swept batch
  no longer runs the scope's full suite per mutant under the 900s cap and
  reports MISSING REPORT / exit 2 (issue #206, PR #207 / commit f3bfaba6).

## [0.20.5]

### Changed

- Regenerated the `*.zorphy.dart` wire-codec parts with zorphy 5.0.0: the bare
  `Field` query class is removed upstream in favor of
  `ZorphyDescriptorField` (arrrrny/zorphy#1746/#1747), so the parts now emit
  `ZorphyDescriptorField` descriptors. `zorphy_annotation` moves to `^5.0.0`
  accordingly — the regenerated code does not compile against 4.x.
- The zorphy builder dev-dependency moves to `^5.0.0` in lockstep; it was
  published through a local path override because zorphy 5.0.0 itself lands in
  the same coordinated window (the annotation-first coordinated break).

## [0.20.4]

### Added

- `zmutation_gate --version` prints the gate version and exits 0 before any manifest or root validation, the same slot `--help` takes. The version lives in `gateVersion` (lib/src/gate_command.dart), held in lockstep with `version:` in pubspec.yaml by test/version_test.dart.

## [0.20.3]

### Added

- Wave-3 parser coverage and scope extensions (#173).
- Bounded file-set dispatch: `mode: files` with a `files` input in `reusable-mutation.yml`, and the gate's own `--files` / `--emit-files-config` flags, sweep and grade an explicit list of files and nothing more (#200, #201).

### Fixed

- Skip 0-mutant files when selecting the ratchet batch, with a regression test (#177, #178).
- `--allow-non-public-types` for API golden checks (#174).
- Bound the real-engine measure JSON test for loaded hosts.
- The engine dev-dependency moves to `zuraffa_mutation_test ^2.0.13`, the first published release carrying the #2674 run-level stall detector (a silent no-child run is killed and reported instead of hanging the sweep); the temporary git pin to the fix commit is retired.

## [0.20.2]

### Added

- `zmutation_gate init`/`sync` gained `--ref` to pin caller workflow refs (#127, PR #164).
- Exported `CertificationEvidence`, `CertificationDecision`, `certificationContext`, `decideCertification`, `JsonMutationReport` and `ScopeNamespace` from the public API (PR #159).

### Fixed

- Gate grading: enforce `--min-kill-rate` in `--aggregate-shards` and report `shardCount`/`killRate` in JSON (#137); forward `--min-kill-rate` (PR #138); completed > planned passes, range-aware planned mass and `--json` on exit 3 (#139); support JSON reports, `INCOMPLETE`, `--strict` and per-package manifest timeout (#123, PR #140); JSON reports, `--root` gh scoping, pagination, `--label` filter, temp cleanup and timeout-stable `mutantKey` (PR #134); map JSON original/mutated into `MutantResult.detail` and preserve blocked vs undetected counts (PR #131); drop stale `--weights` from the diff grade, forward `--min-kill-rate` and real status metrics, reject positional engine args and add `shard-budget` input (PR #151); pass `--weights mutation-weights.txt` to shard and aggregate grading (PR #146).
- Scope/config: judge exclusions/includes/packages/engine/pubspec/lockfile edits and escape `--gated-prefix` (PR #147); resolve scope/weights against `packageDir`, validate resume HEAD, apply `ScopeNamespace` and reset index in `_cleanWorktree` (PR #148); parse `<directories>`, honor `includeGenerated` in `resolveOnDisk`, unify `isGenerated` and materialize `<include>` globs on `emitSubset` (PR #160); handle raw and triple-quoted strings in `_stripDartComments` (PR #155); align shard namespace with `_manifestDirectory`, apply `--command-timeout` to `--emit-changed-config`, JSON on `--allow-zero-mutants`, skip survivors artifact when passing (PR #149); mask XML non-markup regions before rewrites and decode working-directory before `toSweep` (#115, PR #150).
- Workflow/tooling: tree-guard ignores untracked files in scoped `_dirty` and isolates `--exec` with `setsid` (PR #144); ratchet fixes JSON/0-mutant reports, git-root `_repoTarget`, index reset and engineArgs forwarding (PR #142); ratchet preserves manifest blocks/registry rows, escapes XML, keeps `mutation-out` manifests and reverts ledger on errors (PR #135); ratchet workflow skips PR when backlog is empty, stages only ratchet files and replaces fixed `/tmp` paths with `mktemp` (PR #156); exclusions guard probes, reject 0-mutant promotions, separate exit 2 from timeout, use `ScopeNamespace`, read JSON reports and forward engine args (PR #132); auto-workspace propagation, manifest-before-workflows and XML-aware multi-block sync (PR #145); local-scope authorizes changed-slice child sweeps against `zuraffa_mutation_test` 2.x (PR #136); certification forwards `--min-kill-rate` (PR #138).
- Survey forwards the gate's consent and engine args to the child sweep (#101, PR #103); base-green repairs (PR #143, #162, #163, #166); `mutation_scope_delta.sh` fail-closed fixes from zorro#1530 and byte-parity restored (PR #165, #167).

### Changed

- Extracted the `certify` subcommand from `aggregate.dart` to stay under the 600-LOC ceiling (PR #133).
- Example removes the resolved #97 workaround and gates example analyze/run in `verify.yml` and `release.sh` (PR #130).
- CI: cancel PR runs on close, per-PR concurrency group, and a daily full mutation sweep with reports (PR #168).

## [0.20.1]

### Added

- `#97` — a shard boundary is honored at a multi-line span's reach, so shards
  split at the correct edge instead of over- or under-shooting it.
- A self-verifying example package for `EXAMPLE_PLAN.md`.

### Changed

- Spec-kit sync: pruned extensions and added workaround tracking plus
  `EXAMPLE_PLAN.md`.

## [0.20.0] - 2026-12-27

### Added

- A partial sweep now exits 3 `INCOMPLETE` instead of failing, and the sharded
  aggregate reports honestly with or without a census (#93); 8 regression
  tests in `test/gate_command_test.dart` force a partial sweep to exit 3.

### Fixed

- Review fixes on #94.

## [0.19.0] - 2026-12-25

### Added

- `coverage-floor.txt` and a fail-closed coverage floor in `verify.yml` (#88);
  a missing or non-numeric floor now fails closed instead of silently passing.
- Standardized `zuraffa_ci` integration: dependency bump, `local_ci.sh`,
  `zci_engine.sh` and the reusable-dart workflow pin (#89).

### Fixed

- `verify.yml` exits 2 with a parse message when `coverage-floor.txt` has no
  numeric line.
- Pinned the reusable-dart workflow to the v1.5.7 commit sha.

### Changed

- `zuraffa_mutation_test ^2.0.7`.

## [0.18.8] - 2026-12-24

### Changed

- Fleet rollout: `zuraffa_mutation_test ^2.0.6`.

## [0.18.7] - 2026-12-23

### Changed

- Fleet rollout: `zuraffa_mutation_test ^2.0.5`.

## [0.18.6] - 2026-12-23

### Changed

- Fleet rollout: `zuraffa_mutation_test ^2.0.4`.

## [0.18.5] - 2026-12-22

### Changed

- Fleet rollout: `zuraffa_mutation_test ^2.0.3`.

### Fixed

- **A quoted `workspace:` member decides the certification's SDK.** The
  member path kept its YAML quotes until after the existence check, so
  `workspace: - "modules/plugin"` was skipped and a Flutter caller was
  certified under standalone Dart, failing at `dart pub get`. Quotes are
  stripped before the check in both `reusable-certification.yml` and
  `reusable-mutation.yml`, and the drift test now compares the whole
  `detects_flutter` function instead of its first awk rule (#84).

## [0.18.4] - 2026-12-22

### Fixed

- **A symlinked checkout still names its work-tree root.** `git rev-parse
  --show-toplevel` answers with the physical path, so a manifest read through a
  symlinked spelling of the repository (macOS `/var` is a link to
  `/private/var`, which every temp checkout hits) looked like it stood outside
  its own work tree and fell back to the common ancestor. The root is now
  derived from `--show-prefix`, folded back into the caller's spelling.

## [0.18.3] - 2026-12-22

### Fixed

- **A federated diff runs every owning package's tests.** An emitted diff
  subset carries one test-command leg per federated package its kept files
  route to, each in that package's directory with that package's own command,
  so a member mutant is no longer left alive by a sweep that only ran the root
  suite. A manifest with no legacy `<command>` and a single-package subset stay
  byte-identical (#75).
- **A skipped sweep prints the zero-mutant tally.** A diff that touches no
  scoped file, a `--shard` that owns no files, or any other skip now prints
  `mutants: 0 (0 killed, 0 excluded by proof, 0 survived)` (and carries the
  same zero grade in the `--json` document) instead of no summary at all, so a
  consumer that parses `N killed`/`N survived` records a measured zero instead
  of `unmeasured` (#80).
- **A manifest that reaches into a sibling package is sweepable again.** The
  engine refuses any `<file>` carrying a `..` segment, so the ratchet census
  and batch, the shard/changed config emission and the plain sweep now fold
  each entry against the manifest's directory and re-spell it from the
  repository root, moving the commands' `working-directory` with it. Report
  rows map back to the manifest spelling for grading, measured weights and
  `mutation-swept.txt` appends, and the ratchet restores sibling sources it
  mutated on every exit path (#78).

## 0.18.2

- fleet rollout bump; mutation_test 2.0.2.

## [0.18.1] - 2026-12-20

### Changed

- Raise the development engine constraint to `zuraffa_mutation_test ^2.0.1`,
  packaging the explicit local-scope behavior merged in engine PR #43. Hosted
  full and sharded sweeps retain their existing behavior; local automation must
  select `--changed-since <ref>` or deliberately pass `--allow-local-full`.

## [0.18.0] - 2026-12-20

### Added

- **The gate runs `zuraffa_mutation_test` 2.0.0.** The dependency, generated
  sweep argv, reusable workflow, self-verification workflow and examples now use
  the published Zuraffa engine instead of upstream `mutation_test` 1.8.1.
- **`measure` forwards global `--engine-arg` options to every shard.** Options
  are validated before any worktree starts and retain their order through the
  real engine process. Gate-owned dry-run and output options remain refused.
- **The reusable workflow accepts `engine-args`.** Both diff and sharded sweeps
  forward the options through a shell array. The sweep records the selected
  format and grading reads `mutation-test-report.json` for JSON or
  `mutation-test.xunit.xml` otherwise. Recommended fast PR defaults are
  `--select-tests=imports --fail-fast-tests --cache .dart_tool/mutation_cache -f json`.
- **Published JSON evidence works end to end.** The reader accepts the 2.0.0
  top-level `mutants` schema and `ruleId`, JSON-only measurements bind their
  head and file evidence, resume recognizes JSON reports, summaries grade them,
  and shard aggregation accepts JSON without an xunit sibling. `undetected`
  remains a survivor while `timeout` and `notCovered` remain blocked evidence.

### Changed

- **Accumulated reliability fixes from PRs #59–#65 are included in this
  release.** Working-tree guards fail closed on unreadable status and failed
  restores (#59); scope XML reads and rewrites stay in their containers and
  preserve comments (#60); Flutter measurement, sliding shard scheduling,
  cleanup on throws, malformed-report handling and command timeouts are covered
  (#61); federated manifests retain exclusion proofs and timeouts, artifact
  directories cannot collide, and malformed suite totals fail closed (#62);
  explicit root resolution, engine argument forwarding and structured report
  grading are included (#63); the module-size repair and API golden are current
  (#64–#65).

## [0.17.0] - 2026-12-20

### Added

- **`tree-guard --path <slice>`: the guard is scoped to what a sweep mutates.**
  The whole-tree form refused to start on any edit anywhere, so an unrelated
  change blocked a sweep. `--path` (repeatable) scopes both the check and the
  restore to the swept slice; no `--path` keeps the whole-tree behaviour.
- **`tree-guard --exec -- <command>`: check, run, restore, exit with the
  command's status.** An interrupted sweep still unwinds, which is the invariant
  a shell wrapper cannot keep without trapping and forwarding signals itself.
  The command runs in the caller's directory, as the shell guard it replaces did.
- **`3` is "cannot tell", distinct from "dirty".** `git status` that fails used
  to return an empty listing — indistinguishable from a clean tree, which is the
  one thing a guard must never report.

### Changed

- **A dirty tree now exits `3`, not `1`.** It is the code the fleet's
  `scripts/mutation_tree_guard.sh` already used, and this guard replaces that
  script, so an adapter reads one numbering instead of two. `4` now reports a
  restore that could not complete, where the old form returned `0`
  unconditionally.

## [0.16.0] - 2026-12-20

### Added

- **`ratchet --inventory <file>`: the budget constant is found, not assumed.**
  The constant was read from `test/mutation_scope_inventory_test.dart`, which is
  where zorphy keeps it and where codegen does not (its test is
  `test/release/mutation_scope_inventory_test.dart`). Together with
  `--registry`, the command now names both halves of a repo's layout, so the
  last repo-side copy of it can be deleted.

## [0.15.0] - 2026-12-19

### Added

- **`ratchet --registry <file>`: the backlog registry is named, not assumed.**
  `mutation-sweep-backlog.txt` was a constant, so a repo whose file is called
  something else (codegen's is `mutation-scope-exempt.txt`) had to keep a copy of
  the command that reads its own — the last reason a repo-side ratchet existed.
  The option also names the file in the error when it is missing.

## [0.14.1] - 2026-12-19

### Added

- **The queue reports `N file(s) already graded` before it picks a batch.** A
  ledger read wrongly is the one thing this command must never be, and every
  other number it prints is computed from that parse — so the parse's own size
  is on the line above the batch.

### Changed

- **One parser for a registry and a swept ledger.** Both files are `<path>` per
  line with `#` comments and an optional tab-separated note, and two copies of
  that rule made one of them carry an *equivalent* mutant: a comment counted as a
  path matches nothing downstream, so no test could see it. With a single
  `_sweptRows`, the change is observable and killed — the six survivors the first
  sweep left in `ratchet.dart` are all gone (131/131 mutants killed).

## [0.14.0] - 2026-12-19

### Added

- **`ratchet --swept <ledger>`: the inverted queue, so a repo can delete its own
  ratchet script.** `--registry` queues the files a repo *declared* out of the
  sweep; a swept ledger records the files a sweep already *graded* clean, so the
  queue becomes every scoped file the ledger does not name. That is the bigger
  hole of the two: a scope promotion changes a manifest, not a source, so a push
  run cancelled by the next merge leaves a file the manifest claims is covered
  and no sweep has ever touched. A clean batch appends itself to the ledger
  (comments preserved, rows sorted, repo-root-relative paths — a federated
  `../sibling/lib/b.dart` entry resolves to `sibling/lib/b.dart`); a batch that
  finds a survivor appends nothing and reverts the tree.

- **`ratchet --budget-constant <name>`: each queue lowers its own ceiling.** The
  constant a landed batch lowers is named by the caller, because the two queues
  answer different questions and one number cannot stand for both. zorphy's
  `mutationBacklogBudget = 0` read as "nothing outstanding" while 103 of its 210
  scoped files had never been graded — the registry was simply empty. A ledger
  run lowers `mutationUngradedBudget` instead, and a missing constant fails with
  that constant's name in the message.

### Fixed

- **A ratchet run with no `--swept` queues only the registry's rows.** Computing
  the ungraded set unconditionally turned a 0-row backlog into a whole-scope
  sweep the caller never asked for.

## [0.13.0] - 2026-12-19

### Added

- **`exclusions`: the bounded, measured replacement for a per-repo `EXCLUDES`
  array.** `zorphy/scripts/mutation_gate.sh` names nine emission files no
  manifest lists: nothing measured them, nothing scheduled them, and the
  ratchet's batch walk never touched them, so an exemption could be added
  without evidence and never worked down. The registry is a file
  (`mutation-exclusions.txt`, one `<path><TAB><reason>` row each) and every row
  can be probed: `--probe <path>` sweeps that file alone under
  `--probe-timeout`, records `promotable` / `excluded` / `timeout` / `no-report`
  in `mutation-exclusion-probes.txt`, and — on `promotable` — removes the row,
  adds the file to `mutation-scope.xml` and re-measures the weights. `--strict`
  fails on an unprobed row beyond `--budget` and on a row naming a file that is
  gone, so the queue only shrinks. An unreasoned or unparseable registry is a
  configuration error (exit 2), never a silent exemption.

- **`issues`: the survivors of a graded report, filed as one issue per mutant.**
  Identity is a 16-hex marker in the body, derived from path, line, mutator and
  mutated text, so a rerun comments on the issue already tracking that mutant
  instead of duplicating it; `--dry-run` and `--json` print without filing.
  This is the lane codegen's `mutation-secondary.yaml` and zorphy's ratchet each
  drove through their own filer script.

### Changed

- **The child-process plumbing moved to `gate_command/process.dart`.** The sweep,
  its timeout, the signal tree and the pipe drain are a separate responsibility,
  and `gate_command.dart` had reached the package's 600-line ceiling. The two
  public statics (`runChildProcess`, `sweepArguments`) stay as delegates.
- **`GateCommand` takes the invocation directory as a seam.** Resolving a
  relative `--worktree-root` used to be tested by assigning `Directory.current`,
  which is process-wide: whichever file `dart test` ran beside it was re-rooted
  mid-run, and `--emit-changed-config writes only the scoped files the diff
  touches` failed on a tree it never touched. The concurrent suite is green
  without `-j 1`.

### Fixed

- **`mutation-weights.txt` described a tree that no longer existed.** The last
  census was 12-17; `measure.dart` and `shard_plan.dart` changed on 12-18 and
  were never re-measured, so the table understated both (`shard_plan.dart` 54 vs
  149 mutants) and could not split a heavy file across shards.

## [0.12.2] - 2026-12-18

### Fixed

- **The reusable workflow's `auto` SDK detection reads every manifest the
  resolution reads.** A pub workspace resolves its members from the root, so a
  pure-Dart root with one Flutter member still cannot resolve under the
  standalone Dart SDK. `auto` now scans the root `pubspec.yaml`, each
  `workspace:` entry and every `packages/*` package before choosing. A test
  also pins the guard's `is_flutter` output to the detection step, so renaming
  that step can no longer silently regress a Flutter caller to the Dart SDK.

## [0.12.1] - 2026-12-18

### Fixed

- **A Flutter caller gets Flutter provisioned in the reusable workflow.**
  `reusable-mutation.yml` resolved the caller's dependencies before any Flutter
  setup, so a Flutter package's `pub get` failed ("Because <pkg> depends on
  flutter from sdk which doesn't exist") and the sweep never started. The
  workflow now installs the SDK the caller actually needs, read from the
  caller's own `flutter:` constraint, before resolving — and stays a no-op for a
  pure-Dart caller.

### Added

- **`--shard-budget <n>` divides a heavy file across shards.** One file
  heavier than the per-shard job cap could never be swept, whatever the shard
  count or the weights: `ShardPlan.partition` assigns whole files, so the
  shard owning it carried its entire mutant mass and hit the job timeout. With
  a budget, such a file becomes several `(file, line-range)` units and the
  emitted shard manifest narrows it with `<lines begin end/>` whitelists,
  using the per-line census `--measure-weights` now records as `# mutant-line`
  rows. Without a budget the plan is byte-identical; the shards' file lists
  still union to the scope, so `--aggregate-shards` is unchanged; and a budget
  no packing can meet, a per-line sum that disagrees with the file total, or a
  line heavier than the budget fails closed (exit 2).
- **`--auto-scope`.** Discovers the scope from the tree instead of a manifest:
  every hand-written Dart source under `lib/` (each federated package's
  `lib/` with `--auto-workspace`), excluding generated outputs
  (`*.zorphy.dart`, `*.g.dart`, `*.zfa.dart`, `*.freezed.dart`, and files
  opening with `// GENERATED BY zuraffa_codegen`) and export-only barrel
  libraries. The synthesized manifest carries `<commands>` and the workspace
  routing, so it sweeps, shards and emits like any other manifest.
- **`--changed-only`.** Narrows the resolved scope to the files the
  `--base`/`--head` diff touches, through the same resolver
  `--emit-changed-config` uses (a manifest promotion counts as touched). A
  diff that touches no scoped file skips the gate with exit 0.
- **`zmutation_gate init` / `zmutation_gate sync`.** `init` writes the
  canonical manifest, an optional measured `mutation-weights.txt` and a
  ten-line caller workflow; `sync` reconciles an existing manifest in place
  (adds new sources, prunes deleted ghosts, surfaces inert exclusions)
  without rewriting a document already in sync.
- **`.github/workflows/reusable-mutation.yml`.** A `workflow_call` template
  with `mode: diff | sharded`, `auto-scope`, `auto-workspace`, `shards`,
  `min-kill-rate`, `aggregate-shards`, clean-tree guarding, minimal
  permissions and SHA-pinned actions.

### Changed

- **`ShardPlan` stores `ShardUnit`s.** The exported constructor changed from
  `ShardPlan(List<List<String>>)` to `ShardPlan(List<List<ShardUnit>>)`, so a
  consumer that constructs a plan directly breaks at compile time (callers of
  `ShardPlan.partition` are unaffected). The no-budget partition is
  byte-identical, but the Dart API is not: this is a breaking API change and
  ships in the next minor release.

### Fixed

- **`init` validates every target before writing anything.** A tree with an
  existing `.github/workflows/mutation.yml` but no manifest used to exit 2
  having already written `mutation-scope.xml`, so the next run refused with
  the wrong error; the workflow check now runs first and a refused run leaves
  no partial scaffold.
- **`--emit-shard-config` exits 3 when the slice owns no scope file**, keeping
  exit 2 for a genuine configuration error (malformed spec, unreadable
  manifest or weights). The reusable workflow only treats 3 as "nothing to
  sweep"; any other failure fails the step instead of leaving the job green.
- **The reusable workflow checks the tree is clean before `dart pub get`**, so
  a rewritten `pubspec.lock` is not reported as pre-existing checkout dirt.
- **Workflow inputs reach the shell through `env:`, never spliced into the
  script**, so a caller-supplied ref or mode cannot inject commands.
- **The scaffolded caller workflow and the reusable workflow's header pin
  `@master`**, the repository's default branch (there is no `main` ref).

## [0.12.0] - 2026-12-13

### Added

- **Federated multi-package scope routing.** A scope manifest may now carry
  `<package root="packages/foo" test-command="flutter test --concurrency=2"/>`
  blocks alongside its `<commands>` manifest. `MutationScope.packageFor` routes
  a path to its nearest enclosing package, and an emitted diff slice carries the
  routing of the files it keeps. Single-package manifests are unchanged: no
  `<package>` block means no routing, which is every manifest written before
  this release (`zorphy`, `zuraffa_core`, `zuraffa_codegen`).
- **`--auto-workspace`.** Discovers the root package and every federated
  sub-package (`workspace:` entries in the root `pubspec.yaml` and `packages/*`
  directories carrying a `pubspec.yaml`) and selects `flutter test
  --concurrency=2` for a Flutter package, `dart test -j 2` otherwise. Explicit
  `<package>` blocks win per root.
- **`--run` routes a federated sweep.** Each package's changed files are swept
  in that package's directory with that package's own test command, and the
  per-package reports aggregate into one verdict, so a mutant in
  `packages/foo/lib/` is graded by `packages/foo`'s suite rather than a root
  suite that never imports it.
- **`--min-kill-rate <0..100>` (default `100`).** A diff-only Tier 2/3 PR gate
  may pass a lower floor than the Tier 1 100% gate. A diff that touches no
  scoped `lib/` file reports `SKIPPED: diff touches no scoped files` and exits
  `0`; an empty report never passes on the rate alone.

### Fixed

- **`--emit-changed-config` honors `--lib-path` for manifest promotions.**
  The promotion widening added in 0.11.x (#981) emitted every entry the head
  manifest gained over the base's, including one naming another repository's
  tree: a sweep handed that slice would try to mutate a path outside its write
  namespace. A declared `--lib-path` now bounds the widening. The 0.11.x
  widening itself is recorded here because the 0.11.0/0.11.1 notes did not
  describe it.

## [0.11.1] - 2026-12-11

### Fixed

- **The emitted shard config is well-formed XML (#9).** A comment carrying `--`
  or a trailing `-` produced an XML document no parser accepts, so a shard's own
  config could not be read back.
- **`--aggregate-shards` grades only what the artifacts prove (#12).** A shard
  with no report is no longer counted as clean: a missing or unreadable artifact
  is reported as missing, so the aggregate cannot turn an unrun slice into a
  pass.

## [0.11.0] - 2026-12-11

### Added

- **`--aggregate-shards DIR --shards N` grades a sharded sweep from the
  artifacts it left on disk.** Every repo used to hand-roll this in CI shell: a
  `for` loop over `shard-reports/mutation-shard-*`, a count against the matrix,
  a `tr -d` of each `mutation-run.head` against HEAD, a `sort` of the union
  against the manifest, and then a `cat` of the per-shard verdicts. Three
  copies of that loop is how one repo ends up accepting a stale shard, or a
  shard short, while the fifteen green ones are read as the verdict.

  `ShardAggregate` is the model and it is pure: the caller reads the files, the
  aggregate decides. It reports the ways a sharded sweep lies — `expected at
  most N shard artifacts, found M`, a shard `swept <sha>, but the commit under
  test is <sha>`, `no shard swept <file>`, `<file> was swept but is not in the
  scope manifest` — together, in a stable order, rather than the first one a
  shell loop happened to hit. A subdirectory with no xunit report is a gate
  failure, never a skip.

### Fixed

- **The sharded aggregate no longer passes what its own pipeline cannot
  prove.**
  - The shard job now writes `mutation-shard-files` (the emitted shard
    config's scope, via `--list-scope`), so the union check sees what each
    shard swept instead of reporting every scoped file unswept.
  - A sweep of empty reports fails: `0 mutants` passes only under
    `--allow-zero-mutants`, once the shard file lists cover the scope.
  - `--strict` is honored in the aggregate path: a file in a shard's slice
    with no per-mutant row fails, and a totals-only report that cannot prove
    per-file counts is refused rather than read as non-strict.
  - `--shards` is one-sided: more artifacts than the matrix declared is
    named, while fewer is fine when the union covers the manifest (a slice
    that owns no file uploads nothing).
  - A missing `mutation-run.head` or `mutation-shard-files` is named as
    missing, and `--expect-head ''` means HEAD rather than a commit no shard
    can match.

  Measured: `lib/src/shard_aggregate.dart` is 14 mutants, all killed, so it
  enters `mutation-scope.xml` in this release (rule 6) rather than the backlog.

### Notes

- `zorphy`/`zuraffa_core`/`zuraffa_codegen` can drop their aggregation step for:

  ```
  dart run zuraffa_mutation_gate:zmutation_gate --aggregate-shards shard-reports --shards 16
  ```

## [0.10.0] - 2026-12-10

### Added

- **`--command-timeout SECONDS` bounds each mutant's test command in the
  manifest this run emits**, with `MUTATION_COMMAND_TIMEOUT` as the fallback so
  a local run needs no workflow change. The scope file is never edited: the
  rewrite happens on the copy a shard or a diff sweep runs against, and the
  default resolves from the manifest itself rather than a constant here -
  `zuraffa_core` declares `timeout="900"`, so 900 stays the answer when nobody
  asks for another. Measured: default `900`, `--command-timeout 1800` writes
  1800, `MUTATION_COMMAND_TIMEOUT=2400` writes 2400, and the source scope file
  still reads 900 in all three cases.

  It exists because a bound that is generous for one sweep is tight for eight:
  the same 900 seconds covers a 25-second mutant on an idle machine and a
  25-second mutant competed for by eight shards on eight cores. `--run` honours
  it too, on a copy written under `--out`, rather than taking a flag and
  discarding it.

## [0.9.0] - 2026-12-10

### Changed

- **No job caps its own wall clock.** Every `timeout-minutes` in this
  repository's workflows is gone; each job inherits GitHub's 360-minute ceiling.
  A job-level cap cannot tell a slow sweep from a hung one, and when it guesses
  wrong the job is killed half-done: a mutation shard loses every mutant it had
  already proved, and the run reports "not killed" for a file whose tests never
  ran — a cancel wearing a verdict. Work that cannot finish inside six hours is
  a signal that the unit is too wide (a shard-count or batch-size question), not
  a reason to re-add a cap.

### Note

This release changes CI policy only. The library surface — `mutation_test`
invocation, scope parsing, shard partition, report grading — is unchanged from
0.8.0, so a consumer pinned to `^0.8.0` gains nothing functionally by moving.
The bump pins the wall-clock rule for the three repositories that consume it.

## [0.8.0] - 2026-12-08

### Fixed

- **The mutant census does not grade.** `--measure-weights` used to rewrite the
  scope's `<commands>` to `true` and run a real sweep — one process per mutant
  and one in-place rewrite of each scoped source per mutant, so a counting run
  that died half-way left a mutated source in the tree and measured a document
  nobody runs. It now sweeps `mutation_test -d/--dry`: no test command runs
  (`checkTests` returns on dry), every mutant is recorded `Undetected` before
  `system.writeFile`, and `createReport` still writes the per-file rows the
  table is counted from. The two invocations are separate seams
  (`drySweepRunner` / `sweepRunner`) and the argv is named
  (`GateCommand.sweepArguments`), so the `-d` is asserted instead of reached.

  A census also clears every `*.xml` out of its out dir before it sweeps, so a
  run that aborts before `createReport` cannot leave the previous census's
  report to be counted as this one's mass table. The exit code is deliberately
  not the guard: `-d` records every mutant `Undetected`, so `mutation_test` exits
  non-zero on a *successful* census.

### Changed

- **`--survey` runs the whole `<commands>` ladder, not its first leg.**
  `MutationSurvey` takes a `commands` list and emits one `<command>` per entry,
  in document order, and `--command` is repeatable. The old field held a single
  command, and the resolver read it with `firstMatch` — so on a manifest that
  ladders a cheap suite ahead of the expensive one, the survey graded every
  mutant against the cheap leg alone and printed the rest as survivors. zorphy
  #826 hit exactly that: `hierarchy_resolver.dart` was reported with twelve
  survivors, six of them killed by tests in the second leg
  (`dart test test/parser/... test/emission/issue_823_...`), which the survey
  never ran. A survivor list that names mutants the scope's own suite kills is a
  false finding about the tests, and rule 14 says the answer to a survivor is
  never the scope.

  `mutation_test` itself has always ladders correctly — it runs each `<command>`
  and stops at the first that fails — so this was an instrument-only defect: the
  gate was reporting on a suite it had decided not to run.

## [0.7.0] - 2026-12-07

### Added

- **The gate is now gated by itself.** `mutation-scope.xml` scopes the two
  sources whose sweeps are clean — `evidence_grade.dart` (19 mutants) and
  `mutation_survey.dart` (12) — and `verify.yml` sweeps them in two mass-weighted
  shards, grades the xunit report and checks that the shard union covers the
  manifest exactly. The other five sources are measured and declared in
  `mutation-sweep-backlog.txt`, which `test/mutation_scope_inventory_test.dart`
  holds against the scope: every hand-written source is swept or declared, never
  neither and never both.

  This was the one hole none of the three consuming repositories could cover. A
  survivor here is not a defect in a downstream project — it is a defect in the
  instrument every downstream verdict rests on. `evidence_grade.dart` had eight:
  three of them (`failures +=` → `=`, `errors +=` → `=`) would have made a report
  with survivors in an earlier suite grade as clean. They are killed now, with
  the summary arithmetic (`tests - notKilled`) and the two exact message texts the
  callers read.

- **`scripts/mutation_scope_delta.sh`, byte-identical in all four repositories.**
  It answers "does this diff change anything the sweep judges?" once: any `lib/`
  tree, the registries, the gate scripts, and manifests judged by the file set and
  test command they declare. `--gated-prefix` names the trees a lane owns, so
  zorphy's two gates do not fire on each other's changes; with no manifest named
  it judges every manifest the tree actually has.


- **`--survey`: name the survivors instead of grading them.** `--file` (or the
  whole scope) is swept with `--command` (or the manifest's own `<command>`),
  and every survivor is printed as `file:line  mutator` with the `was:`/`now:`
  texts the report carries. Exit `0` clean, `1` survivors, `2` misconfigured —
  the same vocabulary as the gate, so a script can tell the three apart.

  This is the loop that turns a red shard into a diff, and it was a shell script
  per checkout before: build a one-file manifest, run `mutation_test`, parse the
  xunit failure bodies by hand. Pairing a file with its own mirror test as the
  command makes it cheap enough to run in a loop, and it is sound as a probe —
  a mutant a mirror test kills is killed by the full scope command too, so a
  clean survey proves the file is clean under the real command.

- **`--emit-changed-config`: a push sweeps the diff, not the scope.**
  `--base`/`--head` plus a path writes the same manifest with only the scoped
  files the diff touches, commands and exclusions intact. `zorphy`'s post-merge
  sweep ran the whole 60-file scope serially and was cancelled by GitHub's
  six-hour per-job cap at exactly 6h00m14s; a diff-scoped sweep finishes in
  minutes and grades the same commit. The manifest is written in its package's
  spelling while a diff is repo-relative, so each entry is re-rooted through the
  config's own directory before the intersection — otherwise the slice is empty
  and a push silently sweeps nothing.

## [0.6.0] - 2026-12-07

### Changed (breaking)

- **A shard cannot be graded, only swept.** `--shard i/n` together with
  `--report` is now a usage error that names the replacement. One scope has two
  partitions: a sweep splits by the measured mass table (`--weights`), while a
  grading `--shard` re-derives a round-robin slice from the scope. As soon as a
  consumer adopted the census, the gate started demanding a report for files
  another shard had swept, and *every* shard of `zuraffa_core` went red with
  "the report does not include every scoped source file". Grade the config the
  sweep actually ran (`--config`/`--scope shard-config.xml`); `--shard` keeps its
  uses for `--run` and for `--emit-shard-config`/`--emit-shard-plan`.

### Fixed

- **Zero-weight files no longer stack on one shard.** The lightest-shard search
  compared load only, and a zero-weight file adds none, so the same index won
  every iteration: a sparse weights table put 51 of `zuraffa_core`'s 52 scoped
  files on shard 1. Ties now break by fewest files, then index, so zero-mutant
  files (barrels, classes with no operator to flip) spread across the shards.

## [0.5.1] - 2026-12-07

### Fixed

- **The diff starts at the merge base, not the base ref's tip.** `--base` was
  diffed two-dot (`<base>..<head>`), so every commit the base branch landed since
  the change forked read as a change of the change's own: a gated file mainline
  edited appeared in the diff, and the gate demanded evidence for work nobody in
  the diff did. A docs-only PR open across a mainline lib change was the shape
  that broke — `feat/issue-808` was reported as changing
  `contract_test_ast_emitter.dart`. `_changedFiles` now resolves
  `git merge-base <base> <head>` and diffs from there, falling back to the ref as
  given when no common ancestor exists (a shallow clone must not turn a false
  positive into a silent pass).

## [0.5.0] - 2026-12-07

### Added

- **`--measure-weights <out>`** — the mutant *census*. It runs the scope's own
  sweep with a no-op test command, so every mutant is reported instead of
  graded, and writes the `<path> <count>` table `--weights` already consumes
  (a scoped file that produces none is written as `0`, so an incomplete table
  cannot hide behind the files that did mutate). Splitting a scope by file count
  is what makes one shard hit a wall clock while its siblings idle; this is the
  measurement that lets the partition be balanced by mass.

  *Superseded in 0.8.0:* the census no longer substitutes a command.

- **`--emit-shard-plan <i>/<n>`** — the files and mutant mass a slice owns, so a
  CI log shows whether the shard count fits the scope.

## [0.4.1] - 2026-12-07

### Added

- `--list-scope`: print the resolved scope files, one per line, and exit. The
  sharded CI aggregators prove "the union of the shards IS the scope" against
  this list, and each repo used to compute it with its own resolver.

## [0.4.0] - 2026-12-07

### Added

- **Generated-part exclusion is a rule of the gate, not a per-repo filter.**
  `MutationScope` refuses `*.zorphy.dart`, `*.g.dart` and `*.zfa.dart` unless
  `--include-generated` is passed: a survivor in builder output is a *generator*
  defect, and each repo covers those files with the contract suite the same
  descriptors emit. Three repos used to implement that in three resolvers — the
  third one kept generated parts out only because it filtered at runtime.
- **`--run <config>`: the package drives `mutation_test` itself.** It sweeps the
  given config into `--out`, finds the xunit report the tool wrote, and grades
  it, so a repo no longer needs its own runner. The report is located rather
  than pinned to a filename the tool owns.
- `--run` and `--report` together are a usage error (one sweeps, the other
  grades).

### Changed

- `MutationScope.resolve` and the CLI's explicit-file path share one `admits`
  predicate, so `<exclude>` proofs and the generated-output rule cannot disagree
  about what is in scope.

## [0.3.0] - 2026-12-07

### Changed (breaking)

- The scope manifest is read as the **report's** namespace and never re-rooted:
  `mutation_test` writes each file's `classname` exactly as the manifest spells
  it, so entries stay verbatim. `--scope-prefix` is gone — it produced a
  manifest that could not match its own report, so every completeness pass
  failed with a path the sweep never emitted.
- The diff scope is exclusion-driven: a change under `--lib-path` that matches
  an `--exclude` glob (the proof layer a declaration calls intractable) is
  exempt; anything else fires the gate. Manifest membership no longer decides
  it, which is what lets a repo-root manifest keep package-relative entries.
- `MutationScope.resolveOnDisk` is removed: it silently dropped entries whose
  path did not exist relative to the gate's cwd, turning a mis-rooted manifest
  into a green sweep over nothing.

### Fixed

- A malformed `--shard` / `--emit-shard-config` spec exits 2 with a
  `mutation_gate:` line instead of throwing an uncaught `FormatException` that
  surfaced as exit 255 and read as a gate failure.
- `--require-report` forces verification even when the diff reaches nothing
  gated, so a caller that demands evidence cannot be handed the no-op pass.
- The completeness pass accepts a `0 / 0` row in the HTML report as coverage —
  and only `0 / 0`: a row with counts means the file was mutated and its
  mutants are still owed by the xunit report.

## [0.2.4] - 2026-12-07

### Added

- `--allow-zero-mutants` + `--zero-mutant-evidence <html>` — a sweep that
  produced no mutants may pass when the completeness report names every scoped
  file (a shard of pure barrels). Without the evidence, zero mutants still
  fails: an empty report is not a green.

### Fixed

- A missing scoped file is reported with the package-relative path the repo's
  own tests and CI logs use, not the prefixed one.

## [0.2.3] - 2026-12-07

### Fixed

- `xml: ^7.0.0` instead of `^6.5.0`. `mutation_test 1.8.1` pins `xml ^7.0.0`, so
  the narrower constraint made the package and the sweep tool that every
  consumer already depends on mutually unsatisfiable — the gate could not be
  added to the repos that run it.

## [0.2.2] - 2026-12-07

### Added

- `--scope-prefix <p>` — the repo-root spelling. A manifest that lives at the
  repo root names package-relative paths (`lib/src/x.dart`) while git reports
  repo-relative ones (`zorphy/lib/src/x.dart`); the prefix reconciles the two
  without either side rewriting the manifest.
- `--require-cover` — every scoped file must appear in the report, or the gate
  fails listing the files it never saw.
- `--head-marker <file>` — the recorded run marker must equal the current HEAD,
  so a stale report cannot pass against a newer tree.

## [0.2.1] - 2026-12-07

### Added

- `--root <dir>` — every path (scope manifest, report, output, `git diff`) is
  resolved against this root, and the process `chdir`s to it. A repo whose gate
  lives at the repository root can now run this package from the package
  directory that supplies it, which is what the shim in `zorphy` does.
- `MutationScope.resolveOnDisk()` — an explicit `<file>` list is resolved against
  the filesystem, not against a `lib/` scan. A repo-root manifest names
  `zorphy/lib/...`, which a `lib/` scan from the package directory never sees.

### Changed

- Messages are prefixed `mutation_gate:` rather than `zmutation_gate:`: the
  repos' CI logs and their gate tests speak that name.

## [0.2.0] - 2026-12-07

Adds the evidence and diff-scoping modes the three repos' gates actually run, so
a repo's gate can be this CLI instead of a 300-line shell script.

### Added

- `EvidenceGrade` — grades a committed `mutation_test -f xunit` report on its
  summed `<testsuite tests/failures/errors>` attributes. `failures + errors` is
  the not-killed count, a killed mutant is in neither, and the totals must be
  summed across every mutator suite: reading only the first suite is how a gate
  reports 100% while survivors sit in the second one. Zero mutants is a failure,
  not a pass.
- `--base` / `--head` / `--lib-path` — diff scoping. A change that touches no
  file in the mutation scope under the gated library trees passes without
  evidence; a change that reaches the scope demands it. An unreadable diff range
  is a configuration error (exit 2), never a pass.
- `--require-report` — a report is mandatory evidence; a missing one fails the
  gate (exit 1) instead of silently grading nothing.
- `--scope` — alias for `--config`, the spelling the repos use.
- `--emit-shard-config <i>/<n> --emit-out <path>` — write a shard's manifest to
  a file (stdout when `--emit-out` is omitted). A shard that owns no scope file
  is a hard failure here, unlike the gating path where an empty slice is a
  legitimate 0/0.

### Changed

- Report grading prefers suite totals and falls back to mutant rows, so both a
  real `mutation_test` report and a hand-built fixture grade correctly.

## [0.1.0] - 2026-12-07

First release: the shared gate extracted from the three repos' forked
implementations.

### Added

- `MutationScope` — reads `mutation-scope.xml` (explicit `<file>` lists and
  `<include>` globs plus `<exclude><regex>` proofs), resolves the sweep set,
  and exposes `ghostEntries` / `inertExclusions` for the two ways a manifest
  rots.
- `ShardPlan` — deterministic partition of the scope into N slices, LPT
  mass-weighted when weights are known, round-robin otherwise; emits the
  per-shard manifest that keeps every exclusion proof.
- `MutationWeights` — the mutant-mass manifest (`<path> <count>` lines).
- `MutationGrade` — grades a `mutation_test` xunit report: killed, excluded by
  proof, survived, and the scoped files that produced no mutant at all.
- `GateCommand` — one CLI: `--config`, `--shard k/n`, `--emit-shard-config k/n`,
  `--report`, `--weights`, `--out`, `--strict`, `--json`. Exit codes `0` pass,
  `1` survivor, `2` configuration error.

### Notes

- Extracted from `zorphy`'s and `zuraffa_core`'s `scripts/mutation_gate.sh` and
  `zuraffa_codegen`'s `tool/mutation_gate.dart`, which were three forked
  implementations with three shard counts and, in one repo, a second mutation
  engine.
