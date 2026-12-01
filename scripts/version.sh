#!/usr/bin/env bash
# Print the build identity derived from git.
#
#   ./scripts/version.sh            # 0.2.0-3-gabc1234 (or 0.2.0 on the tag)
#   ./scripts/version.sh --short    # 0.2.0 — nearest tag, numeric for Info.plist
#   ./scripts/version.sh --build    # 42 — commit count, monotonic CFBundleVersion
#
# deploy.sh and bundle-app.sh both call this so the gateway's /version and the
# app's About row name the same commit. Neither hardcodes a version: a checkout
# reports what it is, and a tag is the only place a release number is written.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

case "${1:-}" in
    --short)
        tag="$(git describe --tags --abbrev=0 2>/dev/null || true)"
        tag="${tag#v}"
        if [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            echo "$tag"
        else
            echo "0.0.0"
        fi
        ;;
    --build)
        git rev-list --count HEAD 2>/dev/null || echo 0
        ;;
    ""|--describe)
        if ! described="$(git describe --tags --always --dirty 2>/dev/null)"; then
            described="dev"
        fi
        echo "${described#v}"
        ;;
    *)
        echo "unknown argument: $1" >&2
        exit 2
        ;;
esac
