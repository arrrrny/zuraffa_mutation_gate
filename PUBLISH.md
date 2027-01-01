# Publish Configuration for `zuraffa_mutation_gate`

## Package Manager

- **Type**: `pub.dev` — no `publish_to` in `pubspec.yaml`, so the default
  registry applies.
- **Packages**: exactly one, `zuraffa_mutation_gate` at the repo root. No
  `packages/*`, no federated platform dirs.
- **Version line**: `0.x`, committed in `pubspec.yaml` and headed by a matching
  `## [<version>]` section in `CHANGELOG.md`. The release flow never bumps the
  version: a release-prep commit does (below).

## Scripts

- **Release**: `./scripts/release.sh <environment> [--dry-run]` — the one
  entrypoint.
  - `development` / `staging` run the gate on the current checkout and end with
    `dart pub publish --dry-run`. They ship nothing: `pub.dev` has exactly one
    registry, so a "staging upload" would be a real, irreversible production
    publish.
  - `production` gates a pristine clone of `HEAD`, publishes that clone,
    tags `v<version>`, pushes the tag (asserted on the remote), creates the
    GitHub release and verifies the version is served by the registry.
- `--dry-run` prints every step and executes none of them.
- `--allow-unreleased` proceeds although `[Unreleased]` has entries (they ship
  inside the released version).
- `--no-github-release` stops after the tag push.
- There is deliberately no `--skip-gate`: the gate *is* the release.

## What the flow owns (do not do these by hand)

- **The gate.** `dart pub get`, `dart format --set-exit-if-changed lib bin
  test`, `dart analyze --fatal-infos`, `dart run api_summary --check`,
  `dart test -j 2`, `dart pub publish --dry-run` in a pristine clone of the
  exact commit (the same steps `.github/workflows/verify.yml` runs). Nothing is
  published unless every step passes.
- **The uploaded tree.** The publish runs from that gated clone, so the
  archive is byte-for-byte the tree that was gated.
- **`v<version>` tag and GitHub release.** The tag is pushed and then asserted
  with `git ls-remote --exit-code`; the release notes are the version's
  `CHANGELOG.md` section.

## Release prep (before `production`)

1. **Resolve `[Unreleased]`.** Fold its entries into the version's section, or
   bump `version:` in `pubspec.yaml` and open a new section. The flow fails
   closed when `[Unreleased]` is non-empty; `--allow-unreleased` is the explicit
   override and ships those entries inside the released version.
2. `version:` in `pubspec.yaml` matches the top released `## [<version>]`
   section of `CHANGELOG.md`, and `gateVersion` in `lib/src/gate_command.dart`
   is bumped in the same commit — test/version_test.dart holds the two in
   lockstep, so a release prep that moves only one fails the suite.
3. No `: any` constraints and no `dependency_overrides` anywhere (pub does not
   strip overrides, so they would land in the published archive).
4. The release-prep commit is pushed: `production` refuses unless
   `HEAD == origin/<default branch>`.
5. Check the registry first: the flow resumes at tag/release when the version
   is already listed, so "upload landed, tag did not" is a supported rerun.

## Credentials

The publish lane supplies the registry credential; this repo's flow never
mints or reads one.

- **`PUB_DEV_TOKEN`** (pool credential for `pub.dev`): the lane exports it and
  the host maps it once with
  `dart pub token add https://pub.dev --env-var PUB_DEV_TOKEN`.
- Or an interactive OAuth login in `~/.config/dart/pub-credentials.json`
  (`dart pub login`).

Never export a GitHub App token as `GH_TOKEN` for the tag push: the
installation token cannot write and the push answers `403 Write access to
repository not granted`. The lane's own `gh`/git login owns the push.

## Workflow

1. Prepare the release commit (above) and push it.
2. `./scripts/release.sh production --dry-run` to read the plan.
3. `./scripts/release.sh production`.
