#!/usr/bin/env bash
# Return to the previously deployed image, and prove it is healthy.
#
#   ./scripts/rollback.sh
#   ./scripts/rollback.sh --dry-run
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source "$ROOT/scripts/deploy-lib.sh"

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

if [[ ! -f state/previous.env ]]; then
    echo "no state/previous.env — nothing to roll back to" >&2
    exit 1
fi
IMAGE="$(sed -n 's/^GLINT_GATEWAY_IMAGE=//p' state/previous.env)"
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "previous image is missing locally; re-deploy that revision instead" >&2
    exit 1
fi

if [[ "$DRY_RUN" == "1" ]]; then
    echo "would roll back to:"; cat state/previous.env
    exit 0
fi

echo "→ rolling back to $(sed -n 's/^GLINT_REV=//p' state/previous.env)"
cp state/previous.env state/current.env
clear_state_env
docker compose --env-file .env --env-file state/current.env up -d --remove-orphans
assert_deployed_image "$IMAGE" --env-file .env --env-file state/current.env
./scripts/wait-ready.sh 120
./scripts/smoke.sh
echo "rolled back"
