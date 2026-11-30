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
pin GLINT_GATEWAY_IMAGE "${GLINT_GATEWAY_IMAGE:-glint/gateway:dev}" || true
pin GLINT_PROM_IMAGE "${GLINT_PROM_IMAGE:-prom/prometheus:v3}" || true

echo "wrote ${OUT}" >&2
cat "$OUT"
