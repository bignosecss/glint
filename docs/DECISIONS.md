# Decisions

Short records of choices that are expensive to reverse. Each states the trade
made, not just the winner.

## 0001 — Gateway between app and model server

**Context.** The app could call `llama-server` directly.

**Decision.** Insert a thin gateway that owns prompts, limits, capability
discovery and telemetry.

**Trade.** One more process to run. In exchange, prompt changes ship without an
app build, and the app survives a model-server swap unmodified. Undo cost is low:
the gateway is ~600 lines and the app talks to one HTTP base URL.

## 0002 — OpenAI-compatible protocols on both sides of the gateway

**Context.** llama.cpp, vLLM, LM Studio, and most TTS servers already expose
OpenAI-shaped endpoints.

**Decision.** Speak `POST /v1/chat/completions` (streaming) and
`POST /v1/audio/speech` rather than inventing a schema.

**Trade.** We inherit some OpenAI quirks and cannot express server-specific
features. We gain the ability to change model servers, or move to a hosted API,
by editing an environment variable.

## 0003 — SSE for text, bytes for audio

**Context.** Explanations benefit enormously from progressive rendering;
audio does not stream usefully through SSE.

**Decision.** Text actions stream `text/event-stream` with `start`/`delta`/`done`
events; TTS returns raw audio per sentence.

**Trade.** Two response shapes in one API. Mitigated by a `stream: false` JSON
path on the same endpoints, sharing the same provider call.

## 0004 — Prompts in a module with their own tests

**Decision.** `core/prompts.py` builds message lists and nothing else.

**Trade.** An extra indirection. It buys reviewable prompt diffs and tests that
assert on behaviour ("forbids preamble") instead of string snapshots.

## 0005 — The Mac app has zero dependencies

**Context.** SwiftPM makes pulling KeyboardShortcuts, Alamofire and friends easy.

**Decision.** Carbon hot keys, `URLSession`, AppKit + SwiftUI. No third-party
packages.

**Trade.** Some boilerplate (SSE parsing, hot key registration). In exchange the
app is ~800 KB, has no supply chain, and builds with Command Line Tools alone.

## 0006 — System voice as a first-class TTS fallback

**Decision.** The app always has a speech path: server TTS when configured, the
macOS voice per sentence when not, or when a request fails.

**Trade.** Two audio paths to maintain. It means speech works on day zero,
before any model exists, and a TTS outage never breaks reading.

## 0007 — Selection read through Accessibility, not by injecting code

**Decision.** `AXUIElement` for reading and writing the selection; global
mouse-up to know when to look.

**Trade.** Some apps do not publish their selection, and the user must grant
Accessibility. The alternative — process injection or input taps — is invasive
and fragile, and the clipboard fallback covers most of the gap at the cost of a
synthetic ⌘C that is off by default.

## 0008 — Panel window sizes from SwiftUI, animates nothing on appear

**Context.** `NSHostingView.fittingSize` is unreliable inside a manually framed
panel, and `animator().alphaValue` does not commit for a nonactivating panel in
an inactive app — the window reports `alpha == 1` while drawing nothing.

**Decision.** The view measures itself and reports height through a preference;
the controller sets the frame. Alpha is set directly, without an animation.

**Trade.** No fade-in. Correctness over a 100 ms flourish; a fade can be
reintroduced as a layer animation that does not depend on app activation.

## 0009 — Deploys are images, rollback is a file swap

**Decision.** `deploy.sh` tags images with the git revision and rotates
`state/current.env` → `state/previous.env`; `rollback.sh` restores that file and
re-runs the stack, then verifies with `/readyz` and `smoke.sh`.

**Trade.** Rollback restores images and config, not data — there is no data. For
full reproducibility, `pin-images.sh` converts tags to digests.

## 0010 — Accessibility work runs on the main thread, and never inside an AX action

**Context.** The UI test presses the panel's buttons through AX. A press
executes SwiftUI's handler on the calling thread and asserts the main actor, so
driving it from a background thread crashes; and pressing 替换 re-entered AX
synchronously from inside an accessibility action, deadlocking the main thread.

**Decision.** AX calls against our own process stay on the main actor. The
write-back is deferred by one runloop turn.

**Trade.** A one-frame delay before the text is replaced. It makes the path safe
for VoiceOver and for automation, not just for a mouse click.

## 0011 — Plain-HTTP exception for the gateway

**Context.** The gateway lives on a private network or Tailscale and usually has
no certificate; ATS blocks it, and only `localhost` is exempt by default.

**Decision.** `NSAllowsArbitraryLoads` in the app's Info.plist.

**Trade.** ATS would otherwise protect against downgrade attacks, which matters
for a general-purpose client. This app has exactly one endpoint, chosen by the
user, and no other network traffic. The alternative — per-domain exceptions —
cannot work with a user-configurable host.

## 0012 — Wake Chromium's accessibility tree, then retry briefly

**Context.** Chromium and Electron (Chrome, T3 Code) leave their web-content
accessibility tree dormant until an assistive client touches the application
element. The first selection after an idle period therefore reads
`kAXErrorNoValue`, even though the app is Accessibility-trusted and the text is
visibly selected.

**Decision.** When a read finds no focused element, ask the focused application
for its role once (that is what wakes the tree), then retry from the mouse
monitor for up to ~0.5 s. Retries are cancelled by the next click.

**Trade.** A selection in a cold Electron app can take a few hundred
milliseconds to appear; warm apps and native apps read on the first attempt.
The alternative — requiring the clipboard fallback — sends a synthetic ⌘C and
mutates the pasteboard, which is why it stays opt-in.

## Update 2026-11-30

Measurements have drifted since some entries above were written: the app
binary is now 954,208 bytes (~950 KB), not ~800 KB, and the TTS port is 8000,
not 8880. See docs/audit/doc-drift.md for the audit and evidence.

## 0013 — Explicit TTS addressing, no unreachable defaults

**Context.** The tts service runs on the host network (proxy access), so the
compose service name never resolves from the gateway container. The gateway
still defaulted to `http://tts:8880/v1` (config) and `http://tts:8000/v1`
(compose) — both unreachable, twice wrong in the config case, and the failure
surfaced only as a connection error at read-aloud time. The audit
(docs/audit/doc-drift.md) recorded this as a product gap.

**Decision.** No default address. `GLINT_TTS_MODE=openai` without
`GLINT_TTS_BASE_URL` makes the gateway refuse to start with an error naming
the variable; compose no longer invents an address; `.env.example` and the
runbook explain how to find the real bridge address instead of assuming
`172.18.0.1`.

**Trade.** A misconfigured stack now crash-loops at startup instead of
degrading to no speech. The error names the fix, and `tts_mode=none` (the
default, and what `make dev` uses) is unaffected.

## 0014 — `make clean` keeps the rollback state

**Context.** `make clean` deleted `state/current.env` and
`state/previous.env` on every run, destroying the rollback point
`make rollback` depends on — and CLAUDE.md could only warn agents not to run
it, which nothing enforced.

**Decision.** `make clean` leaves `state/` alone by default;
`CLEAN_STATE=1` is the explicit opt-in that removes those two files.

**Trade.** `make clean` no longer returns the tree to a fully pristine state
without a flag; the help line and this entry document that.

## 0015 — AGENTS.md is the canonical agent contract

**Context.** The repo is worked by several harnesses (Claude Code, Codex, pi,
opencode, and possibly others). CLAUDE.md was the only instructions file, so
every harness but Claude Code started blind, and any copy made for another
harness would drift.

**Decision.** AGENTS.md at the root is the single contract. CLAUDE.md is a
stub whose last line is `@AGENTS.md`, Claude Code's import syntax. Skills move
to `.agents/skills/`, with `.claude/skills` kept as a symlink so Claude Code's
auto-discovery still finds them; harnesses that do not auto-load skills read
the paths named in AGENTS.md. docs-check now scans AGENTS.md and fails if
CLAUDE.md grows instructions of its own.

**Trade.** Claude Code pays one import hop. A harness that neither reads
AGENTS.md nor follows the symlink still needs its own path wired to
`.agents/skills/`.

## 0016 — The app bypasses the system proxy for gateway requests

**Context.** `URLSession` inherits the macOS system proxy, while `curl` and a
browser exception list do not always agree with it. On a Mac with a global
HTTP/SOCKS proxy (Clash, Surge and similar), the proxy received the gateway's
Tailscale MagicDNS name, could not resolve it, and answered 502 — so the panel
showed 连不上 for a gateway that `curl http://homelab:8787/readyz` reached with
200. The app looked broken; the gateway was healthy.

**Decision.** The `APIClient` session sets `connectionProxyDictionary = [:]`,
so every gateway request connects directly over Tailscale or the LAN and never
goes through a system proxy.

**Trade.** A gateway that is only reachable through a proxy would no longer be
used. That case is not supported: the app has one user-chosen private endpoint
and no other network traffic, and the decision mirrors 0011's single-endpoint
reasoning. Adding a proxy override later means adding a setting, not a silent
fallback.

## 0017 — A release is a tag on a proven commit, not a merge

**Context.** `main` is what CI proves: `make check` (lint, pytest, docs-check)
on ubuntu-latest. The journeys that prove behaviour — `make uitest` (Mac +
Accessibility), `make selftest` (Mac → gateway) and `make smoke` (the running
stack) — cannot run there, so a merge is integrated but not verified end to
end. The single `v0.1.0` tag was 24 commits behind `main`, and
`gateway/app/config.py` hardcoded `version = "0.1.0"`, so `/version` and the
app's About row named a release that had stopped being true.

**Decision.** Merge and release are separate events. A release is an annotated
`vX.Y.Z` tag on a commit that passed `make uitest`, `make selftest` and
`make smoke`; the tag message names the `.glint-evidence/` run. One number
covers the whole repo because the app and gateway are versioned together
(README, "One repository"): MAJOR breaks the wire contract, MINOR adds a
user-visible capability, PATCH is a fix. Tags are event-driven — a completed
capability, or a known-good point before a risky change — not calendar-driven.
The version is derived from git rather than typed: `scripts/version.sh` turns
`git describe --tags` into the `GLINT_VERSION` deploy injects and the
`GlintBuildVersion` the app bundle carries, so `/version` and the app can only
report what the checkout is.

**Trade.** Releases wait on hardware CI cannot reach, so `main` can be ahead of
the last release; that is deliberate, because a green `make check` has never
proven the panel. Deriving the version from git means a shallow clone or an
exported tarball has no tag to describe and falls back to `dev`/`0.0.0`;
builds from a real checkout are exact.

## 0018 — With no selection rect, anchor on the mouse-up point

**Context.** Chromium (Chrome, Electron) exposes the selected text and the
focused element's frame, but reports a zero-size rect for
`AXBoundsForRange` in the accessibility mode a third-party client gets, and it
will not switch to its full mode on request (`AXEnhancedUserInterface` answers
`kAXErrorNotImplemented`). The panel had no rect to use in Chrome and anchored
on `NSEvent.mouseLocation` at presentation time — after the 0.12–0.54 s retry
window from decision 0012. Any pointer movement in that window moved the panel,
including to another display: measured from the screen recordings, the panel sat
centred under the pointer, not under the selected text.

**Decision.** `SelectionMonitor` captures the release point and carries it on the
`TextSelection`; `PanelController` anchors a point anchor there, not on the live
pointer, and keeps that anchor on the screen named by the focused element's
frame. The hot-key path, which has no release event, keeps the pointer position
at the moment of the action.

**Trade.** In Chromium the panel sits at the end of the selection rather than
beside the selected line, because the rect is still unavailable. In exchange a
pointer that wanders after the selection can no longer open the panel on another
display. Native apps report the rect and keep the exact placement.

## 0019 — Every fixed bug leaves a property behind

**Context.** The fixes in this tree were proven once, by a UI run or a shell
invocation, and then only by whatever test happened to touch the same code. A
regression could pass `make check` and still reopen a bug that took a session to
diagnose: the live-pointer anchor, the stale toolbar height, the dormant
Chromium AX tree, the deploy image precedence.

**Decision.** Each fixed bug whose invariant is expressible without a window
server becomes a property test over generated inputs. Gateway and shell
invariants live in `gateway/tests/test_properties.py` (Hypothesis) and run in
`make check`; Mac invariants live in `mac/Tests/PropertyTests/main.swift` and
run via `scripts/test-swift.sh` (`make test-swift`). The Mac harness is a plain
executable compiled with `swiftc` because `swift test` needs XCTest from Xcode,
and this repo builds with Command Line Tools alone; it adds no dependency.
Properties that need a real window, Accessibility, or a container stay in
`make uitest`/`make selftest`/`make smoke`.

**Trade.** Hypothesis is a new development-only dependency (the gateway already
has several), stated here and in the commit. Pure logic had to move into small
types (`PanelGeometry`, `PanelHeightState`, `SelectionRetry`, `SecureFieldRule`)
so it could be exercised without the UI; the controller and model now call those
types. The suite cannot prove the window actually appears, which is why the
journeys remain mandatory.

## 0020 — Move the panel from the pointer, not `WindowDragGesture`

**Context.** The panel's drag layer was SwiftUI's `WindowDragGesture`, which
looks like the supported way to drag the containing window. It is a no-op in the
panel's setup: the gesture lives in a bare `NSHostingView` inside an `NSPanel`,
not in a SwiftUI `Window` scene, so it receives the drag and reports
translation, but the window never moves. `make uitest` caught it — the panel
travelled 0 of 120 points. The AppKit alternatives are closed too:
`NSWindow.performDrag(with:)` returns without starting a drag for this
borderless nonactivating panel, and `isMovableByWindowBackground` never sees the
event because the hosting view handles it.

**Decision.** The background layer is still a SwiftUI `DragGesture`, but it is
used only for hit-testing and as a clock. AppKit local monitors anchor the drag
at the press and clear it on release (a global monitor also clears releases
another app receives); the gesture's `onEnded` and the next press are backstops,
so a cancelled gesture cannot leave a stale anchor. `PanelDragSession` records the window origin
and the pointer's screen position at the press and returns the origin for the
pointer's current position; `make test-swift` proves it over generated pointer
paths, and `make uitest` drags from six blank edge and corner points plus the
toolbar spacer, checking both travel and the absolute grab point.

The pointer's screen position, not the gesture's translation, is the input: the
gesture is measured in the moving window's coordinate space, so it under-reports
once the window follows it (measured at 60 of 120 points in the first attempt).

**Trade.** The drag does not run inside a Window Server drag session, so it does
not get native space switching or tiling mid-drag. The panel is a floating,
nonactivating window that joins all spaces, so neither feature applies. In
exchange the drag works on a window shape AppKit's own API refuses, and its
arithmetic is testable without a window server.

**Update 2026-12-04.** The panel no longer joins all spaces; decision 0022
changed it to `.moveToActiveSpace`. The drag still does not run inside a Window
Server drag session, so its trade stands apart from Space membership.

## 0021 — Replace writes back without closing the panel

**Context.** The result header's 替换 button exists because Glint's 修正 flow
is only useful if the corrected text lands in the source field; copying it
elsewhere would make the user paste it by hand. The button used to call
`close()` immediately after the write, which also stopped speech. A user who
wanted to hear the translation had to listen before replacing, and could not
listen after. The label "替换选中的文字" and the `arrow.uturn.backward` icon
also read as undo, not "the result replaces the original".

**Decision.** `PanelModel.replace()` still writes the result through
`SelectionReader.write`, but no longer dismisses. The panel is nonactivating,
so the source app stays frontmost and the speech control still works. A
`didReplace` flag makes the write idempotent: the control becomes a disabled
checkmark labelled "已用结果替换原文", and `run()`/`retry()`/a new toolbar clear
it. The control is now `text.insert` with the help/AX name "用结果替换原文".
Replacing is gated on a finished result (`canReplace` is true only in `.done`):
a running stream is half a sentence, and a failed request can still hold the
partial text streamed before the error. Writing either would overwrite the
selection with a fragment and then lock the control to its confirmation.
Escape, ✕ and an outside click still dismiss.

**Trade.** The panel can cover text it just replaced, and the anchor is fixed at
presentation time, so a reflowed source can move away from it. A second press is
refused even if the first write silently failed in an app that rejects both the
AX set and the clipboard fallback — `SelectionReader.write` cannot tell us.
Both limits are accepted rather than adding a re-anchor loop and a failure
channel to the write path.

## 0022 — The panel follows the active Space

**Context.** `PanelController` used `[.canJoinAllSpaces, .fullScreenAuxiliary,
.ignoresCycle, .stationary]`. `.canJoinAllSpaces` puts one window on every
Space, and `.stationary` removes it from Space and Mission Control layout. The
panel therefore stayed tied to the desktop where it was opened: after a Space
switch it reappeared there at the same screen coordinates, and Mission Control
drew it over the overview. The panel's level is above normal, and AppKit's
level-derived default for the managed/transient/stationary group is
`.transient` — "floats in spaces" — so removing `.stationary` without naming a
replacement would have left the window on every Space again.

**Decision.** `collectionBehavior` is now `[.managed, .moveToActiveSpace,
.fullScreenAuxiliary, .ignoresCycle]`. `.managed` makes the non-normal-level
panel participate in one Space explicitly. Ordering the panel front moves it to
the Space that is active at that moment — the Space the user selected text on —
while `.fullScreenAuxiliary` keeps it above a full-screen app and
`.ignoresCycle` keeps it out of the app-window cycle. `make uitest` reads the
live window's `collectionBehavior` and fails if `.managed` is missing or
`.canJoinAllSpaces`, `.stationary` or `.transient` comes back. Cross-Space and
Mission Control behaviour is not automatable in the repo harness; verify it by
hand: present a panel, switch Spaces, then open Mission Control.

**Trade.** The panel belongs to one Space at a time, so switching away hides it
instead of carrying a stale window along. A user who changes Space while a
result is showing needs to present again (or switch back). That matches what
the panel is: an annotation on a selection in one desktop.

## 0023 — Back returns from a result to the action toolbar

**Context.** A result header had no way back to the action chips. Seeing a
translation and then wanting an explanation meant re-selecting the text or
pressing a hot key. The replace slot looked like the obvious place for a back
control, but it is the only write-back path for 修正 (decision 0021);
repurposing it would leave corrected text copy-only.

**Decision.** The result header starts with a `chevron.left` control named
"返回操作", before the title. `PanelModel.back()` cancels any stream, stops
speech, clears the result and returns to `.idle` with the same `selection`, so
the chips can run another action without a re-read. It reuses
`PanelHeightState.present()` to shrink the window to the compact height rather
than inheriting the result's. The replace control keeps its slot in the action
cluster. Back is not shown in the permission notice: that state has no
selection to act on, so there is no toolbar to return to.

**Trade.** Going back discards the result; `重新生成` is the control for
keeping the same action and asking again. A user cannot go back and forward to
compare two results — each action starts a fresh stream.

## 0024 — The docs site is served from seoul-derp, not GitHub Pages

**Context.** The landing page and the architecture page were published by
the GitHub Pages workflow to `https://bignosecss.github.io/glint/`. The
public repo stays public as source, but the docs site belongs on our own
Seoul server beside `derp.bignose.xyz` and `bdesign.bignose.xyz`, behind the
same nginx and ACME setup, so the site is not tied to GitHub Pages
availability or configuration.

**Decision.** The Pages workflow is removed and `make deploy-docs`
(`scripts/deploy-docs.sh`) stages `landing/` (minus its README) plus
`docs/architecture/index.html` as `/architecture.html`, streams the staged
directory over SSH, swaps it into `/var/www/glint` atomically, and checks the
live pages match the staged bytes. nginx serves `glint.bignose.xyz` from that
directory with the same TLS, headers and cache rules as the other static site;
the server's existing ACME client issues and renews the certificate from the
shared `/var/www/letsencrypt` webroot. The repository homepage points at
`https://glint.bignose.xyz/`.

**Trade.** Publishing is a manual command from a machine with SSH access to
seoul-derp instead of a push-triggered workflow, and the server has no rsync, so
the script ships a tar stream over SSH. In exchange the site uses no
GitHub-specific hosting, no deploy keys live in GitHub secrets, and the server
gains only a static directory and one nginx server block.
