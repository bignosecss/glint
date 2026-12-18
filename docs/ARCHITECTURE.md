# Architecture

## Shape

Three processes, one contract. Each can be replaced or stopped without editing
the others.

```
Mac app ──HTTP/SSE──► gateway ──OpenAI chat──► model server (llama.cpp)
                          └─────OpenAI speech──► TTS server (optional)
```

The Mac app knows only the gateway's own API. The gateway knows only two
provider protocols. The model server knows nothing about Glint. That is what
makes "rollback" and "swap the model" ordinary operations rather than rewrites.

The same shape is also drawn as a living isometric diagram in `docs/architecture/`:
the self-contained page `docs/architecture/index.html` plays a 10 s loop (Auto /
Light / Dark, Pause, reduced motion), with light and dark stills, MP4 and GIF
exports in `docs/architecture/exports/`. `docs/architecture/README.md` maps each
part of the drawing to the module it stands for and lists the regenerate
commands. The page is published at
https://bignosecss.github.io/glint/architecture.html.

## Why a gateway at all

It would be possible to point the app straight at `llama-server`. The gateway
exists because the app needs a stable contract while the thing behind it
changes:

- **Prompts are product, not plumbing.** They live in `gateway/app/core/prompts.py`
  and can be tuned and tested without shipping a new app build.
- **One place for budgets and limits** (`max_input_chars`, per-action token
  budgets) instead of duplicating them in a client.
- **Capability discovery.** The app asks `/v1/capabilities` whether TTS exists,
  which is how the speak button can prefer the server and still work without it.
- **Observability.** Request ids, structured logs and metrics exist once, at the
  boundary, rather than in every future client.

## Server modules

| Module | Responsibility | Depends on |
|---|---|---|
| `config.py` | typed env settings | — |
| `core/prompts.py` | message construction | schemas |
| `core/streaming.py` | SSE framing, metrics, error envelopes | providers (protocol only) |
| `providers/*` | transport adapters | `core/schemas` |
| `api/*` | HTTP surface | core, providers via `AppState` |
| `middleware.py` | request id, logs, metrics | — |
| `main.py` | wiring | everything |

Rules that keep it honest:

- Providers raise `GlintError` (or a subclass); they never return sentinels.
- Routes never import `httpx`.
- Prompts never import `fastapi`.
- The streaming and JSON paths share one provider call, so behaviour cannot
  drift between them.

## Wire contract

```
GET  /healthz          liveness, touches nothing
GET  /readyz           readiness, probes providers (503 when not usable)
GET  /version          build identity: version, git sha, providers
GET  /v1/capabilities  actions, tts availability, limits, languages
POST /v1/translate     {text, target, source, tone, stream}
POST /v1/explain       {text, lang, depth, stream}
POST /v1/rewrite       {text, intent, tone, stream}
POST /v1/tts           {text, voice, speed, format} → audio bytes
GET  /metrics          Prometheus
```

Streaming responses are `text/event-stream` with these event types:

```
data: {"type":"start","request_id":"…"}
data: {"type":"delta","text":"…"}
data: {"type":"done","text":"full answer","latency_ms":214,"model":"…"}
```

An error mid-stream is `{"type":"error","error":{"code","message","request_id"}}`
followed by the end of the stream. `done.text` carries the full answer so a
client that joined late — or dropped a frame — never has to reconstruct it.

Non-streaming requests return `{"text","request_id","model","latency_ms"}`.

## Mac app modules

| Module | Responsibility |
|---|---|
| `Selection/SelectionReader` | AX selection, bounds, element frame, secure-field guard, clipboard fallback |
| `Selection/SelectionMonitor` | global mouse-up → debounced selection read; carries the release point |
| `Selection/HotKey` | Carbon system-wide shortcuts |
| `UI/PanelController` | window geometry, glass backdrop, dismissal |
| `UI/PanelModel` | phases, streaming, cancellation |
| `UI/PanelView` | SwiftUI content |
| `Core/APIClient` | HTTP + SSE parsing |
| `Core/Speech` | sentence chunking, server TTS, system-voice fallback |
| `Core/Settings` | preferences |

A few decisions worth knowing:

**The window sizes from SwiftUI, not Auto Layout.** `NSHostingView.fittingSize`
returns zero for a manually framed panel, so the view reports its own height
through a `PreferenceKey` and the controller follows it. Height flows one way,
which is why it cannot oscillate.

**No alpha animation on appear.** `animator().alphaValue` on a nonactivating
panel in an inactive app may never commit, leaving a window that reports
`alpha == 1` and draws nothing. The panel sets alpha directly.

**Blank background drags the panel.** The panel is borderless, so there is no
title bar to grab. A `DragGesture` behind the SwiftUI content turns blank
padding and toolbar gaps into handles, while buttons and selectable text keep
their mouse events. The gesture only marks that a drag is happening; the window
follows the pointer's screen position. `WindowDragGesture` cannot do this: it
drags only windows owned by a SwiftUI `Window` scene, and in the panel's bare
`NSPanel` it receives the drag without moving the window.

**The panel follows the active Space.** The panel is a floating,
nonactivating window, but it does not join every Space. Its
`collectionBehavior` is `.managed` plus `.moveToActiveSpace`,
`.fullScreenAuxiliary` and `.ignoresCycle`: every `present()` puts the window
on the Space in front of the user, and `.fullScreenAuxiliary` keeps it visible
over a full-screen app. `.managed` is explicit because the panel's level is not
normal, and AppKit's level-derived default there is `.transient`, which floats
in every Space. `.canJoinAllSpaces` with `.stationary` instead tied the panel
to the desktop it was opened on — after a Space switch it reappeared there at
the same screen coordinates — and left it hovering over Mission Control.

**The panel anchors to the selection, not to the pointer.** `SelectionReader`
returns the selected range's AX rect when the app reports one. Chromium (Chrome,
Electron) reports the selected text and the focused element's frame but a
zero-size rect for the range in the accessibility mode a third-party client
gets. The selection therefore also carries the mouse-up point, and the panel
anchors there when it has no rect, kept on the screen the element's frame names.
A pointer that drifts during the retry window can no longer open the panel on
another display.

## Failure behaviour

| Failure | Result |
|---|---|
| Model server down | `/readyz` 503; streaming emits an `error` event; app shows the message with a retry button |
| Model server slow | first-token latency metric rises; client timeout at 120 s |
| TTS down | that sentence plays with the system voice; reading continues |
| Gateway down | app shows a connection error in the panel; nothing is queued or lost |
| Bad token | 401 with `{"error":{"code":"unauthorized"}}` |
| Oversized input | 413 `input_too_long` before the model is called |

## Privacy boundaries

- Only the selection the user makes is sent, never keystrokes or screen content.
- `AXSecureTextField` is refused before any read, including the clipboard path.
- The clipboard fallback is off by default, snapshots and restores the
  pasteboard, and exists only for apps that do not expose their selection.
- Auth is optional but recommended the moment the bind address is not loopback.
