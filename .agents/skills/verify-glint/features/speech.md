# Speech

朗读 speaks the selection or the result aloud. The gateway TTS is used when it
is configured and reachable; otherwise the system voice takes over sentence by
sentence.

## Sub-features

- `speech-selection` speaks the live selection from the toolbar chip or
  `⌃⌥R`.
- `speech-result` speaks the finished result from the result header.
- `speech-server` prefers `POST /v1/tts` when the server-TTS setting is on and
  an API client exists. Playback does not read `capabilities.tts`.
- `speech-system-fallback` uses `AVSpeechSynthesizer` for a sentence when the
  server TTS fails or is disabled.
- `speech-stop` stops playback from the panel or on a new action.
- `speech-empty` does nothing when the text is empty.

## How to get to it (user POV)

- Select text and choose 朗读 in the toolbar.
- Finish a translate, then choose the speaker icon in the result header.
- Press `⌃⌥R` with a selection.
- Toggle 朗读优先使用服务器语音 in Settings.

## Driving it with verify-glint

Preconditions:

- Doctor passed.
- With `GLINT_TTS_MODE=none` (the `make dev` stub), expect system-voice
  fallback. Do not mark BLOCKED for missing server TTS in that mode.
- Output volume is audible or the process can still report `isSpeaking`.

- **Toolbar speak.** Run `make uitest`. Expect `pressed 朗读`,
  `speech started` with `isSpeaking=true`, and `panel survives 朗读`.
- **Contract when TTS is on.** Against a gateway with TTS enabled, run
  `make smoke`. Expect either `tts 200 (audio returned)` or, when TTS is off,
  `tts 503 (disabled; the app uses the system voice)`.
- **Fallback by construction.** With the stub gateway, press 朗读 and confirm
  audio still starts. That is the system-voice path. Server TTS is not
  exercised in this mode; mark `speech-server` BLOCKED with reason
  `GLINT_TTS_MODE=none`.
- **Stop.** Press 关闭 or start another action while speaking. Expect
  `isSpeaking=false` shortly after. The suite stops speech after its own
  check; a manual drive should assert stop explicitly.
- **Proof.** Keep `report.json` and `drive.log`. Note in `outcome.txt` which
  speech sub-features ran and which were BLOCKED.

## Gotchas

- Sentence-level fallback means one failed TTS request degrades one sentence,
  not the whole read. A mid-read glitch is not a full feature failure.
- `朗读` in the toolbar speaks the selection even when a result is on screen.
  The header speaker speaks the result.
- Stub mode never calls `/v1/tts` successfully. Reporting `speech-server` as
  verified from a stub run is a false pass.
- `make smoke` reports whether the gateway has TTS. The app's speak path does
  not consult that capability flag; it only checks the setting and the client.
- Silent CI machines may report `isSpeaking=true` without audible output.
  The boolean is the contract uitest asserts.
- Changing the target language changes the system voice language mapping
  (`zh-Hans` to `zh-CN`, `zh-Hant` to `zh-TW`).
