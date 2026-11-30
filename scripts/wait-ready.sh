#!/usr/bin/env bash
# Block until the gateway reports ready, or fail with its own diagnosis.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$ROOT/.env" ]] && { set -a; source "$ROOT/.env"; set +a; }

# The gateway may bind a specific interface (GLINT_BIND), in which case
# 127.0.0.1 is not listening. 0.0.0.0 maps back to loopback.
PORT="${GLINT_PORT:-8787}"
HOST="${GLINT_PROBE_HOST:-${GLINT_BIND:-127.0.0.1}}"
[[ "$HOST" == "0.0.0.0" ]] && HOST=127.0.0.1
TIMEOUT="${1:-120}"
URL="http://${HOST}:${PORT}/readyz"

for elapsed in $(seq 1 "$TIMEOUT"); do
    # Not `_`: bash overwrites $_ with the last argument of every command.
    if curl -fsS --max-time 2 "$URL" >/dev/null 2>&1; then
        echo "gateway ready after ${elapsed}s"
        exit 0
    fi
    sleep 1
done

echo "gateway not ready after ${TIMEOUT}s; last response:" >&2
curl -sS --max-time 2 "$URL" >&2 || echo "  (no response)" >&2
exit 1
