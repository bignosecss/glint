# Replace in place

Write the finished result back over the original selection through the
Accessibility API, or copy it to the pasteboard first.

## Sub-features

- `replace-ax` sets `AXSelectedText` on the focused element, keeps the panel
  open, and shows a √ confirmation.
- `replace-once` refuses a second write for the same result; regenerating
  clears the confirmation.
- `replace-fallback` posts ⌘V after a clipboard swap when the direct AX write
  fails, then restores the previous clipboard.
- `copy-result` puts the result on the general pasteboard.
- `copy-selection` copies the source selection when no result exists.
- `replace-secure` skips the AX write into a secure text field, then still
  falls through to clipboard ⌘V. Read never returns secure-field text.

## How to get to it (user POV)

- Select a phrase, translate it, choose 替换 in the result header.
- Select a phrase, translate it, choose 复制, then paste elsewhere.
- Choose 复制 before any action to copy the original selection.

## Driving it with verify-glint

Preconditions:

- Doctor passed. `axTrusted=true`.
- Gateway ready so a result exists to write.
- A live editable selection is focused, not a read-only document.

- **End-to-end replace.** Run `make uitest`. Expect `live selection
  translated`, `replace writes back into the source field` with the fixture
  string in the detail field, `replace keeps the panel open`, `replace shows
  its confirmation`, and `a second replace does not write again`.
- **Speak around replace.** In the same run, expect `result speech starts
  before replace` and `result speech starts after replace`, then `panel closes
  after the replace flow`.
- **Copy path.** In the same run, expect `copy puts the result on the
  pasteboard` with the pasted string in the detail field.
- **Header actions present.** Expect `result header has copy` after a finished
  translate.
- **Secure field.** Focus a password field, select any text, press 替换. Expect
  no panel body containing the password (read refuses secure fields). The write
  path skips AX for secure fields but still runs clipboard ⌘V, so the field
  and pasteboard may change for up to 0.3 s until restore. Drive this by hand;
  uitest does not open a secure field.
- **Proof.** Keep `report.json` and `drive.log`. The replace check's detail
  field is the post-write fixture string; that is the side effect.

## Gotchas

- The AX write is deferred one runloop turn when it runs inside an
  accessibility action. Nested synchronous AX calls deadlock the main thread.
  A stall over 350 ms fails uitest for this reason.
- Apps that do not expose `AXSelectedText` fall back to synthetic ⌘C only
  when clipboard fallback is enabled in settings. Default is off.
- The write path always ends in clipboard swap and ⌘V when the AX set is
  skipped or fails. Clipboard restore runs after 0.3 s. Assert the user's
  clipboard after that window, not during it.
- Read-side clipboard fallback (synthetic ⌘C) is separate and is off by
  default. It is not the same as the write path above.
- Replace keeps the panel open and confirms with √. Re-select text before the
  next action; a second press on the same result is refused so the clipboard
  fallback cannot append the text twice.
- Writing into a field that rejects `AXSelectedText` still returns success
  from the clipboard fallback path. Confirm the field content, not only the
  exit code.
- Against the stub provider the result often embeds the source phrase
  (`[stub] quick brown fox`). The uitest check
  `replace writes back into the source field` also requires the fixture to no
  longer contain `quick brown fox`, so it can fail even when the write landed.
  Treat that FAIL as a stub/assertion mismatch unless the fixture is unchanged.
