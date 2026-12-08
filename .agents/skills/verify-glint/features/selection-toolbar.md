# Selection toolbar

Select text in any app and a small glass panel appears above the selection
with the actions 翻译, 解释, 朗读, 修正, and 关闭.

## Sub-features

- `toolbar-show` presents the compact chip row for a useful selection.
- `toolbar-auto` appears after a mouse-up when auto-show is on.
- `toolbar-manual` opens from the status item menu actions without a click on
  the selection.
- `toolbar-result` swaps chips for a result header with 返回操作, 复制, 替换,
  朗读, 重新生成, and 关闭.
- `toolbar-back` returns from a result to the action chips with the same
  selection, cancelling a stream and restoring the compact height.
- `toolbar-represent` returns to the compact height after a result is closed.
- `toolbar-stub-banner` labels stub-provider text as placeholder content.

## How to get to it (user POV)

- Select two or more characters in any app, then release the mouse.
- Choose 翻译选区, 解释选区, or 朗读选区 from the Glint status item.
- Press `⌃⌥T`, `⌃⌥E`, or `⌃⌥R` while a selection is live.
- Open Glint from `make app-run` with `--panel-demo` to see a canned panel
  without a gateway.

## Driving it with verify-glint

Preconditions:

- Doctor passed. Gateway ready on `127.0.0.1:8787`.
- `~/Applications/Glint.app` is installed and trusted for Accessibility.
- No other Glint panel is on screen.

- **Full panel path.** Drive the real toolbar, result header, and close.
  Run `make uitest`. Expect exit code 0, `UITEST PASSED`, and checks named
  `toolbar exposes 翻译`, `toolbar exposes 解释`, `toolbar exposes 朗读`,
  `toolbar exposes 修正`, `toolbar exposes 关闭`, `panel is visible`, and
  `panel closed`.
- **Compact re-present.** After a result, the next toolbar must not inherit
  the result height. In the same uitest run, expect
  `re-presented toolbar is compact` with the measured heights in the detail
  field.
- **Back to the actions.** After a result, 返回操作 must return to the chips
  with the same selection. Expect `back returns to the action toolbar`,
  `back restores the compact height`, `back shows the action chips`, and
  `back keeps the selection usable`.
- **Live selection entry.** A real text view selection must raise the toolbar.
  Expect `AX reads a live selection` and `toolbar appears for a selection`.
- **Mouse-up entry.** A stray mouse-up over a selection must open the chips.
  Expect `mouse-up on a selection opens the toolbar` and
  `mouse path shows the action chips`.
- **Stub banner.** With `GLINT_LLM_PROVIDER=stub`, a finished translate shows
  the placeholder notice under the result. Capture `report.json` after a pass
  and confirm the translate checks produced text. The banner itself is visible
  in the panel, not in the JSON; a human glance or a screenshot confirms it.
- **Proof.** Copy `/tmp/glint-uitest.json` to the run's `report.json`, keep
  `drive.log`, and write `outcome.txt`.

## Gotchas

- Selections under two characters are ignored (`isUseful`). Use a longer
  fixture string.
- Secure text fields never raise a toolbar. That is correct behavior, not a
  failure.
- Chromium and Electron keep their accessibility tree dormant. Glint wakes it
  on the first read. If the first selection does nothing, select again after
  the app has been frontmost once.
- Clicks inside the panel are ignored by the monitor. Move the pointer outside
  the panel before selecting again.
- Rebuilding the app changes the ad-hoc signature. macOS may ask for
  Accessibility again; rerun Doctor.
- `make uitest` installs over `~/Applications/Glint.app`. Another session's
  drive can race this one. One run at a time.
