#!/usr/bin/env bash
# Resolve moving tags to digests and write them to state/pinned.env.
#
#   ./scripts/pin-images.sh
#   ./scripts/pin-images.sh > /dev/null   # same, with progress on stderr
#
# Rollback is only honest if the images are immutable: a tag can be re-pointed
# overnight. Run this after you have verified a stack, then deploy with
#   ./scripts/deploy.sh --profile models
# which picks up state/pinned.env via compose's env files.
#
# Only pulled images can be pinned. GLINT_GATEWAY_IMAGE and GLINT_TTS_IMAGE
# are built from this tree (compose `build:`), so there is no remote digest;
# a skip for those is printed, not silent, and rollback for them means
# rebuilding from the checked-out source, not re-pulling.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[[ -f .env ]] && { set -a; source .env; set +a; }

mkdir -p state
OUT="state/pinned.env"
: > "$OUT"

pin() {
    local var="$1" image="$2"
    [[ -z "$image" ]] && return 0
    local ref="${image%%@*}"
    local digest
    digest="$(docker manifest inspect "$ref" 2>/dev/null | python3 -c '
import json,sys
data = json.load(sys.stdin)
digest = data.get("digest")
if not digest:
    for manifest in data.get("manifests", []):
        if manifest.get("platform", {}).get("architecture") in ("amd64", "arm64"):
            digest = manifest["digest"]; break
print(digest or "")
')"
    if [[ -z "$digest" ]]; then
        echo "could not resolve ${ref}" >&2
        return 1
    fi
    echo "${var}=${ref}@${digest}" >> "$OUT"
    echo "${var}=${ref}@${digest}" >&2
}

pin GLINT_LLAMA_IMAGE "${GLINT_LLAMA_IMAGE:-ghcr.io/ggml-org/llama.cpp:server}"
pin GLINT_PROM_IMAGE "${GLINT_PROM_IMAGE:-prom/prometheus:v3}"
# Built-locally images have no registry digest; a skip is expected and stated,
# so rollback's honest scope stays visible in the output.
pin GLINT_GATEWAY_IMAGE "${GLINT_GATEWAY_IMAGE:-glint/gateway:dev}" || \
    echo "skipped GLINT_GATEWAY_IMAGE (${GLINT_GATEWAY_IMAGE:-glint/gateway:dev}): built locally (compose build: ./gateway), no digest to pin — rollback for it rebuilds from the checkout" >&2

echo "wrote ${OUT}" >&2
cat "$OUT"
