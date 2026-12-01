#!/usr/bin/env bash
# Sourced by deploy.sh and rollback.sh. Not run on its own.

# Docker Compose gives the process environment precedence over --env-file, so
# a GLINT_GATEWAY_IMAGE (or REV/VERSION) exported by `source .env` would
# override state/current.env and silently run an image other than the one just
# built. After this call the state file is the only owner of all three.
clear_state_env() {
    unset GLINT_GATEWAY_IMAGE GLINT_REV GLINT_VERSION
}

# Fail unless the running gateway container uses exactly the expected image.
#   assert_deployed_image <image> [docker compose flags...]
assert_deployed_image() {
    local expected="$1"
    shift
    local container running built
    container="$(docker compose "$@" ps -q gateway)"
    if [[ -z "$container" ]]; then
        echo "assert: no running gateway container" >&2
        return 1
    fi
    running="$(docker inspect --format '{{.Image}}' "$container")"
    built="$(docker image inspect --format '{{.Id}}' "$expected")"
    if [[ "$running" != "$built" ]]; then
        echo "assert: gateway runs ${running}, expected ${expected} (${built})" >&2
        return 1
    fi
    echo "assert: gateway runs ${expected} (${built})"
}
