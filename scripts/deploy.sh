#!/usr/bin/env bash
# Deploy a specific build and remember the last known-good one.
#
#   ./scripts/deploy.sh                    # build from the working tree
#   ./scripts/deploy.sh --ref v0.2.0       # same, tagged with a name
#   ./scripts/deploy.sh --dry-run
#
# Each deploy rotates state/current.env → state/previous.env, so
# ./scripts/rollback.sh can always return to what ran before.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source "$ROOT/scripts/deploy-lib.sh"

REF=""
DRY_RUN=0
PROFILES=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --ref) REF="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        --profile) PROFILES+=("$2"); shift 2 ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

[[ -f .env ]] || { echo "missing .env — copy .env.example first" >&2; exit 1; }
set -a; source .env; set +a
clear_state_env

REV="$(git rev-parse --short HEAD 2>/dev/null || echo "local-$(date +%Y%m%d%H%M)")"
[[ -n "$REF" ]] && REV="${REF}-${REV}"
IMAGE="glint/gateway:${REV}"
VERSION="$("$ROOT/scripts/version.sh")"
mkdir -p state

PROFILE_ARGS=()
for profile in ${PROFILES[@]+"${PROFILES[@]}"}; do
    PROFILE_ARGS+=(--profile "$profile")
done

if [[ "$DRY_RUN" == "1" ]]; then
    echo "would build ${IMAGE}"
    echo "would run: docker compose ${PROFILE_ARGS[*]:-} up -d --remove-orphans"
    exit 0
fi

echo "→ building ${IMAGE}"
docker build --pull -t "$IMAGE" gateway

# Only rotate once the new image exists: a failed build must not touch state.
if [[ -f state/current.env ]]; then
    cp state/current.env state/previous.env
fi
cat > state/current.env <<EOF
GLINT_GATEWAY_IMAGE=${IMAGE}
GLINT_REV=${REV}
GLINT_VERSION=${VERSION}
GLINT_DEPLOYED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

echo "→ starting stack"
docker compose --env-file .env --env-file state/current.env \
    ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} up -d --remove-orphans

assert_deployed_image "$IMAGE" --env-file .env --env-file state/current.env

./scripts/wait-ready.sh 120
./scripts/smoke.sh
echo "deployed ${REV}"
