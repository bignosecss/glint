#!/usr/bin/env bash
# End-to-end contract check against a running gateway. Safe to run any time;
# it only issues short, cheap requests.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$ROOT/.env" ]] && { set -a; source "$ROOT/.env"; set +a; }

PORT="${GLINT_PORT:-8787}"
HOST="${GLINT_PROBE_HOST:-${GLINT_BIND:-127.0.0.1}}"
[[ "$HOST" == "0.0.0.0" ]] && HOST=127.0.0.1
BASE="http://${HOST}:${PORT}"

# bash 3.2 (macOS) treats an empty array as unbound under `set -u`, so wrap it.
gw() {
    if [[ -n "${GLINT_AUTH_TOKEN:-}" ]]; then
        curl -H "Authorization: Bearer ${GLINT_AUTH_TOKEN}" "$@"
    else
        curl "$@"
    fi
}

fail() { echo "FAIL  $*" >&2; exit 1; }
ok() { echo "ok    $*"; }

gw -fsS --max-time 5 "${BASE}/healthz" | grep -q '"status":"ok"' || fail "healthz"
ok "healthz"

version="$(gw -fsS --max-time 5 "${BASE}/version")"
echo "$version" | grep -q '"version"' || fail "version: ${version}"
ok "version ${version}"

caps="$(gw -fsS --max-time 5 "${BASE}/v1/capabilities")"
echo "$caps" | grep -q '"translate"' || fail "capabilities: ${caps}"
ok "capabilities present"

answer="$(gw -fsS --max-time 60 "${BASE}/v1/translate" \
    -H 'content-type: application/json' \
    -d '{"text":"The quick brown fox jumps over the lazy dog.","stream":false,"target":"zh-Hans"}')"
echo "$answer" | grep -q '"text"' || fail "translate: ${answer}"
ok "translate returned text"

tts_code="$(gw -s -o /dev/null -w '%{http_code}' --max-time 30 "${BASE}/v1/tts" \
    -H 'content-type: application/json' -d '{"text":"hello"}')"
case "$tts_code" in
    200) ok "tts 200 (audio returned)" ;;
    503) ok "tts 503 (disabled; the app uses the system voice)" ;;
    *) fail "tts returned ${tts_code}" ;;
esac

gw -fsS --max-time 5 "${BASE}/metrics" | grep -q 'glint_http_requests_total' || fail "metrics"
ok "metrics"

echo "smoke passed"
