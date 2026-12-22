# Runbook

## First install

```bash
cp .env.example .env
$EDITOR .env                  # GLINT_AUTH_TOKEN, GLINT_BIND, model file
openssl rand -hex 24          # → GLINT_AUTH_TOKEN
./scripts/fetch-model.sh
docker compose --profile models up -d
./scripts/wait-ready.sh
./scripts/smoke.sh
```

Then on the Mac: build the app (`make app`), open it, 设置 → 服务器 → address
`http://<host>:8787` and the same token → 测试连接.

`GLINT_BIND=127.0.0.1` means only the homelab can reach the gateway. To use it
from the Mac, either:

- **Tailscale (recommended):** keep the bind on the Tailscale interface or put
  `tailscale serve` in front. No port forwarding, and the address works away
  from home.
- **LAN:** set `GLINT_BIND=0.0.0.0` and set `GLINT_AUTH_TOKEN`. Do not expose it
  to the internet without TLS in front.

## Deploying a change

```bash
make deploy                        # builds glint/gateway:<git sha>, deploys, smokes
./scripts/deploy.sh --ref 2026-11  # optional label in the image tag
```

`deploy.sh` copies `state/current.env` to `state/previous.env` only after the new
image builds, so a failed build never destroys your rollback point.

`deploy.sh` unsets `GLINT_GATEWAY_IMAGE`, `GLINT_REV` and `GLINT_VERSION` after
it reads `.env`, because Compose gives the process environment precedence over
`--env-file`; leaving them set would let `.env` override `state/current.env` and
run an image other than the one just built. After `up`, it asserts that the
running gateway's image ID matches that image and fails the deploy otherwise.
Do not set those three in `.env`; the state file owns them.

## Docs site

The landing page and the interactive architecture page are published at
https://glint.bignose.xyz/ on seoul-derp, not on GitHub Pages. `make deploy-docs`
runs `scripts/deploy-docs.sh`: it stages `landing/` (minus `landing/README.md`)
and copies `docs/architecture/index.html` to `/architecture.html`, streams the
staged directory over SSH, swaps it into `/var/www/glint`, and checks that the
live pages match the staged bytes. `./scripts/deploy-docs.sh --dry-run` lists
the staged files without touching the server.

On seoul-derp the site is a plain nginx server block,
`/etc/nginx/conf.d/glint.bignose.xyz.conf`, with the certificate at
`/etc/nginx/ssl/glint.bignose.xyz.{fullchain.pem,key}`. acme.sh issues and
renews it from the `/var/www/letsencrypt` webroot (the same cron and webroot as
`derp.bignose.xyz` and `bdesign.bignose.xyz`). Only nginx's 80 and 443 are
public; the deploy needs nothing beyond the existing SSH access.

## Releasing

A release is an annotated tag on a commit proven on the real targets, not a
merge to `main`. CI only runs `make check`; `make uitest`, `make selftest` and
`make smoke` need the Mac and the homelab, and they are what makes the tag
true.

```bash
make check                 # CI's gate: lint, pytest, docs-check
make uitest                # Mac: panel actions, hot key, main-thread gaps
make selftest              # Mac → gateway: health, capabilities, one stream
make smoke                 # gateway contract (homelab, or make dev locally)

git tag -a v0.2.0 -m "0.2.0 — <what the release adds>; evidence <run-id>"
git push origin v0.2.0
make deploy                # homelab: /version reports the tag
make app && make install   # Mac: the bundle carries the same identity
```

One number covers the whole repo because the app and gateway ship together:
MAJOR breaks the wire contract (an old app cannot talk to the new gateway),
MINOR adds an action or a visible capability, PATCH is a fix.

Tag when a capability is complete and proven, not on a calendar, and before a
risky change so there is a known-good point to return to. `make version` prints
what the next build will report; `/version` and the app's About row both show
`git describe`, so a build cannot claim a release its checkout is not on.

## Rolling back

```bash
./scripts/rollback.sh --dry-run   # show the target revision
make rollback                     # switch and verify with /readyz + smoke
```

Rollback restores the previous **image** and re-runs the stack. If the previous
image was pruned locally, deploy that revision again instead.

To make rollback meaningful over time, pin digests after verifying a stack:

```bash
./scripts/pin-images.sh           # writes GLINT_LLAMA_IMAGE=repo@sha256:…
```

The llama and prometheus images are pulled, so they pin. The gateway and tts
images are built from this tree, so the script prints a skip for them instead
of a digest — rollback for those two is a rebuild from the checked-out source,
not a re-pull.

Moving tags can be re-pointed; digests cannot.

## Swapping the model

1. Put the new GGUF in `./models`.
2. Update `GLINT_MODEL_FILE` in `.env`.
3. `docker compose --profile models up -d llama && ./scripts/wait-ready.sh 180`

Anything that speaks OpenAI chat completions works: adjust `GLINT_LLM_BASE_URL`
and `GLINT_LLM_MODEL`, then set `GLINT_LLM_PROVIDER=llamacpp` (the name means
"OpenAI-compatible"; it is not llama.cpp-specific).

Rough sizing for Q4_K_M: 4B ≈ 2.5 GB weights, 8k context adds ~0.5 GB. Set
`GLINT_LLAMA_MEMORY` to weights plus headroom.

## Reading the telemetry

Logs are one JSON object per line. Useful fields: `request_id`, `method`,
`path` (route template), `status`, `duration_ms`, `event`.

```bash
docker compose logs -f gateway | jq -c '{ts,event,path,status,duration_ms,request_id}'
```

A slow request can be followed end to end:

```bash
docker compose logs gateway | grep '"request_id":"ab12cd34ef56"'
```

Metrics on `/metrics`:

| Metric | Meaning | Alert-worthy when |
|---|---|---|
| `glint_http_request_duration_seconds` | end-to-end latency by route | p95 climbing without traffic growth |
| `glint_llm_first_token_seconds` | time to first token | p95 > 5 s: model thrashing or GPU evicted |
| `glint_action_total{outcome="error"}` | failed actions | any sustained rate |
| `glint_llm_output_chars_total` | output volume | sudden drops: model truncated or degraded |
| `glint_tts_bytes_total` | audio produced | zero while `tts` profile is on |

Start Prometheus with `docker compose --profile obs up -d prometheus`, then
query at `http://127.0.0.1:9090`.

## Speech (TTS)

`--profile tts` runs `tts/`, a small Kokoro wrapper. It exists because the
prebuilt TTS servers we tried phonemise through espeak, which has no Mandarin —
Chinese requests failed with `language "zh" is not supported`.

- Voices: `zf_xiaoxiao` (Mandarin, default) and `af_heart` (English, default).
  The service picks by script, so a Chinese translation is read in Chinese
  without the client knowing anything about voices.
- The first request per language downloads ~330 MB into `tts-cache/`. Warm
  synthesis is 1–2 s per sentence on CPU.
- If the host reaches Hugging Face through a local proxy, set `GLINT_PROXY_URL`.
  The container uses host networking for that reason, and binds only the
  address `GLINT_TTS_BIND` names, so neither the LAN nor Tailscale can reach
  it. Set `GLINT_TTS_BIND` explicitly to this stack's docker bridge gateway
  address: list the compose network with
  `docker network ls --filter label=com.docker.compose.project=glint`, then
  `docker network inspect <that network>` prints the address as `Gateway`.
  Docker assigns subnets sequentially, so 172.18.0.1 is correct only when this
  stack's network owns the 172.18.0.0/16 subnet. Point `GLINT_TTS_BASE_URL` at
  that same address as seen from the compose network, e.g.
  `http://172.18.0.1:8000/v1`; with `GLINT_TTS_MODE=openai` and no address the
  gateway refuses to start and names the variable.
- The cache must be writable by uid 1000 (the image's user):

  ```bash
  docker run --rm -v "$PWD/tts-cache:/cache" --entrypoint chown \
      python:3.13-slim -R 1000:1000 /cache
  ```

## Verifying a change without clicking

```bash
make uitest        # build + install + self-driving UI test, exits non-zero on failure
make selftest      # headless: health → capabilities → streaming translate → OK
make smoke         # the gateway's HTTP contract, from the host running it
make docs-check    # README/docs claims (paths, ports, routes, make targets, env vars) vs the tree
```

`make uitest` needs the app's configured gateway to be reachable, because it
also translates for real. It prints every check with its evidence and the worst
main-thread gap observed while five clicks were fired in a row.

## Health semantics

- `/healthz` — process alive. Never touches a dependency; safe as a container
  liveness probe.
- `/readyz` — can actually serve. Probes the model (and TTS when enabled) and
  returns 503 while a model is still loading. This is what `wait-ready.sh` uses.
- `/version` — which build is running, including `git_sha`.

## Common problems

**The panel does not appear.** Check Accessibility permission first (设置 →
权限). Then confirm the app is running in the menu bar. The panel is a
nonactivating window: it appears without stealing focus from the app you are
reading.

**The panel opens on another desktop or floats over Mission Control.** Builds
before DECISIONS 0022 used `.canJoinAllSpaces` and `.stationary`, so the panel
existed on every Space at one screen position. Rebuild with `make app && make
install`, quit the old Glint, and launch the new bundle; current builds use
`.managed` and `.moveToActiveSpace` and appear on the Space where you selected
text.

**"服务器地址无效" or connection errors.** `curl http://<host>:8787/readyz` from
the Mac. If that fails, check `GLINT_BIND` and the Tailscale route. If it
returns 503, the model is still loading — `docker compose logs llama`. If
`curl` succeeds but the app shows 连不上, you are likely running a build older
than DECISIONS 0016: an app build made before then inherits the macOS system
proxy, which can fail to resolve the gateway's Tailscale MagicDNS name and
answer 502. Rebuild with `make app` and reinstall; current builds bypass the
system proxy on purpose.

**Translation is a stub prefix.** `GLINT_LLM_PROVIDER` is still `stub`. Set it to
`llamacpp` and restart the gateway.

**Speech reads with the wrong voice.** With `GLINT_TTS_MODE=none` the app uses
the macOS voice for the target language. Set `tts_mode=openai`, start the `tts`
profile, and point `GLINT_TTS_BASE_URL` at a server implementing
`POST /v1/audio/speech`.

**macOS asks for Accessibility after every rebuild.** TCC keys the grant to the
code signature, and an ad-hoc signature changes on every build — so the toggle
looks on while the new binary is not trusted. Fix it once with a stable
self-signed identity:

```bash
mkdir -p ~/.glint-signing && cd ~/.glint-signing
openssl req -x509 -newkey rsa:2048 -keyout glint.key -out glint.crt -days 3650 -nodes \
  -subj "/CN=Glint Dev/O=Glint" -addext "keyUsage=digitalSignature" \
  -addext "extendedKeyUsage=codeSigning"
openssl pkcs12 -export -legacy -out glint.p12 -inkey glint.key -in glint.crt \
  -name "Glint Dev" -passout pass:glint
security import glint.p12 -k ~/Library/Keychains/login.keychain-db -P glint \
  -T /usr/bin/codesign -T /usr/bin/security
security add-trusted-cert -r trustRoot -p codeSign \
  -k ~/Library/Keychains/login.keychain-db glint.crt
tccutil reset Accessibility app.glint   # clear the stale grant, then re-grant once
```

`scripts/bundle-app.sh` prefers that identity automatically (override with
`GLINT_SIGN_IDENTITY`). After this, rebuilds keep the grant. To remove it:
`security delete-identity -c "Glint Dev" -Z`. Answers to the two questions this
raises: because the old grants were tied to previous signatures, and because
the app silently beeped instead of saying so — that second one is now fixed:
`⌃⌥T` without permission shows a panel with a button to open the right settings
pane.

**Requests fail with "App Transport Security policy requires a secure
connection".** The app's Info.plist allows plain HTTP loads because the gateway
is a user-configured private host; if you rebuild the bundle with your own
Info.plist, keep `NSAppTransportSecurity → NSAllowsArbitraryLoads`.

**Selected text is ignored in one particular app.** That app does not publish
`AXSelectedText`. Enable the clipboard fallback in settings if you accept the
trade-off, and never in a password manager.
