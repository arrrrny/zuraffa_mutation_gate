#!/usr/bin/env bash
#
# The one release entrypoint for zuraffa_mutation_gate (see PUBLISH.md).
#
#   ./scripts/release.sh development            gate the checkout, publish --dry-run
#   ./scripts/release.sh staging                same: pub.dev has one registry
#   ./scripts/release.sh production             gate a pristine clone, publish,
#                                              tag, push the tag, GitHub release
#   ./scripts/release.sh <environment> --dry-run
#
# The version is NOT bumped here: a release-prep commit owns `version:` in
# pubspec.yaml and the matching CHANGELOG.md section (PUBLISH.md, "Release
# prep"). This script only proves and ships the committed version.
#
# Nothing is published unless every gate passes in a pristine clone of the
# exact commit being released (fleet release gate, AGENTS.md rule 5). The
# archive comes from that clone, so what pub.dev receives is byte-for-byte
# the tree that was gated.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$REPO_ROOT"

REGISTRY="${PUB_REGISTRY:-https://pub.dev}"

RED=''; GREEN=''; YELLOW=''; NC=''
if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
fi
say()  { printf '%s\n' "$*"; }
ok()   { printf "${GREEN}✅ %s${NC}\n" "$*"; }
warn() { printf "${YELLOW}⚠️  %s${NC}\n" "$*"; }
die()  { printf "${RED}❌ %s${NC}\n" "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: scripts/release.sh <environment> [options]

Environments:
  development   run the gate on this checkout and `dart pub publish --dry-run`;
                ships nothing
  staging       same as development: pub.dev has exactly one registry, so any
                real upload is production. Staging never uploads.
  production    gate a pristine clone of HEAD, publish it to pub.dev, tag
                v<version>, push the tag (asserted on the remote), create the
                GitHub release and verify the artifact

Options:
  --dry-run              print every step; execute none of them
  --allow-unreleased     proceed although CHANGELOG.md [Unreleased] has entries
  --no-github-release    tag and push, skip `gh release create`

The version comes from pubspec.yaml; prepare a release with a release-prep
commit (PUBLISH.md, "Release prep").
EOF
}

ENVIRONMENT=""
DRY_RUN=false
ALLOW_UNRELEASED=false
GH_RELEASE=true

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=true; shift ;;
    --allow-unreleased) ALLOW_UNRELEASED=true; shift ;;
    --no-github-release) GH_RELEASE=false; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "unknown option: $1 (see --help)" ;;
    *)
      [ -z "$ENVIRONMENT" ] || die "unexpected argument: $1"
      ENVIRONMENT="$1"; shift ;;
  esac
done

[ -n "$ENVIRONMENT" ] || { usage; exit 64; }
case "$ENVIRONMENT" in
  development|staging|production) ;;
  *) die "unknown environment '$ENVIRONMENT' (development|staging|production)" ;;
esac

# Runs a command, or under --dry-run only reports it.
run() {
  if $DRY_RUN; then
    say "  [dry-run] $*"
  else
    "$@"
  fi
}

# ---- identity -------------------------------------------------------------

PKG="$(awk '/^name:/ {print $2; exit}' pubspec.yaml)"
VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml)"
[ -n "$PKG" ] && [ -n "$VERSION" ] || die "pubspec.yaml carries no name/version"
TAG="v$VERSION"
SHA="$(git rev-parse HEAD)"

say "==> $PKG $VERSION ($ENVIRONMENT) at $SHA"

# ---- release prep checks --------------------------------------------------

# The top CHANGELOG section is either [Unreleased] or the version being
# released. Anything else means pubspec and the changelog drifted.
TOP_SECTION="$(grep -m1 '^## \[' CHANGELOG.md | sed -E 's/^## \[([^]]+)\].*/\1/' || true)"
[ "$TOP_SECTION" = "Unreleased" ] || [ "$TOP_SECTION" = "$VERSION" ] \
  || die "CHANGELOG.md's top section is '$TOP_SECTION', not [Unreleased] or [$VERSION]"
grep -q "^## \[$VERSION\]" CHANGELOG.md \
  || die "CHANGELOG.md has no '## [$VERSION]' section for pubspec version $VERSION"

UNRELEASED="$(awk '/^## \[Unreleased\]/ {inside=1; next} /^## \[/ {inside=0} inside' CHANGELOG.md | sed '/^[[:space:]]*$/d')"
if [ -n "$UNRELEASED" ]; then
  warn "[Unreleased] has entries that would ship inside $VERSION:"
  printf '%s\n' "$UNRELEASED" | sed 's/^/    /'
fi

if grep -rn ': any$' --include=pubspec.yaml . 2>/dev/null | grep -v '^./example'; then
  die "a pubspec declares ': any'"
fi
if grep -rn 'dependency_overrides' --include=pubspec.yaml . 2>/dev/null; then
  die "a pubspec declares dependency_overrides (pub does not strip them from the archive)"
fi

# ---- the gate -------------------------------------------------------------

# The same steps .github/workflows/verify.yml runs for the `verify` job.
gate_in() {
  local dir="$1"
  (
    cd "$dir"
    say "==> gate: $dir"
    run dart pub get
    run dart format --set-exit-if-changed lib bin test
    run dart analyze --fatal-infos
    run dart run api_summary --check --allow-non-public-types
    run dart test -j 2
    (
      cd example
      run dart pub get
      run dart analyze --fatal-infos
      run dart run bin/zuraffa_mutation_gate_example.dart
    )
    run dart pub publish --dry-run
  )
  if $DRY_RUN; then
    ok "gate steps printed (dry run)"
  else
    ok "gate passed"
  fi
}

# ---- registry probe -------------------------------------------------------

# Prints the version list from the registry; dies when it cannot be read
# (fails closed: an unreadable registry is never "not published yet").
registry_versions() {
  curl -fsS --max-time 20 "$REGISTRY/api/packages/$PKG" \
    | python3 -c 'import sys,json; print("\n".join(v["version"] for v in json.load(sys.stdin)["versions"]))'
}

# ---- the flow -------------------------------------------------------------

case "$ENVIRONMENT" in
  development|staging)
    if [ "$ENVIRONMENT" = "staging" ]; then
      say "==> staging: pub.dev is one registry, so a real upload here would be"
      say "    a production publish. Staging validates exactly like development."
    fi
    gate_in "$REPO_ROOT"
    ok "$PKG $VERSION is publishable (nothing uploaded)"
    ;;

  production)
    if [ -n "$UNRELEASED" ] && ! $ALLOW_UNRELEASED; then
      die "fold [Unreleased] into '## [$VERSION]' (or bump the version) first, or pass --allow-unreleased"
    fi
    $DRY_RUN || [ -z "$(git status --porcelain)" ] \
      || die "the working tree is dirty; a release publishes a committed state"
    BRANCH="$(git rev-parse --abbrev-ref HEAD)"
    DEFAULT="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||' || true)"
    DEFAULT="${DEFAULT:-master}"
    $DRY_RUN || git fetch --quiet origin "$DEFAULT"
    $DRY_RUN || [ "$(git rev-parse "origin/$DEFAULT")" = "$SHA" ] \
      || die "HEAD is not origin/$DEFAULT ($BRANCH); push the release-prep commit first"

    LISTED=false
    if $DRY_RUN; then
      say "  [dry-run] probe $REGISTRY for $PKG $VERSION"
    else
      VERSIONS="$(registry_versions)" || die "cannot read $REGISTRY/api/packages/$PKG"
      if printf '%s\n' "$VERSIONS" | grep -qx "$VERSION"; then
        LISTED=true
        warn "$PKG $VERSION is already on the registry: resuming at tag/release"
      fi
    fi

    if $DRY_RUN; then
      say "  [dry-run] git clone $(git remote get-url origin) <tmp>/repo && git checkout $SHA"
      gate_in "$REPO_ROOT"
    else
      TMP="$(mktemp -d "${TMPDIR:-/tmp}/zmg-release-XXXXXX")"
      trap 'rm -rf "$TMP"' EXIT
      git clone --quiet "$(git remote get-url origin)" "$TMP/repo"
      git -C "$TMP/repo" checkout --quiet "$SHA"
      gate_in "$TMP/repo"
    fi

    if $LISTED; then
      say "==> publish: skipped (already listed)"
    else
      # The upload runs from the gated clone, never this checkout.
      if $DRY_RUN; then
        say "  [dry-run] (cd <gated clone> && dart pub publish --force)"
      else
        ( cd "$TMP/repo" && dart pub publish --force )
        ok "published $PKG $VERSION"
      fi
    fi

    if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
      [ "$(git rev-parse "$TAG^{commit}")" = "$SHA" ] \
        || die "tag $TAG points at $(git rev-parse --short "$TAG^{commit}"), not the released $SHA"
      say "==> tag $TAG already exists locally"
    else
      run git tag "$TAG" "$SHA"
    fi
    run git push origin "$TAG"
    if $DRY_RUN; then
      say "  [dry-run] git ls-remote --exit-code --tags origin refs/tags/$TAG"
    else
      # A push that reported success is not evidence the tag reached the
      # remote: assert it.
      git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null \
        || die "tag $TAG did not reach origin"
      ok "tag $TAG is on origin"
    fi

    if $GH_RELEASE; then
      if $DRY_RUN; then
        say "  [dry-run] extract the $VERSION CHANGELOG section as the release notes"
        say "  [dry-run] gh release create $TAG --title '$PKG $VERSION' --notes-file <section>"
      else
        NOTES="$(mktemp "${TMPDIR:-/tmp}/zmg-notes-XXXXXX")"
        awk -v v="$VERSION" '
          $0 ~ "^## \\[" v "\\]" {inside=1; next}
          inside && /^## \[/ {inside=0}
          inside' CHANGELOG.md > "$NOTES"
        if gh release view "$TAG" >/dev/null 2>&1; then
          say "==> GitHub release $TAG already exists"
        else
          gh release create "$TAG" --title "$PKG $VERSION" --notes-file "$NOTES"
        fi
        rm -f "$NOTES"
      fi
    fi

    if $DRY_RUN; then
      say "  [dry-run] verify $PKG $VERSION is served by $REGISTRY"
    else
      # pub.dev indexes a fresh upload asynchronously: retry before calling it red.
      for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
        if registry_versions 2>/dev/null | grep -qx "$VERSION"; then
          ok "$PKG $VERSION is live on $REGISTRY"
          break
        fi
        [ "$attempt" -lt 12 ] || die "$REGISTRY does not list $PKG $VERSION after the publish"
        say "    not indexed yet ($attempt/12), waiting 5s"
        sleep 5
      done
    fi
    ;;
esac

ok "release flow finished ($ENVIRONMENT)"
