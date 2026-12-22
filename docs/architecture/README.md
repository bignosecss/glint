# Glint — Architecture

An isometric technical drawing of how Glint works. Every point comes from `k.iso(x, y, z)` in
[`isometric.mjs`](./isometric.mjs), a copy of the isometric projection kernel.

- **[`index.html`](./index.html)** — self-contained page (no network, inline module) that plays the
  10 s loop, follows `prefers-color-scheme`, has an Auto / Light / Dark override and a Pause
  control, and shows the final state immediately under `prefers-reduced-motion: reduce`. Published
  at https://glint.bignose.xyz/architecture.html (staged and published by `scripts/deploy-docs.sh`).
- **[`exports/`](./exports)** — `glint-architecture.svg` (static final state; follows the system
  scheme and `color-scheme`), `glint-architecture-{light,dark}.png` (@1x + @2x),
  `glint-architecture-{light,dark}.mp4` (1440×1080, 30 fps, 10 s, H.264, +faststart),
  `glint-architecture-loop-{light,dark}.gif` (960×648, 12.5 fps, 96 colours; the README loop), and
  `manifest.json` (drawing source hash + video freshness flag).

## What the drawing says

| Part in the drawing | In Glint |
| --- | --- |
| Panel on the Mac base: selection card, streamed result lines, 4 action keys (`translate`, `explain`, `read`, `rewrite`) | `mac/Sources/Glint/` — SwiftPM menu-bar app; `Selection/SelectionReader` reads the AX selection, `UI/PanelView` renders the glass panel, `Core/APIClient` speaks HTTP + SSE to the gateway, `Core/Speech` falls back to the system voice |
| Gateway tower: route ports, auth keyhole, top inset, status light | `gateway/app/` — FastAPI gateway on port 8787: `auth.py` bearer guard, `core/prompts.py`, `core/streaming.py` SSE (`start` / `delta` / `done`), `middleware.py` request ids + metrics, `api/actions.py`, `api/tts.py`, `api/health.py` |
| llama.cpp block: turning fan, vents, status light; GGUF drum beside it | `compose.yaml` service `llama` (profile `models`, port 8080) serving `POST /v1/chat/completions` from the GGUF weights in `./models` fetched by `scripts/fetch-model.sh` (~2.5 GB); `compose.gpu.yaml` swaps the CUDA image |
| tts block: speaker grille, sound bars, status light, dashed cable | `tts/app.py` — optional Kokoro TTS wrapper (profile `tts`, port 8000, Chinese G2P, `POST /v1/audio/speech`); `Core/Speech` chunks sentences and uses the system voice when TTS is absent or fails |
| Prometheus block: 4 rising bars, status light, dashed cable | `observability/prometheus.yml` + `compose.yaml` profile `obs` (port 9090), scraping the gateway's `GET /metrics` |
| Solid cables | HTTP + SSE between Glint.app and the gateway, OpenAI chat between the gateway and llama.cpp, model volume link |
| Dashed cables | optional compose profiles: `--profile tts`, `--profile obs` |

Accent (plum in light, plum-light in dark) marks data-driven details only: the 8 parked flow
pips, the 4 status lights (gateway, llama.cpp, tts, Prometheus), the active `translate` and `read`
keys, and the result-completion light. The streamed result lines themselves are etched structural
detail; they fade in without taking the accent. Every other tone is structural. Glint has no
`DESIGN.md`, so `drawing.mjs` uses the default bdesign tokens unchanged
(`TOKENS_SOURCE = "bdesign"`).

## Animation (10 s loop, 30 fps)

| Time | Beat |
| --- | --- |
| 0.0–0.5 | Idle: bars flush in their slots, lights off, no accent |
| 0.5–1.0 | Flow pip carries the translate request from Glint.app to gateway; the `translate` key turns on at 0.85 s |
| 1.0–1.62 | Gateway light turns on at 1.0 s; pip goes gateway → llama.cpp |
| 1.35–2.95 | llama.cpp fan turns two full turns; its light is on at 1.5 s |
| 1.8–2.65 | Three SSE delta pips return llama.cpp → gateway; result lines appear at 1.95 / 2.2 / 2.45 s; completion light at 2.65 s |
| 2.55–3.55 | Read-aloud request pip panel → gateway (2.55–2.95); `read` key on at 2.75 s; pip gateway → tts (3.0–3.55); tts light on at 3.35 s |
| 3.75–4.55 | Scrape pip gateway → Prometheus (3.75–4.15); Prometheus light on at 4.0 s; 4 bars rise 30 ms apart from 4.05 s, details reveal as each seats |
| 4.55–7.7 | Hold: the complete static drawing (exports use the frame at 5.7 s) |
| 7.7–9.0 | Reset: pips vanish at 7.7 s; lights, active keys and result details fade over 0.3 s; bars sink in reverse order from 8.0 s |
| 9.0–10.0 | Idle hold — identical to frame 0, so the loop is seamless |

Motion: one mounted drawing, parts move along world axes, lights come on when a part seats (or a
request completes), no bounce or overshoot, 0.4 s rises, 0.3 s tone fades, and reduced motion
jumps straight to the hold frame.

## Colour

Colours come from `TOKENS` in `drawing.mjs` = `BDESIGN_TOKENS` from `tokens.mjs` (the default
bdesign design system). The test suite checks the contrast floors and the top-lightest face order
(face tones in light are mixes of surface and ink; in dark they are the surface ladder).

| Role | Light | Dark |
| --- | --- | --- |
| page | `#fafdfd` | `#101415` |
| top face | `#f8fafa` | `#323536` |
| left / right faces | `#f1f2f2` / `#e8eaea` | `#272b2b` / `#1d2021` |
| edge / etch | `#b1b3b3` / `#d4d6d6` | `#747778` / `#4a4e4f` |
| value text (ink) | `#191c1d` | `#e1e3e3` |
| label name (on the page) | `#697274` | `#8d9698` |
| file name (on a top face) | `#697274` | `#bfc8ca` |
| accent | `#8c4382` | `#ffabee` |

## Regenerate

```sh
node docs/architecture/build-page.mjs              # rebuild index.html (inlines kernel + tokens + drawing)
node docs/architecture/build-page.mjs --check      # fail if index.html is stale
node docs/architecture/render.mjs                  # SVG, PNG stills, MP4, GIF + exports/manifest.json
node docs/architecture/render.mjs --stills-only    # quick stills; marks video stale for the test
node --test docs/architecture/drawing.test.mjs     # contract gates + Glint invariants
node docs/architecture/check-page.mjs              # real-Chrome interaction check
node docs/architecture/measure-text.mjs '[{"name":"…","value":"…"}]'  # measure label widths
```

`render.mjs` needs `node` 22+, local Google Chrome (override with `CHROME_PATH`; standard macOS
and Linux paths are probed, then PATH) and `ffmpeg` / `ffprobe` (`FFMPEG_PATH`, `FFPROBE_PATH`;
auto-detected on macOS/Linux or PATH). `check-page.mjs` and `measure-text.mjs` need Chrome; the
tests use `ffmpeg` / `ffprobe`. No npm dependencies.
