---
name: verify-glint
description: Launch the Glint Mac panel and stub gateway, check preconditions, drive a mapped feature with the repo's own make and scripts targets, and save proof under .glint-evidence/. Use when asked to verify Glint behavior, run uitest/selftest/smoke, or prove a selection-toolbar feature end to end.
---

# verify-glint

Drive the real Glint app and gateway the way a user does. Reuse this repo's
targets only: `make dev`, `make uitest`, `make selftest`, `make smoke`,
`scripts/uitest.sh`, `scripts/wait-ready.sh`. Do not invent a second harness.

Read a feature recipe from `features/` before driving. The index is
`features/README.md`.

Work from the repo root. Every command below runs there.

## Launch

Start the stub gateway first. Docker is not required.

```bash
make dev
```

`make dev` binds `127.0.0.1:8787` with `GLINT_LLM_PROVIDER=stub` and
`GLINT_TTS_MODE=none`. Leave that process running for the whole drive.

Wait until the gateway answers:

```bash
./scripts/wait-ready.sh 60
```

Ready means `GET /readyz` returns HTTP 200. A process that is up but not ready
is not a usable instance.

Build and install the app once per run when `~/Applications/Glint.app` is
missing or older than `mac/`:

```bash
make app && make install
```

Do not drive a second gateway or a second app instance. One run owns
`127.0.0.1:8787` and one `Glint.app`.

## Doctor

Run this before any drive. Each check is read-only. Stop on the first BLOCKED
item and name the missing precondition. Do not continue and do not report PASS.

- **Platform.** `uname` is `Darwin`. This skill does not run on Linux.
- **Gateway.** `./scripts/wait-ready.sh 30` exits 0. If not, Launch did not
  finish.
- **Contract.** `make smoke` exits 0 against the running gateway. With the stub
  provider, TTS may answer 503; smoke treats that as ok.
- **App present.** `test -x "$HOME/Applications/Glint.app/Contents/MacOS/Glint"`.
  If missing or stale, run `make app && make install`, then recheck.
- **Accessibility.** The installed binary must be trusted for Accessibility.
  Probe it:

  ```bash
  "$HOME/Applications/Glint.app/Contents/MacOS/Glint" --selfcheck
  ```

  The report must include `axTrusted=true` and `read=ok`. If `axTrusted=false`,
  open System Settings > Privacy & Security > Accessibility, enable Glint, then
  rerun. Rebuilds that change the code signature can revoke the grant.
- **Event listening.** The same selfcheck line `monitorsCanFire=true` is
  required for mouse-up driven toolbars.
- **Port ownership.** `lsof -nP -iTCP:8787 -sTCP:LISTEN` shows only the
  gateway this run started. Another owner is BLOCKED.

Copy the full doctor transcript into the run's evidence directory before
driving.

## Drive

Pick one feature file from `features/`. Follow its `Driving it with verify-glint`
section literally. Preconditions that fail make that feature BLOCKED. Never
weaken a recipe to force a pass.

The repo harnesses, in order of how much of the user path they cover:

| Command | What it proves |
|---|---|
| `make selftest` | Headless app to gateway: health, capabilities, one streamed translate. No UI. |
| `make uitest` | Full panel through Accessibility: toolbar chips, translate, explain, copy, replace, hot key, mouse-up. Fails on a main-thread stall over 350 ms. |
| `make smoke` | Gateway contract only: healthz, version, capabilities, translate, tts, metrics. |
| `scripts/uitest.sh` | Same as `make uitest` when you already built the app. |
| `scripts/wait-ready.sh` | Gateway readiness gate, not a feature drive. |

For a UI feature, prefer `make uitest`. For a gateway contract feature, prefer
`make smoke` or `make selftest`.

Capture stdout and stderr from the drive command. Exit code 0 with the expected
observable end state is a pass. Exit code 0 with a missing end state is a fail.

## Evidence

Every run writes to one directory:

```bash
RUN_ID="$(date +%Y%m%dT%H%M%S)-$$"
EV=".glint-evidence/$RUN_ID"
mkdir -p "$EV"
```

Put these files in `$EV`:

| File | Content |
|---|---|
| `meta.txt` | run id, ISO date, `git rev-parse HEAD`, `git branch --show-current` |
| `doctor.txt` | full Doctor transcript, including selfcheck output |
| `drive.log` | full stdout and stderr of the drive command |
| `report.json` | copy of `/tmp/glint-uitest.json` when uitest ran |
| `outcome.txt` | one line: `PASS`, `FAIL`, or `BLOCKED` plus the reason |

Proof standards:

- Exercise the user path in the feature file, not an internal setter or a
  test-only endpoint.
- Capture the action and the resulting state, not only the final line of
  output.
- For uitest, keep `report.json`. It holds every check name, ok flag, detail,
  and `maxGapMs`.
- Mocks are allowed only where the product already isolates the boundary. The
  stub LLM provider is that boundary for translate and explain. The system
  voice is that boundary for TTS when the gateway reports `tts_mode=none`.
- `.glint-evidence/` is gitignored. Never commit proof artifacts.

## Cleanup

Stop only what this run started. Never kill by process name alone.

```bash
# Gateway: find the PID that owns 8787 from this run, then kill that PID.
lsof -nP -iTCP:8787 -sTCP:LISTEN
kill <pid-from-this-run>

# App: only if this run launched it for a drive that is finished.
pkill -f "$HOME/Applications/Glint.app/Contents/MacOS/Glint" || true
```

Cleanup removes processes and scratch state. It never deletes
`.glint-evidence/`. After cleanup, confirm the evidence directory still exists
and still holds `meta.txt` and `outcome.txt`. A cleanup that eats the proof
fails the run.

Do not run `make clean` during a proof run. It deletes `build/` and is not
required to stop a drive.

## Helpers

No helper scripts ship with this skill. Use these shell fragments as written.

Evidence directory:

```bash
RUN_ID="$(date +%Y%m%dT%H%M%S)-$$"
EV=".glint-evidence/$RUN_ID"
mkdir -p "$EV"
printf 'run=%s\ndate=%s\ncommit=%s\nbranch=%s\n' \
  "$RUN_ID" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  "$(git rev-parse HEAD)" "$(git branch --show-current)" > "$EV/meta.txt"
```

Save a command and its streams:

```bash
run_logged() {
  local log="$1"; shift
  set +e
  "$@" >"$log" 2>&1
  local code=$?
  set -e
  printf 'exit=%s\n' "$code" >>"$log"
  return "$code"
}
```

Finish a run:

```bash
printf '%s\n' "$1" > "$EV/outcome.txt"
ls -la "$EV"
```

If a drive fails, still write `outcome.txt`, still run Cleanup, and still
confirm the evidence survived.
