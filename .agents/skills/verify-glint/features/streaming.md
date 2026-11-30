# Streaming translate and explain

Tokens render in the panel as they arrive from the gateway. The header shows
either a spinner while running or the elapsed milliseconds when the stream
finishes.

## Sub-features

- `stream-translate` posts to `/v1/translate` with streaming enabled and
  appends delta text.
- `stream-explain` posts to `/v1/explain` and does the same.
- `stream-done` replaces partial text with the final payload and stamps
  latency.
- `stream-error` shows the gateway error message in the panel body instead of
  failing silently.
- `stream-limit` refuses input over `max_input_chars` before any request.
- `stream-stub-banner` marks stub-provider output as placeholder text.
- `stream-throttle` coalesces window resizes while tokens arrive.

## How to get to it (user POV)

- Select a sentence, choose 翻译, watch characters appear before the stream
  ends.
- Choose 解释 for a longer breakdown of the same selection.
- Choose 修正 for a grammar rewrite.
- Read the millisecond count in the result header after a finished action.
- Read the placeholder notice when the gateway is in stub mode.

## Driving it with verify-glint

Preconditions:

- Doctor passed. `make smoke` already proved `/v1/translate` returns text.
- App points at the stub gateway (`make dev`).
- A selection of at least two characters is ready.

- **Headless stream.** Run `make selftest`. Expect exit code 0, a line
  `stream  N deltas, M chars` with `N >= 1` and `M > 0`, a non-empty
  `result` line, and a final `OK`.
- **Panel stream.** Run `make uitest`. Expect `pressed 翻译`,
  `translate finished`, `translate produced text`, and
  `panel grew for the result` with the before and after heights in the
  detail field.
- **Explain stream.** In the same uitest run, expect `explain finished` and
  `explain produced text`.
- **Error path.** Stop the gateway, then press 翻译. Expect the panel body to
  show the transport error text and the phase to fail. Restart the gateway
  before the next proof.
- **Limit path.** Select more than `max_input_chars` (4000 with the fallback
  capabilities). Expect a panel error that names the limit and no network
  request. This check is not in uitest; drive it by hand and record the panel
  text.
- **Proof.** Keep `report.json` from uitest and the full selftest stdout in
  `drive.log`.

## Gotchas

- Stub output is not a real translation. The panel labels it. Do not assert
  dictionary quality against the stub.
- Latency numbers move run to run. Assert that the field appears and is a
  positive integer, not a fixed value.
- A fast local stub can finish before you sample intermediate height. The
  suite's `panel grew for the result` check still holds because the result
  body is taller than the chip row.
- Canceling a panel run (`关闭` or a new action) cancels the stream. A canceled
  run is not a failed stream; do not treat a missing final `done` after an
  intentional close as a bug.
- `make selftest` reads `glint.baseURL` from UserDefaults. Point it at
  `http://127.0.0.1:8787` before the run or the probe hits the wrong host.
