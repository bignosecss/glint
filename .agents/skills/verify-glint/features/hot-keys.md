# Hot keys

Global shortcuts act on the current selection without opening the status
item: `⌃⌥T` translates, `⌃⌥E` explains, `⌃⌥R` reads aloud.

## Sub-features

- `hotkey-translate` posts `⌃⌥T` and runs translate on the live selection.
- `hotkey-explain` posts `⌃⌥E` and runs explain on the live selection.
- `hotkey-read` posts `⌃⌥R` and speaks the selection without a model call.
- `hotkey-none` beeps and shows no panel when there is no usable selection.
- `hotkey-registered` reports registration count and failures in `--selfcheck`
  only. The status item permission line is Accessibility trust, not shortcut
  health.

## How to get to it (user POV)

- Select text in any app, then press `⌃⌥T`.
- Select text, then press `⌃⌥E`.
- Select text, then press `⌃⌥R`.

## Driving it with verify-glint

Preconditions:

- Doctor passed. `axTrusted=true`.
- Gateway ready when translating or explaining. `⌃⌥R` alone needs only the
  system voice.
- Focus is on a window with a non-empty selection, not on the Glint panel.

- **Registration.** Run
  `"$HOME/Applications/Glint.app/Contents/MacOS/Glint" --selfcheck`. Expect
  `hotkeysRegistered=3` and `failed=[]`.
- **Translate path.** Drive the full UI suite. Run `make uitest`. Expect
  `⌃⌥T opens the panel` and `hotkey path produced text`.
- **Explain path.** The same suite presses 解释 through the toolbar. For the
  hot key alone, post `⌃⌥E` the way a keyboard would while a selection is
  live. Expect the panel to open and `explain produced text` when the suite
  covers it, or a result header titled 解释 in a manual drive.
- **Read path.** Press `⌃⌥R` with a selection by hand. Expect speech to start
  with no translate request. `make uitest` presses the 朗读 toolbar chip and
  posts `⌃⌥T` only; it does not drive `⌃⌥R`.
- **No selection.** Clear the selection, press `⌃⌥T`. Expect a beep and no
  panel. The suite does not assert this negative; record it only if you drive
  it by hand.
- **Proof.** Keep `report.json`, `drive.log`, and the selfcheck transcript in
  the evidence directory.

## Gotchas

- Hot keys are Carbon shortcuts. Another app may already own `⌃⌥T`. A failed
  registration shows up in selfcheck as a non-empty `failed=[...]` array, not
  as a silent miss.
- The suite re-asserts focus before posting `⌃⌥T` so a lost focus is not
  mistaken for a dead shortcut. Manual drives must do the same.
- After a replace drive, re-select text before the next hot key so the
  shortcut has a live selection.
- `⌃⌥R` does not require the gateway. Do not mark the whole feature BLOCKED
  when only translate is down; block only the sub-features that need the
  model.
- Keyboard posting uses the HID event tap. If event listening is denied
  (`monitorsCanFire=false`), both mouse-up and synthetic keys fail. Fix
  Accessibility first.
