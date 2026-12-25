#!/usr/bin/env bash
# local_ci.sh - run the standardized zuraffa_ci local gate.
#
# Sources the canonical zuraffa_ci guard (zci_engine.sh), ensures an engine
# satisfying the repo's pin is activated, then hands off to the engine's
# local_ci entrypoint for this repository root. The pin defaults to ^1.5.7;
# override with ZURAFFA_CI_VERSION.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ZURAFFA_CI_VERSION="${ZURAFFA_CI_VERSION:-^1.5.7}"

# shellcheck source=zci_engine.sh
. "$(dirname "${BASH_SOURCE[0]}")/zci_engine.sh"

zci_engine_guard || exit 2

exec dart pub global run zuraffa_ci:local_ci --repo "$ROOT_DIR" "$@"
