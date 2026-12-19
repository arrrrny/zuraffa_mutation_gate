# Bug Assessment: _guarded sweeps an unreadable tree and drops a failed restore

- **Slug**: guarded-unreadable-tree-restore
- **Created**: 2026-12-19
- **Source**: https://github.com/arrrrny/zuraffa_mutation_gate/issues/54
- **Verdict**: valid
- **Severity**: critical

## Report (verbatim or summarized)

Two fail-closed invariants are bypassed in
`lib/src/gate_command/working_tree_guard.dart`:

1. `_WorkingTreeGuard.begin()` returns a guard with `known: false` when
   `git status` fails or times out, but `_guarded()` never checks
   `guard.known` — only `guard.dirty`, which is empty in that case. The sweep
   then runs in place against an unverified tree.
2. `guard.restore(log: log)` returns `Future<bool>`, and `_guarded()`
   discards it. A sweep that leaves mutated files on disk still reports its
   own exit code.

## Symptom

An unreadable `git status` is treated as a clean tree, and a restore that
could not put the tree back is treated as a successful sweep.

## Reproduction

Measured in the clone on master `b7f1d1c` (2026-12-19):

1. Corrupt `.git/index` in a scratch repo:
   `git rev-parse --show-toplevel` still answers the root (exit 0) while
   `git status --porcelain --untracked-files=no` exits 128
   (`fatal: .git/index: index file smaller than expected`) — the exact
   `known == false` shape.
2. `--run` with a fake sweep runner that records it ran:
   `dart test -j 2 test/gate_command_test.dart -n 'refuses to sweep when git cannot read the tree'`
   failed with `Expected: <2> Actual: <0>` on the unfixed tree.
3. Read-only swept directory after the fake sweep mutates a tracked file:
   `dart test -j 2 test/gate_command_test.dart -n 'a restore that cannot complete is not a green exit'`
   failed with `Expected: <2> Actual: <0>` on the unfixed tree.

Both tests pass after the fix; the pre-existing
`restores after a sweep throws` test still proves the `finally` runs on the
throw path.

## Suspected Code Paths

- `lib/src/gate_command/working_tree_guard.dart:20` — `_guarded()`, the
  caller that skipped both checks.
- `lib/src/gate_command/working_tree_guard.dart:71` —
  `_WorkingTreeGuard.begin()`, which produces `known: false`.
- `lib/src/gate_command/working_tree_guard.dart:99` — `restore()`, whose
  bool is the only signal that the tree was put back.
- `lib/src/gate_command/tree_guard.dart:50` — the `known` check the sweep
  path lacked (and `:54`, `:88` for the restore result).

## Root Cause Hypothesis

High confidence: `_guarded()` was written around the dirty-list branch only.
`known` and the `restore()` result were added later for `tree-guard`'s needs
and consumed there, but the sweep path was never updated to consume them.

## Proposed Remediation

**Preferred**: check `!guard.known` immediately after `begin()`, print a
stderr diagnostic naming the root, and return `null` so callers exit 2. In the
`finally`, capture the `restore()` result and set the sweep's exit code to
`null` (with a stderr line) when it is false. `null` already maps to exit 2 in
every caller (`run`, `--run --packages`, `--measure-weights`, `--survey`), and
an exception from the body still propagates after the `finally`.

**Files likely to change**:
- `lib/src/gate_command/working_tree_guard.dart`
- `test/gate_command_test.dart`

**Tests to add or update**:
- `guard.known == false` refuses to sweep without running the body.
- A failed post-sweep `restore()` is not a green exit.

## Risks & Considerations

- The restore-result handling lives in a `finally`: assigning the exit code
  there must not swallow an exception thrown by the body.
- A `null` exit code is a fail-closed 2, never a 0.

## Open Questions

- none
