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
    # and zuraffa_codegen's catalog / di-bootstrap manifests. A manifest counts
    # when it is in the worktree OR in the base: one this diff removed is still
    # a manifest to judge — its deletion is the scope change, and skipping it
    # would answer "unchanged" for exactly that PR.
    manifests=()
    # A manifest that exists in the base but was deleted in this diff is still
    # a manifest to judge: the deletion is the scope change, and skipping it
    # would answer required=false for exactly the PR that removed the sweep's
    # scope (review finding on #1530). Judge it, so the deletion hits DIFF.
    for candidate in mutation-scope.xml zorphy/mutation-scope.xml \
        zorphy_migrator/mutation-scope.xml mutation-scope-catalog.xml \
        mutation-scope-di-bootstrap.xml; do
        if [ -f "$candidate" ] || git cat-file -e "$base:$candidate" 2>/dev/null; then
            manifests+=("$candidate")
        fi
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
    # Escape each prefix's regex metacharacters and give it a trailing `/`, so
    # `a.b/` does not match `axb/` and `pkg` does not match `pkg_other/lib/`
    # (issue #114) — the same normalization the Dart delta applies.
    escaped=()
    for prefix in "${prefixes[@]}"; do
        normalized="$prefix"
        if [ "${normalized%/}" = "$normalized" ]; then
            normalized="$normalized/"
        fi
        escaped+=("$(printf '%s' "$normalized" | sed 's/[][\.^$*+?(){}|]/\\&/g')")
    done
    prefixed="^($(printf '%s|' "${escaped[@]}" | sed 's/|$//'))"
    lib_alternation="${prefixed}lib/"
    # The weights table, the exclusion registry and the pub manifest are the
    # same kind of input as the sources — they change what is swept or how it
    # resolves — so they join the mass alternation, prefix-scoped like the
    # sources when a prefix is supplied and anywhere otherwise (issue #114).
    mass_alternation="${prefixed}"'(mutation-weights\.txt|mutation-exclusions\.txt|pubspec\.(yaml|lock))$'
else
    lib_alternation='(^|/)lib/'
    mass_alternation='(mutation-weights\.txt|mutation-exclusions\.txt|pubspec\.(yaml|lock))$'
fi
gated="${lib_alternation}|${mass_alternation}"'|mutation-sweep-backlog\.txt$|mutation-exclusion-probes\.txt$|scripts/mutation_(gate|test_command|tree_guard|scope_delta|test_from_root)\.sh$'

if printf '%s\n' "$changed" | grep -Eq "$gated"; then
    echo "required=true"
    echo "mutation_scope_delta: a gated source, registry or gate script changed" >&2
    exit 0
fi

# A manifest counts only when what it judges changed. The old grep extracted
# `<file>…</file>` and the raw `<commands>` block, which matched commented-out
# entries and missed `<lines begin end/>` children and every other judged
# element. The canonical digest below parses the XML (python stdlib, comments
# and reordering ignored) and fails closed on malformed input; it covers the
# file set, the commands block, and the other element types the canonical
# schema judges (directories, includes, exclusions, packages, engines) —
# a fixed list today, so a future schema element would not be seen without a
# schema test (review nit on #1530).
manifest_delta() {
    # Prints SAME, or "DIFF <reason>". A non-empty side that is not well-formed
    # XML fails closed (DIFF), so a gate that cannot read its own manifest
    # never answers "no".
    python3 - "$1" "$2" <<'PY'
import os
import subprocess
import sys
import xml.etree.ElementTree as ET

base, manifest = sys.argv[1], sys.argv[2]

def canon(element):
    attrs = ' '.join(f'{k}={v}' for k, v in sorted(element.attrib.items()))
    # <commands> keeps its document order: the rung ladder is a ladder, and a
    # reorder changes what runs (review finding on #1530). Every other element
    # stays order-insensitive.
    kids = [canon(child) for child in element if isinstance(child.tag, str)]
    children = kids if element.tag == 'commands' else sorted(kids)
    text = (element.text or '').strip()
    head = element.tag + (f'[{attrs}]' if attrs else '')
    if not children:
        return head if not text else f'{head}:{text}'
    return f'{head}{{{"|".join(children)}}}' + (f':{text}' if text else '')

def shape(xml):
    root = ET.fromstring(xml)
    files, commands, parts = [], [], []
    def add(element):
        parts.append(canon(element))
    # Scoped files live under <files> only: <exclude><file> is an exclusion.
    for files_el in root.iter('files'):
        for f in files_el.findall('file'):
            files.append(canon(f))
            add(f)
    for directories_el in root.iter('directories'):
        for d in directories_el.findall('directory'):
            add(d)
    for element in root.iter('include'):
        add(element)
    # Exclusion proofs live under <exclude> only; their children are exclusions.
    for exclude in root.iter('exclude'):
        for child in exclude:
            if isinstance(child.tag, str):
                add(child)
    for element in root.iter('package'):
        add(element)
    for element in root.iter('engine'):
        add(element)
    for commands_el in root.iter('commands'):
        commands.append(canon(commands_el))
        add(commands_el)
    parts.sort()
    # files are compared order-insensitively; the returned list is sorted, so
    # a reorder alone does not masquerade as "different file set" (review).
    return '\n'.join(parts), sorted(files), commands

# Decide absence from existence, not content: a zero-byte manifest deleted in
# this diff is a removal (scope change), not "same empty" (review finding).
base_exists = subprocess.run(
    ['git', 'cat-file', '-e', f'{base}:{manifest}'],
    capture_output=True,
).returncode == 0
after_exists = os.path.exists(manifest)
if not base_exists and not after_exists:
    print('SAME')
    sys.exit(0)
if not base_exists or not after_exists:
    print('DIFF was added or removed')
    sys.exit(0)

# Both sides exist. A decode failure fails closed instead of reading as an
# empty side (review finding).
try:
    before_run = subprocess.run(
        ['git', 'show', f'{base}:{manifest}'],
        capture_output=True, text=True,
    )
    if before_run.returncode != 0:
        raise OSError('git show failed')
    before_xml = before_run.stdout
    with open(manifest, encoding='utf-8') as handle:
        after_xml = handle.read()
except (OSError, UnicodeDecodeError):
    print('DIFF is not valid XML (fail closed)')
    sys.exit(0)
try:
    before_digest, before_files, before_commands = shape(before_xml)
    after_digest, after_files, after_commands = shape(after_xml)
except ET.ParseError:
    print('DIFF is not valid XML (fail closed)')
    sys.exit(0)
if before_digest == after_digest:
    print('SAME')
elif before_files != after_files:
    print('DIFF judges a different file set')
elif before_commands != after_commands:
    print('DIFF runs a different test command')
else:
    print('DIFF judges a different scope or command')
PY
}

for manifest in "${manifests[@]}"; do
    if ! printf '%s\n' "$changed" | grep -qx "$manifest"; then
        continue
    fi
    verdict="$(manifest_delta "$base" "$manifest")"
    case "$verdict" in
        SAME)
            echo "mutation_scope_delta: $manifest changed, but it judges the same files by the same command" >&2
            ;;
        DIFF*)
            echo "required=true"
            echo "mutation_scope_delta: $manifest ${verdict#DIFF }" >&2
            exit 0
            ;;
    esac
done

echo "required=false"
exit 0
