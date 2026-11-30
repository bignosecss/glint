# Glint verification map

This directory is the maintained source for verifying Glint's user-facing
behavior. Read the index before driving the app, then use the matching feature
file as the recipe. The launch, doctor, evidence, and cleanup rules live in
`../SKILL.md`.

## Baseline preconditions

- Launch the stub gateway with `make dev` and wait with
  `./scripts/wait-ready.sh 60`.
- Install the app with `make app && make install` when
  `~/Applications/Glint.app` is missing or stale.
- Confirm Accessibility with `Glint --selfcheck`: `axTrusted=true`,
  `monitorsCanFire=true`, `read=ok`.
- Point the app at `http://127.0.0.1:8787`. The stub provider answers
  translate and explain. TTS is off (`GLINT_TTS_MODE=none`); speech falls back
  to the system voice.
- Never drive an instance this run did not start.

## Driving conventions

- Start every recipe from the baseline state unless its preconditions say
  otherwise.
- Prefer Accessibility titles the panel already exposes: `翻译`, `解释`,
  `朗读`, `修正`, `关闭`, `复制`, `替换`.
- Treat every command as literal. Keep quoted names and flags unchanged.
- Run gateway checks through `make smoke` or `make selftest`.
- Run panel checks through `make uitest`.
- Cleanup removes processes and scratch state. Never remove proof artifacts
  under `.glint-evidence/`.

## Proof and skip reporting

- Capture the user action and the resulting state, not only the final screen.
- UI proof is the uitest JSON report (`report.json`) plus `drive.log`.
- Gateway proof is the command's stdout, stderr, and exit code.
- Record the feature ID and entry point used with every artifact.
- Report an unreachable path with the attempted command and the unmet
  precondition.
- Do not report a skipped entry point as verified through a different path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the
user-visible behavior. It then uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify-glint` starts with `Preconditions:` and uses labeled
   bullets that pair each user action with an exact command and observable
   result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

Keep implementation details out of the map. Name only user paths, stable
handles, required state, commands, and observable proof.

## Features

- [Selection toolbar](./selection-toolbar.md) covers the glass chips above a
  selection, auto-show, and the result header.
- [Hot keys](./hot-keys.md) covers `⌃⌥T`, `⌃⌥E`, and `⌃⌥R` from any app with a
  live selection.
- [Streaming translate and explain](./streaming.md) covers token render, the
  latency readout, and the stub-provider banner.
- [Replace in place](./replace-in-place.md) covers writing the result back over
  the selection and the clipboard write path.
- [Speech](./speech.md) covers 朗读, server TTS when configured, and the
  system-voice fallback.
