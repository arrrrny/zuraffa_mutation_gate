# Bug Assessment: orphaned sweep children, a writes-only tee, and an unreadable report

- **Slug**: orphaned-child-race
- **Created**: 2026-12-20
- **Source**: https://github.com/arrrrny/zuraffa_mutation_gate/issues/71
- **Verdict**: valid
- **Severity**: high

## Report (verbatim or summarized)

URL trust policy: URL `https://github.com/arrrrny/zuraffa_mutation_gate/issues/71`,
host `github.com` — allowlisted, read through the authenticated `gh` CLI.

The sweep process runner can miss orphaned `dart test` grandchildren on kill,
`_TeeStdout` only forwards `write`/`writeln` and interleaves parallel shard
output, and `_measureSummary` drops `FileSystemException` handling.

## Symptom

- A killed or timed-out sweep can leave `dart test` workers running against a
  half-mutated tree: the teardown walk happens after the first kill, so a
  worker re-parented to init is no longer a descendant of the sweep pid.
- Any engine that writes through `stdout.add`, `writeAll`, `writeCharCode`,
  `supportsAnsiEscapes`, … crashes under `zmutation_gate measure`, because the
  shard-log tee answers every other member with `UnsupportedError`.
- A shard report that exists but cannot be read escapes `_measureSummary` as
  an uncaught `FileSystemException` instead of the configuration error
  (exit `2`) AGENTS.md rule 3 requires.

## Reproduction

1. `TeeStdout` crash: run `measure` with an injected sweep runner that calls
   `stdout.add(...)` / `stdout.writeAll(...)` inside its shard zone (the tee
   is the zone's stdout) — the runner throws `UnsupportedError`.
2. Unreadable report: let a shard write `mutation-test-report.json`, then
   `chmod 000` it; the summary's `readAsStringSync` throws uncaught instead of
   answering exit `2`.
3. Orphan race: sweep a child that spawns a SIGTERM-ignoring grandchild, then
   let the sweep timeout fire; the first pass signals the tree, the parent dies,
   the grandchild is re-parented and the SIGKILL pass cannot find it any more.

The measured red output of each reproduction is recorded in the PR body.

## Suspected Code Paths

- `lib/src/gate_command/process.dart:89-175` — `_runChildProcess` starts the
  child without a process group and cancels the SIGKILL timer as soon as the
  direct child exits.
- `lib/src/gate_command/process.dart:203-233` — `_signalTree` kills the group
  (which does not exist) *before* walking descendants; `_descendants` walks
  with `pgrep -P` while the tree is already dying.
- `lib/src/gate_command/measure.dart:454-476` — `_TeeStdout` forwards two
  members and throws for the rest of `Stdout`.
- `lib/src/gate_command/measure.dart:290-308` — every parallel shard shares
  the one `realStdout`, so chunk-level writes splice mid-line.
- `lib/src/gate_command/measure.dart:368-419` — `_measureSummary` catches only
  `FormatException`.
- `lib/src/gate_command/measure.dart:430-445` — `_measureNamespace` compiles
  `RegExp`s on every call.

## Root Cause Hypothesis

High confidence. Three independent defects:

1. The child is not a process-group leader, so `kill(-pid)` is a no-op
   (`ESRCH`), and the only reliable view of the tree is the `pgrep` walk taken
   before any process dies. The current order (kill group, walk, kill pid)
   walks a tree that may already be re-parented; the SIGKILL fallback is
   cancelled with the child's exit, so nothing reaps what ignored SIGTERM.
2. `_TeeStdout` was written for the two members the sweep happened to use, and
   `noSuchMethod` turns every other member into a crash instead of delegating.
3. `_measureSummary` mirrors the manifest reader's `FormatException` branch
   but not its `FileSystemException` branch.

## Proposed Remediation

**Preferred**:

- Start the sweep under `setsid` when the host has it (POSIX; execs in place, so
  pid and exit code are unchanged), giving the sweep its own process group.
- Snapshot descendants *before* signalling; keep that set for the SIGKILL
  pass; after a cut-short run, reap with a bounded SIGKILL loop over the group,
  the remembered set and a fresh walk.
- Implement full `Stdout` delegation in `_TeeStdout` (writes to both sinks,
  terminal properties from the real stdout) with per-tee line buffering so
  parallel shards cannot splice mid-line.
- Catch `FileSystemException` in `_measureSummary` → stderr diagnostic, exit 2.
- Hoist `_measureNamespace`'s three distinct `RegExp`s to top-level finals.

**Files likely to change**: `lib/src/gate_command/process.dart`,
`lib/src/gate_command/measure.dart`, `test/measure_command_test.dart`,
`test/gate_command_test.dart` (or a new process test file).

**Tests to add**: child-spawning teardown test (timeout, and signal through
the probe); tee forwarding for every required member; unreadable-report exit 2;
namespace regex reuse (behavioral equality).

## Risks & Considerations

- `setsid` is Linux-only as a binary; macOS falls back to the snapshot path.
- Line buffering delays a partial console line until its terminator or flush;
  the shard log (what `--progress` reads) is written through immediately.
- The reap loop must stay bounded and must never signal the gate's own group.

## Open Questions

- None blocking; the issue's acceptance checklist is the contract.
