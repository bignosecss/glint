# Glint

Select text anywhere on the Mac, get a translation or an explanation in a small
floating panel, and have it read aloud. The models run on your homelab; the Mac
runs a ~950 KB menu bar app with no Electron, no cache, and no Dock icon.

```
  ┌────────────── Mac ───────────────┐        ┌──────────── homelab ────────────┐
  │ Glint.app                        │  HTTP  │ gateway :8787                   │
  │  · reads the selection via AX    │ ─────► │  /v1/translate /explain /tts    │
  │  · Liquid Glass panel            │  SSE   │        │                        │
  │  · system voice as TTS fallback  │ ◄───── │        ├── llama.cpp :8080       │
  └──────────────────────────────────┘        │        └── tts :8000 (optional)  │
                                              └─────────────────────────────────┘
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/exports/glint-architecture-loop-dark.gif" />
  <img src="docs/architecture/exports/glint-architecture-loop-light.gif" width="880" alt="Animated isometric architecture diagram of Glint: Glint.app reads the selection and calls the FastAPI gateway on port 8787; the gateway streams chat from llama.cpp on port 8080 with its GGUF model, speaks through optional tts on port 8000, and Prometheus on port 9090 scrapes metrics." />
</picture>

_How Glint works — a 10 s loop. [Interactive page](https://glint.bignose.xyz/architecture.html) (Auto / Light / Dark, pause, reduced motion) · [light MP4](docs/architecture/exports/glint-architecture-light.mp4) · [dark MP4](docs/architecture/exports/glint-architecture-dark.mp4) · [how the drawing is made](docs/architecture/README.md)._

![the floating panel](docs/panel.png)

## What works today

- **Selection toolbar** — select text in any app, a glass panel appears above it
  with 翻译 / 解释 / 朗读 / 修正. After a result, the leading ← returns to
  those actions with the same selection, so another action needs no re-select.
- **Movable** — drag the panel by any blank part of its background (padding,
  gaps between buttons); buttons and selectable text keep their clicks.
- **Hot keys** — `⌃⌥T` translate, `⌃⌥E` explain, `⌃⌥R` read aloud.
- **Streaming** — tokens render as they arrive. On the 8-core CPU box this was
  first measured on, first characters took about a second and a full sentence
  2–3 s; expect your numbers to differ. Watch `glint_llm_first_token_seconds`
  for what your setup actually does.
- **Replace in place** — write the result back over the selection via the
  Accessibility API. The panel stays open and confirms the write (√), so you
  can read or listen to the result before or after replacing; a second press
  does not write again. Close it with ✕, Esc, or a click outside.
- **Speech** — server TTS when configured, otherwise the built-in system voice.
  A failed TTS request degrades one sentence, not the whole read. The 朗读
  control acknowledges the click before audio starts, shows a spinner while the
  first request is in flight, and turns into a stop control while it plays.
- **Safe defaults** — secure text fields are never read; the clipboard fallback
  is opt-in and restores your clipboard afterwards.

## Install the app

```bash
make app && make install     # ~/Applications/Glint.app, ~950 KB
open ~/Applications/Glint.app
```

Grant Accessibility once. On the first run the app opens Settings; put the
gateway address and token there. The app talks to that one URL and nothing else,
and it can be used before the homelab exists: every action reports its error in
the panel instead of failing silently.

## Quick start (homelab)

On the box that will serve models:

```bash
cp .env.example .env
$EDITOR .env                 # set GLINT_AUTH_TOKEN, GLINT_BIND
./scripts/fetch-model.sh     # ~2.5 GB GGUF into ./models
make up-models               # gateway + llama.cpp, then waits for /readyz
make smoke
```

Then on the Mac: set the server address in Glint → 设置 to
`http://<homelab>:8787` (a Tailscale MagicDNS name works from anywhere) and paste
the same token. Check it from the terminal first:

```bash
curl -H "Authorization: Bearer $TOKEN" http://<homelab>:8787/readyz
```

Without a GPU, a 4B Q4 model runs a few tokens per second per core; add
`compose.gpu.yaml` if the box has an NVIDIA card. Details in
[docs/RUNBOOK.md](docs/RUNBOOK.md).

## Verify it without a human

`make uitest` builds the app, installs it, then the app drives its own UI
through Accessibility: it presses 翻译, 解释, 朗读, 关闭, copies, writes the
result back into a real text field, and fires `⌃⌥T`. It fails if any action
breaks or if the main thread stalls for more than 350 ms — the numbers printed
at the end are measurements from that run, not hopes.

`make test` and `make test-swift` hold the regression properties: each fixed bug
whose invariant is expressible without a window server is encoded as an
invariant over generated inputs (bounded AX retries, the secure-field and
clipboard decision, compact toolbar re-presentation, proxy bypass, release-point
anchoring, probe addressing, deploy image precedence, rollback-state retention,
TTS startup failure, the speech press state, and the drag session arithmetic).
The wiring that needs a real window, Accessibility, or the thread model — the
Chromium AX wake, deferred write-back, and the window actually following a drag
— stays in `make uitest`, which sweeps six blank edge and corner points plus the
toolbar spacer. The properties are the cheap half of verification; the journeys
remain the proof that the panel behaves.

## One repository

The app, the gateway, the TTS service and the deploy scripts live in one repo
because they are versioned together: a protocol change touches `gateway/`,
`mac/` and `docs/` in a single commit, and `git log` reads as the product's
history rather than three drifting ones.

What is deliberately **not** in git:

| Path | Why |
|---|---|
| `models/`, `tts-cache/` | weights, 2–3 GB; `models/` comes back with `scripts/fetch-model.sh`, `tts-cache/` on first TTS use |
| `.env`, `state/` | live secrets (bearer token) and the last deploy |
| `build/`, `mac/.build/`, `.venv/` | build output |

On the homelab the same tree is checked out at `~/glint`; `make deploy` builds
images from it and `state/previous.env` makes the last good one restorable.

## Layout

```
compose.yaml            gateway (+ optional models / tts / prometheus profiles)
compose.gpu.yaml        GPU override for llama.cpp
gateway/                FastAPI service: adapters, prompts, streaming, metrics
mac/                    SwiftPM app: selection, panel, settings
tts/                    Kokoro TTS wrapper (OpenAI speech shape, Chinese G2P)
scripts/                deploy, rollback, deploy-docs, smoke, wait-ready, fetch-model, pin, docs-check, app bundling, uitest, version
observability/          Prometheus scrape config
docs/                   architecture, runbook, decisions
docs/architecture/      living isometric architecture diagram: drawing source, self-contained page, exports
landing/                static landing page (one HTML page, local assets, screenshots) and the architecture page; published at https://glint.bignose.xyz/ by `make deploy-docs`
```

## Operating it

| Command | Does |
|---|---|
| `make check` | lint + tests + docs-check (what CI should run) |
| `make test-swift` | run the Mac app's regression properties (macOS + Swift, no Xcode) |
| `make docs-check` | assert README/docs claims (paths, ports, routes, make targets, env vars) against the tree; read-only | |
| `make deploy-docs` | stage the landing + architecture pages and publish them to https://glint.bignose.xyz/ on seoul-derp over SSH; verifies the live bytes |
| `make version` | print the git-derived build identity deploy and the app bundle embed |
| `make up-models` | start gateway + model server, wait for readiness |
| `make deploy` | build an image tagged with the git revision, deploy, smoke-test, rotate rollback state |
| `make rollback` | return to the previous image and verify it |
| `make pin` | resolve moving tags to digests in `state/pinned.env` |
| `make uitest` | build, install, then let the app click itself through Accessibility; fails on stalls |
| `make selftest` | headless app→gateway check (`--selftest`) |

See [docs/RUNBOOK.md](docs/RUNBOOK.md) for upgrades, model swaps, log fields and
what each metric means.

## Known edges

- Apps that do not expose `AXSelectedText` at all (some Qt/Java apps, a few PDF
  readers) fall back to a synthetic ⌘C only if you enable it in settings.
  Chromium/Electron apps (T3 Code, Chrome) keep their accessibility tree
  dormant; Glint wakes it on the first selection, so no fallback is needed.
- Rebuilding the app changes its ad-hoc signature, so macOS may ask for
  Accessibility again. Sign with a stable self-signed certificate to avoid that.
- TTS needs a server that speaks OpenAI's `POST /v1/audio/speech`. Off by
  default; the system voice is used instead.
