#!/usr/bin/env bash
# Download the GGUF the compose stack expects, with a size check.
#
#   ./scripts/fetch-model.sh
#   GLINT_MODEL_REPO=... GLINT_MODEL_FILE=... ./scripts/fetch-model.sh
#
# Runs on the homelab (or anywhere with Hugging Face access) — the Mac app
# never downloads weights.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[[ -f .env ]] && { set -a; source .env; set +a; }

REPO="${GLINT_MODEL_REPO:-unsloth/Qwen3-4B-Instruct-2507-GGUF}"
FILE="${GLINT_MODEL_FILE:-qwen3-4b-instruct-2507-q4_k_m.gguf}"
DIR="${GLINT_MODELS_DIR:-./models}"
DEST="${DIR}/${FILE}"

mkdir -p "$DIR"
if [[ -f "$DEST" ]]; then
    echo "already present: ${DEST} ($(du -h "$DEST" | cut -f1))"
    exit 0
fi

if command -v hf >/dev/null 2>&1; then
    echo "→ hf download ${REPO} ${FILE}"
    hf download "$REPO" "$FILE" --local-dir "$DIR"
else
    # huggingface.co is not reachable from every network; the mirror serves the
    # same files. Try the primary first, then fall back with a clear message.
    PRIMARY="https://huggingface.co"
    MIRROR="${GLINT_HF_MIRROR:-https://hf-mirror.com}"
    URL="${PRIMARY}/${REPO}/resolve/main/${FILE}"
    echo "→ curl ${URL}"
    if ! curl -fL --retry 2 --retry-delay 2 --connect-timeout 8 -o "${DEST}.part" "$URL"; then
        URL="${MIRROR}/${REPO}/resolve/main/${FILE}"
        echo "huggingface.co unreachable; retrying via ${MIRROR}"
        curl -fL --retry 3 --retry-delay 2 -o "${DEST}.part" "$URL"
    fi
    # The resolve endpoint redirects to a CDN; a 404 lands here as a tiny file.
    size=$(wc -c < "${DEST}.part")
    if [[ "$size" -lt 100000000 ]]; then
        echo "download looks wrong (${size} bytes); check repo/file names" >&2
        rm -f "${DEST}.part"
        exit 1
    fi
    mv "${DEST}.part" "$DEST"
fi

if [[ ! -s "$DEST" ]]; then
    echo "download produced no file: ${DEST}" >&2
    exit 1
fi
echo "model ready: ${DEST} ($(du -h "$DEST" | cut -f1))"
