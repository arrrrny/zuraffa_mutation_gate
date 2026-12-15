#!/usr/bin/env bash
# mutation_ratchet.sh — walk this package's mutation backlog down, unattended.
#
# The same ratchet `zorphy` and `zuraffa_codegen` run, on the same engine, for the
# one repository that had no self-completing path at all: the gate itself.
#
# The backlog (`mutation-sweep-backlog.txt`) is a to-do list of sources the sweep
# does not grade yet. This script works through it:
#
#   1. CENSUS   count each backlog file's mutants, so the batch is chosen by MASS
#               and not by filename order (366 mutants and 22 cost the same to
#               list, not to kill).
#   2. PROMOTE  the cheapest files that fit `--budget` move from the registry into
#               `mutation-scope.xml`.
#   3. SWEEP    this package's own test command runs against just those files.
#   4. VERDICT  zero survivors -> keep the promotion, REGENERATE the weights table
#               (a promoted file with no row partitions with mass 0) and lower
#               `mutationBacklogBudget` in the inventory test. Survivors -> put
#               every file back and report them by name.
#
# Nothing is ever "excluded" by this script: a file it cannot promote stays a
# declared to-do. That is the difference between a ratchet and a rubber stamp.
#
# Usage:
#   scripts/mutation_ratchet.sh [--budget <n>] [--max-files <n>] [--dry-run]
#
#   --budget      mutants allowed in one batch (default 60). The measured cost is
#                 ~4 s per mutant here (`dart test` is 3.7 s, so a batch is cheaper
#                 than in the other repositories), and 60 keeps one batch inside
#                 the job that runs it.
#   --max-files   files allowed in one batch (default 2).
#   --dry-run     print the batch and exit; change nothing.
#
# Exit codes: 0 = nothing to do or a batch landed, 1 = survivors reported,
# 2 = configuration/usage error.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
cd "$REPO_ROOT"

REGISTRY="mutation-sweep-backlog.txt"
MANIFEST="mutation-scope.xml"
WEIGHTS="mutation-weights.txt"
INVENTORY="test/mutation_scope_inventory_test.dart"
BUDGET=60
MAX_FILES=2
DRY_RUN=0
REPORT="${RATCHET_REPORT:-mutation-ratchet-survivors.md}"

while [ $# -gt 0 ]; do
    case "$1" in
        --budget) BUDGET="$2"; shift 2 ;;
        --max-files) MAX_FILES="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        *) echo "mutation_ratchet: unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -f "$REGISTRY" ] || { echo "mutation_ratchet: no registry at $REGISTRY" >&2; exit 2; }
[ -f "$MANIFEST" ] || { echo "mutation_ratchet: no manifest at $MANIFEST" >&2; exit 2; }

WORK="$(mktemp -d)"
cp "$REGISTRY" "$WORK/registry.bak"
cp "$MANIFEST" "$WORK/manifest.bak"

# Every early exit must put the registry, the manifest and the weights table
# back: a half-promoted batch (a file moved into the scope while its sweep never
# ran, or an interrupt mid-sweep) is worse than no batch at all. A successful
# run exits 0 and keeps the promotion. INT/TERM exit non-zero on purpose so the
# same EXIT trap restores before the job dies.
restore_backups() {
    if [ -f "$WORK/registry.bak" ]; then cp "$WORK/registry.bak" "$REGISTRY"; fi
    if [ -f "$WORK/manifest.bak" ]; then cp "$WORK/manifest.bak" "$MANIFEST"; fi
    if [ -f "$WORK/weights.bak" ]; then cp "$WORK/weights.bak" "$WEIGHTS"; fi
}
cleanup() {
    local status=$?
    if [ "$status" -ne 0 ]; then
        restore_backups
    fi
    rm -rf "$WORK"
    return "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- 1. CENSUS -----------------------------------------------------------------
# One census sweep over every backlog file: counts mutants without grading them.
# The census runs `mutation_test -d/--dry`, which records every mutant Undetected
# and executes no test command at all — so the `<commands>` leg below is never
# reached and rewrites nothing. It is here only because mutation_test rejects a
# config with no verification command; do not "restore" a `true` substitution to
# explain it, there is no substitution left to explain (issue #130).
# On zero backlog rows there is nothing to ratchet and this exits cleanly, so the
# scheduled job is a no-op the day the backlog reaches its floor.
mapfile -t BACKLOG < <(grep -vE '^\s*(#|$)' "$REGISTRY" | cut -f1 | sort -u)
if [ ${#BACKLOG[@]} -eq 0 ]; then
    echo "mutation_ratchet: the backlog is empty — nothing to do"
    exit 0
fi

{
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<mutations version="1.2">'
    echo '  <files>'
    printf '%s\n' "${BACKLOG[@]}" | sed 's|^|    <file>|; s|$|</file>|'
    echo '  </files>'
    echo '  <commands>'
    echo '    <command group="test" expected-return="0">true</command>'
    echo '  </commands>'
    echo '</mutations>'
} > "$WORK/backlog-scope.xml"

dart run bin/zmutation_gate.dart --config "$WORK/backlog-scope.xml" \
    --measure-weights "$WORK/weights.txt" --out "$WORK/census" >/dev/null 2>&1 || {
    echo "mutation_ratchet: census failed — a batch cannot be chosen without it" >&2
    exit 2
}
[ -f "$WORK/weights.txt" ] || {
    echo "mutation_ratchet: census wrote no weights" >&2; exit 2; }

# --- 2. PROMOTE (choose the cheapest batch) ------------------------------------
python3 - "$WORK/weights.txt" "$REGISTRY" "$BUDGET" "$MAX_FILES" > "$WORK/batch.txt" <<'PY'
import sys
weights, registry, budget, max_files = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
mass = {}
for line in open(weights):
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    path, count = line.rsplit(' ', 1)
    mass[path] = int(count)
rows = [l.split('\t')[0].strip() for l in open(registry)
        if l.strip() and not l.startswith('#')]
order = sorted(((mass.get(path, 0), path) for path in rows), key=lambda t: (t[0], t[1]))
batch, total = [], 0
for count, path in order:
    if len(batch) >= max_files:
        break
    if batch and total + count > budget:
        continue
    batch.append((count, path))
    total += count
for count, path in batch:
    print(f'{count}\t{path}')
PY

if [ ! -s "$WORK/batch.txt" ]; then
    echo "mutation_ratchet: no promotable batch within budget $BUDGET"
    exit 0
fi
echo "mutation_ratchet: batch (mutants, file):"
sed 's/^/    /' "$WORK/batch.txt"
[ "$DRY_RUN" -eq 1 ] && exit 0

# --- 3. SWEEP ------------------------------------------------------------------
# Promote first, then sweep only what was promoted. The sweep runs against the
# manifest's own <commands>, so a batch is graded by the command the scope declares
# rather than one this script invents.
python3 - "$MANIFEST" "$WORK/batch.txt" "$WORK/batch.xml" <<'PY'
import os, re, sys
manifest, batchfile, out = sys.argv[1], sys.argv[2], sys.argv[3]
src = open(manifest).read()
commands = re.search(r'<commands>.*?</commands>', src, re.S).group(0)
entries = [line.strip().split('\t', 1)[1] for line in open(batchfile) if line.strip()]
# `working-directory` is resolved against this manifest's own directory, and this
# manifest lives in $WORK — so `.` pointed at a temp dir with no pubspec.yaml,
# mutation_test aborted before grading ("Running the test commands failed with
# unmodified code!"), wrote no report, and the parser read that as zero survivors.
pkg_abs = os.getcwd()
if re.search(r'working-directory="', commands):
    commands = re.sub(r'working-directory="[^"]*"',
                      'working-directory="%s"' % pkg_abs, commands)
else:
    commands = commands.replace('<command ', '<command working-directory="%s" ' % pkg_abs)
with open(out, 'w') as handle:
    handle.write('<?xml version="1.0" encoding="UTF-8"?>\n<mutations version="1.2">\n  <files>\n')
    handle.write(''.join(f'    <file>{e}</file>\n' for e in entries))
    handle.write('  </files>\n  ' + commands + '\n</mutations>\n')
PY

promote() {
    local path="$1"
    python3 - "$MANIFEST" "$path" <<'PY'
import sys
manifest, entry = sys.argv[1], sys.argv[2]
src = open(manifest).read()
if f'<file>{entry}</file>' in src:
    sys.exit(0)
marker = '  </files>'
open(manifest, 'w').write(src.replace(marker, f'    <file>{entry}</file>\n{marker}', 1))
PY
    grep -v "^$path	" "$REGISTRY" > "$WORK/registry.new" || true
    mv "$WORK/registry.new" "$REGISTRY"
}

while IFS=$'\t' read -r _count path; do
    [ -z "$path" ] && continue
    promote "$path"
done < "$WORK/batch.txt"

git checkout -- lib 2>/dev/null || true
rm -rf mutation-out
# Re-measure BEFORE the sweep. The sweep's command is the suite that grades every
# mutant, and that suite asserts the weights table describes the scope exactly — so
# a promoted file with no row makes the suite fail on unmutated source, and
# mutation_test aborts with "Running the test commands failed with unmodified
# code!" before it grades a single mutant. The table has to describe the new scope
# before anything runs against it.
#
# The re-measure runs against the real `$MANIFEST` and it is still a census, so it
# runs no command either: the table lands before the graded sweep starts, not
# because the census itself would trip the suite's assertion.
#
# --allow-dirty: the promotion above IS a dirty tree (the manifest and the
# backlog are edited in place), and the census writes no source, so the
# working-tree guard has nothing to protect here and its restore would revert
# the promotion and the table this census just measured.
cp "$WEIGHTS" "$WORK/weights.bak"
dart run bin/zmutation_gate.dart --config "$MANIFEST" --allow-dirty \
    --measure-weights "$WEIGHTS" --out "$WORK/reweigh" >/dev/null 2>&1 || {
    cp "$WORK/registry.bak" "$REGISTRY"
    cp "$WORK/manifest.bak" "$MANIFEST"
    echo "mutation_ratchet: could not re-measure the weights — batch reverted" >&2
    exit 1
}

# A sweep writes mutants into the real sources. It must leave none behind, which
# is why the tree is restored before the verdict is read and again after it.
# Keep the sweep's own output: "no report" is only diagnosable with the reason
# mutation_test gave for writing none.
sweep_status=0
dart run mutation_test "$WORK/batch.xml" -f all -o mutation-out \
    > "$WORK/sweep.log" 2>&1 || sweep_status=$?
git checkout -- lib 2>/dev/null || true

: > "$REPORT"
python3 - mutation-out "$REPORT" "$sweep_status" <<'PY'
import glob, os, sys, xml.etree.ElementTree as ET
outdir, report, status = sys.argv[1], sys.argv[2], sys.argv[3]
candidates = sorted(glob.glob(os.path.join(outdir, '**', '*.xml'), recursive=True))
rows = []
for candidate in candidates:
    try:
        root = ET.parse(candidate).getroot()
    except ET.ParseError as error:
        # A truncated report is a finding, not an empty sweep: name it instead
        # of grading nothing and reporting a clean ratchet.
        rows.append(
            'UNREADABLE REPORT\n'
            'File: %s\n'
            'Line: 0\n'
            'Mutation: %s\n' % (candidate, error))
        continue
    for testcase in root.iter('testcase'):
        failure = testcase.find('failure')
        if failure is None:
            continue
        detail = (failure.text or '').strip()
        if detail:
            rows.append(detail)
if not candidates:
    rows.append(
        'MISSING REPORT\n'
        'File: %s\n'
        'Line: 0\n'
        'Mutation: the sweep wrote no report, so no mutant was graded\n'
        'Sweep exit: %s\n' % (outdir, status))
if rows:
    with open(report, 'a') as handle:
        for row in rows:
            handle.write(row + '\n\n')
PY

if [ -s "$REPORT" ]; then
    cp "$WORK/registry.bak" "$REGISTRY"
    cp "$WORK/manifest.bak" "$MANIFEST"
    cp "$WORK/weights.bak" "$WEIGHTS"
    echo "mutation_ratchet: survivors — the batch cannot land yet:" >&2
    if [ -f "$WORK/sweep.log" ] && ! grep -q '<testcase' "$REPORT"; then
        echo "mutation_ratchet: the sweep said:" >&2
        tail -5 "$WORK/sweep.log" | sed 's/^/    /' >&2 || true
    fi
    grep -E "^File:|^Line:|^Mutation:" "$REPORT" | sed 's/^/    /' >&2 || true
    exit 1
fi

python3 - "$REGISTRY" "$INVENTORY" <<'PY'
import re, sys
registry, inventory = sys.argv[1], sys.argv[2]
count = sum(1 for line in open(registry)
            if line.strip() and not line.startswith('#'))
src = open(inventory).read()
src, n = re.subn(r'const int mutationBacklogBudget = \d+;',
                 f'const int mutationBacklogBudget = {count};', src, count=1)
if n == 0:
    sys.exit('mutation_ratchet: no mutationBacklogBudget constant to lower')
open(inventory, 'w').write(src)
print(f'mutation_ratchet: backlog now {count} entries, budget lowered to {count}')
PY

echo "mutation_ratchet: batch landed cleanly"
