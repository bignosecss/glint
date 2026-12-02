#!/usr/bin/env bash
# Sourced by wait-ready.sh and smoke.sh. Not run on its own.
#
# The gateway may bind a specific interface (GLINT_BIND), in which case
# 127.0.0.1 is not listening. 0.0.0.0 maps back to loopback. GLINT_PROBE_HOST
# overrides both when the probe has to go through another name (Tailscale).

glint_probe_host() {
    local host="${GLINT_PROBE_HOST:-${GLINT_BIND:-127.0.0.1}}"
    [[ "$host" == "0.0.0.0" ]] && host=127.0.0.1
    printf '%s\n' "$host"
}

glint_probe_url() {
    printf 'http://%s:%s\n' "$(glint_probe_host)" "${GLINT_PORT:-8787}"
}
