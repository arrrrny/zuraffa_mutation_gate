#!/usr/bin/env bash
# Does this diff change WHAT the mutation sweep judges?
#
# One authority for the question. It used to be answered twice, inline in
# `.github/workflows/ci.yaml`: the aggregate job matched source trees plus the
# scope manifest, the backlog registry and the probe record, while each shard job
# matched source trees plus the scope manifest only — two regexes over the same
# diff, free to disagree. This script is that decision, named, tested
# (`zorphy/test/release/mutation_scope_delta_test.dart`) and called from both
# jobs.
#
# A scope manifest is not the file set. `zorphy/mutation-scope.xml` groups its
# entries and edits their comments, and reordering or re-indenting it changes no
# mutant: arrrrny/zorphy#817 touches only blank lines and one entry's position, so
# the old filename match scheduled sixteen shard sweeps — roughly 24 shard-hours —
# to re-prove 2,564 mutants that both sides of the diff judge identically. The
# manifest therefore counts only when its `<file>` set or its `<commands>` block
# actually differs from the base's.
#
# Usage:
#   scripts/mutation_scope_delta.sh <base-ref> [manifest ...]
#     [--gated-prefix <path>]...
#   `--gated-prefix` restricts "a lib source changed" — and the weights table —
#   to the trees this gate owns.
#   zorphy runs two gates over one diff (the package and the migrator), and a
#   change under `zorphy_migrator/lib/` must not fire the zorphy sweep. With no
#   prefix, any `lib/` tree counts — which is what a single-package repo wants.
#     Exit 0 and print `required=true` when the diff `base...HEAD` changes what is
#     judged; print `required=false` when it cannot. Exits 2 when the base ref is
#     unresolvable — a gate that cannot read its own diff must not answer "no".
#
# Defaults: every manifest in the fleet's two shaped packages.
set -euo pipefail

# The manifest paths and the diff base belong to the caller's repository, not to
# this script's location: a test builds a throwaway repo and runs the script
# there. CI invokes it from the repository root, which is what the defaults name.
if [ $# -lt 1 ]; then
    echo "usage: mutation_scope_delta.sh <base-ref> [manifest ...]" >&2
    exit 2
fi

base="$1"
shift

prefixes=()
manifests_args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --gated-prefix) prefixes+=("$2"); shift 2 ;;
        *) manifests_args+=("$1"); shift ;;
    esac
done

if [ ${#manifests_args[@]} -gt 0 ]; then
    manifests=("${manifests_args[@]}")
else
    # No manifest named: judge every manifest this repository actually has. The
    # three shapes are zorphy's two packages, zuraffa_core's single root manifest
    # and zuraffa_codegen's catalog / di-bootstrap manifests, and only the ones
    # present are compared — a missing file would otherwise answer "unchanged".
    manifests=()
    for candidate in mutation-scope.xml zorphy/mutation-scope.xml \
        zorphy_migrator/mutation-scope.xml mutation-scope-catalog.xml \
        mutation-scope-di-bootstrap.xml; do
        [ -f "$candidate" ] && manifests+=("$candidate")
    done
fi

if ! git rev-parse --verify -q "$base^{commit}" >/dev/null; then
    echo "mutation_scope_delta: cannot resolve base ref '$base'" >&2
    exit 2
fi

changed="$(git diff --name-only "$base"...HEAD || true)"

# Files whose content IS the verdict: a change here can introduce or remove a
# mutant, or change the meaning of the sweep itself.
#
# Deliberately repository-neutral — any `lib/` tree at any depth, any scope
# manifest (handled below, by content), both registries and every gate script —
# so the same file serves
# zorphy (three packages), zuraffa_core (one package at the root) and
# zuraffa_codegen (one package plus generated trees) with no per-repo regex. A
# manifest is NOT here: it is judged by what it lists, further down.
#
# The weights table is here, and it is not a source: it is the *partition* the
# shards are held to, so an edit that moves one file's mass re-plans every slice
# without touching a single mutant. Left ungated, a table-only diff reported
# `required=false`, and the plan job that would have shown the new partition —
# the proof the aggregate rests on — never ran (issue #856).
#
# It is scoped by `--gated-prefix` for the same reason the `lib/` half is: the
# table a gate owns lives in that gate's tree (zorphy keeps
# `zorphy/mutation-weights.txt`), so a partition edit the zorphy sweep must
# re-prove cannot fire the migrator sweep over mutants it judges identically.
# With no prefix — a single-package repository — the table is at the root and
# there is no second gate for an edit to fire, so it counts wherever it is.
if [ ${#prefixes[@]} -gt 0 ]; then
    prefixed="^($(printf '%s|' "${prefixes[@]}" | sed 's/|$//'))"
    lib_alternation="${prefixed}lib/"
    weights_alternation="${prefixed}"'mutation-weights\.txt$'
else
    lib_alternation='(^|/)lib/'
    weights_alternation='mutation-weights\.txt$'
fi
gated="${lib_alternation}|${weights_alternation}"'|mutation-sweep-backlog\.txt$|mutation-exclusion-probes\.txt$|scripts/mutation_(gate|test_command|tree_guard|scope_delta)\.sh$'

if printf '%s\n' "$changed" | grep -Eq "$gated"; then
    echo "required=true"
    echo "mutation_scope_delta: a gated source, registry or gate script changed" >&2
    exit 0
fi

# A manifest counts only when what it judges changed. `grep -o` on both sides, in
# the same C collation, so the comparison is over the set rather than its layout;
# `|| true` because a manifest with no `<commands>` block is legal and `grep`
# exits 1 on no match under `set -e`.
for manifest in "${manifests[@]}"; do
    if ! printf '%s\n' "$changed" | grep -qx "$manifest"; then
        continue
    fi
    files_before="$(git show "$base:$manifest" 2>/dev/null \
        | grep -o '<file>[^<]*</file>' | LC_ALL=C sort || true)"
    files_after="$(grep -o '<file>[^<]*</file>' "$manifest" | LC_ALL=C sort || true)"
    commands_before="$(git show "$base:$manifest" 2>/dev/null \
        | sed -n '/<commands>/,/<\/commands>/p' || true)"
    commands_after="$(sed -n '/<commands>/,/<\/commands>/p' "$manifest" || true)"
    if [ "$files_before" != "$files_after" ]; then
        echo "required=true"
        echo "mutation_scope_delta: $manifest judges a different file set" >&2
        exit 0
    fi
    if [ "$commands_before" != "$commands_after" ]; then
        echo "required=true"
        echo "mutation_scope_delta: $manifest runs a different test command" >&2
        exit 0
    fi
    echo "mutation_scope_delta: $manifest changed, but it judges the same files by the same command" >&2
done

echo "required=false"
exit 0
