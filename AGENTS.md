# AGENTS.md — working rules for agents in this repo

This file is the single agent contract for every harness (Claude Code, Codex,
pi, opencode, and whatever comes next). `CLAUDE.md` is a stub that imports it
with `@AGENTS.md`; edit this file, never the stub.

Glint is a Mac selection toolbar: select text anywhere, get a translation,
explanation or correction in a small floating panel, read aloud. The models run
on a homelab box; the Mac runs a menu-bar app the repo records at ~950 KB
(docs/DECISIONS.md's 2026-11-30 update note; the size is not gated).

Three surfaces, one contract (see docs/ARCHITECTURE.md):

| Surface | Where | What it is |
|---|---|---|
| **mac app** | `mac/` | SwiftPM app, zero dependencies: AX selection, glass panel, TTS fallback |
| **gateway** | `gateway/` | FastAPI service (port 8787): prompts, limits, SSE streaming, metrics |
| **tts** | `tts/` | Optional Kokoro TTS wrapper (port 8000, OpenAI speech shape, Chinese G2P) |

## Commands

Make is the documented entry point. Run from the repo root. The Docker rows
read `.env`, so copy `.env.example` to `.env` and set `GLINT_AUTH_TOKEN` first.

| Command | Proves | Prerequisites | Time | Runs on |
|---|---|---|---|---|
| `make check` | lint + tests + docs-check all pass; the pre-push bar | uv installed; nothing else | < 1 min | any machine |
| `make docs-check` | mechanically checkable doc claims (targets, paths, routes, ports, env vars) match the tree | none | seconds | any machine |
| `make deploy-docs` | landing + architecture page staged, published to https://glint.bignose.xyz/ on seoul-derp, and the live bytes match the stage | SSH access to seoul-derp (key-only) | seconds | any machine with SSH |
| `make version` | prints the git-derived build identity (`git describe`) that deploy and the app bundle embed | none | instant | any machine |
| `make test` | gateway pytest suite, including the regression properties, is green | uv | seconds | any machine |
| `make test-swift` | the Mac app's regression properties (placement, retries, secure fields, proxy, speech) pass | macOS + Swift toolchain (Command Line Tools is enough) | first compile ~1 min | macOS only |
| `make lint` | ruff check + format pass | uv | seconds | any machine |
| `make fmt` | — (writes; apply formatting) | uv | seconds | any machine |
| `make dev` | gateway serves on 127.0.0.1:8787 with stub LLM (no weights, no Docker) | uv | seconds, keeps running | any machine |
| `make uitest` | the app drives its own UI through Accessibility (translate/explain/read/copy/replace/hot key) and fails when a main-thread gap reaches 350 ms | macOS + Accessibility permission for Glint | first build minutes, rebuild ~1 min | macOS only |
| `make selftest` | headless app→gateway path: health, capabilities, one streamed translate | built app (target builds it) + a reachable gateway, e.g. `make dev` | seconds | macOS only |
| `make smoke` | the running gateway answers health, version, capabilities, one translate, TTS and metrics (not explain/rewrite) | a running gateway (local `make dev` or homelab) | seconds | any machine |
| `make up` | compose starts the gateway and `/readyz` answers | Docker + `.env` | ~1 min | homelab (or any Docker host) |
| `make up-models` | gateway + llama.cpp model server ready | Docker, `.env`, model downloaded via `make model` (~2.5 GB) | minutes (wait-ready up to 180 s) | homelab |
| `make model` | the GGUF is in `./models` | Hugging Face access; default GGUF ~2.5 GB, overridable via `GLINT_MODEL_REPO`/`GLINT_MODEL_FILE` | download-sized | homelab |
| `make deploy` | new image built from this tree, deployed, smoke-tested, rollback state rotated | homelab with Docker + `.env` | minutes | homelab |
| `make rollback` | the previous image is running and healthy again | a prior `make deploy` | minutes | homelab |
| `make pin` | image tags pinned to digests in `state/pinned.env` | a verified stack | seconds | homelab |
| `make app` | Glint.app builds into `build/`, signed with the stable "Glint Dev" identity if present, else ad-hoc | macOS + Swift toolchain | minutes first time | macOS only |
| `make install` | that bundle is copied to ~/Applications | `make app` | seconds | macOS only |

Everything above `make smoke` in the table runs locally without Docker or a
homelab; `make uitest` additionally needs the Accessibility permission. Times
are approximate: `make check`/`test`/`lint`/`docs-check` were measured here;
the Docker and macOS rows depend on the machine.

## Layout and change-sync map

| Directory | Owns |
|---|---|
| `gateway/app/` | the wire contract, prompts, streaming, providers, metrics |
| `gateway/tests/` | gateway behaviour tests (pytest) |
| `mac/Sources/Glint/` | selection (AX), panel UI, APIClient, speech, settings |
| `tts/` | the optional TTS service |
| `compose.yaml` / `compose.gpu.yaml` | how the stack runs; ports and env wiring |
| `scripts/` | deploy, rollback, deploy-docs, smoke, wait-ready, fetch-model, pin, bundle-app, uitest, docs-check, version |
| `docs/` | ARCHITECTURE (why/shape), RUNBOOK (operations), DECISIONS (choices); `docs/audit/` holds dated drift audits |
| `docs/architecture/` | the living isometric architecture diagram: drawing source, self-contained page, exports; the drawing-to-module map and regenerate commands are in its README; published with the landing page at https://glint.bignose.xyz/architecture.html |
| `.agents/skills/` | agent verification skills — read before verifying |

When you change one side, move the others in the same commit:

- **Wire contract** (route, request field, SSE event, error code in
  `gateway/app/`): update `mac/Sources/Glint/Core/APIClient.swift` and the
  decoded types in `mac/Sources/Glint/Core/Models.swift` (plus any panel code
  that reads a changed field), `docs/ARCHITECTURE.md`'s wire-contract block, and
  `gateway/tests/`. Then run `make check` — docs-check asserts route names,
  request fields, SSE event names and error codes quoted in
  docs/ARCHITECTURE.md against the gateway source.
- **New env knob** in `gateway/app/config.py`: add it to `.env.example` and
  `compose.yaml` (docs-check fails an `.env.example` knob nothing consumes, and
  a `GLINT_*` named in docs that is not a real knob).
- **New Make targets or scripts**: mention them in README.md/docs only if they
  are real, and run `make docs-check` — docs-check fails a `make <x>` or
  `scripts/<x>.sh --flag` named in docs that does not exist.
- **Any doc edit**: run `make docs-check` before you finish (it is read-only,
  seconds, idempotent).

## Verification discipline

- **Done means:** `make check` passes **and** the journeys your change touches
  are proven. Journeys: `make uitest` for panel/UI behaviour, `make selftest`
  for the app↔gateway path, `make smoke` for the gateway contract, `make
  test-swift` for the app's pure logic. A green `make check` alone is not done
  for behaviour changes.
- `make test-swift` is mandatory when you change the pure logic under `mac/`
  (placement, height state, retries, secure fields, proxy configuration, speech
  segmentation). It needs macOS but not Xcode or Accessibility.
- `make uitest` is mandatory when you change anything under `mac/` (Selection,
  UI, Core) or anything it drives (hot keys, panel labels, write-back). It
  needs the Accessibility permission; a rebuild can change the signature and
  revoke the grant — see docs/RUNBOOK.md, "Common problems", paragraph
  "macOS asks for Accessibility after every rebuild", before re-granting.
- `make selftest` when you change the app↔gateway path (APIClient, streaming,
  request/response models) or gateway routes. `make smoke` when you change the
  gateway contract or how the stack runs — but note smoke never calls
  `/v1/explain`, `/v1/rewrite`, `/readyz` or `/`; changes there need
  `gateway/tests/` (and `make selftest` where the app reads them).
- Evidence goes to `.glint-evidence/<run-id>/` (gitignored, never committed),
  with the run id formatted as in the skill (`$(date +%Y%m%dT%H%M%S)-$$`):
  command output, `/tmp/glint-uitest.json` report, one-line outcome. No proof
  directory, no "verified" claim.
- `make clean` keeps `state/current.env` and `state/previous.env` (the rollback
  state `make rollback` depends on); set `CLEAN_STATE=1` to remove them too.
  Do not run `make clean` during a proof run and never on the homelab (see
  Prohibitions).

## Task workflow

Every bug fix or feature gets its own worktree and branch off the current
`origin/main`. Do not work directly on `main`.

1. **Worktree.** `git worktree add ../glint-<task> -b <type>/<task>
   origin/main`, or start a T3 worktree thread. One task per worktree.
2. **Implement and gate locally.** Run `make check`. For a behaviour change,
   also run the journeys it touches: `make uitest` for `mac/`, `make selftest`
   for the app↔gateway path, `make smoke` for the gateway contract. Keep proof
   under `.glint-evidence/<run-id>/`.
3. **Commit and open a PR.** Push the branch and open a PR against `main`.
   The body states what changed, the commands run, and any known limits.
4. **CI and review.** Every PR runs `make check` on ubuntu-latest. Fix failing
   checks and review threads; never force-push a shared branch. `make uitest`
   stays local because it needs a Mac and the Accessibility permission.
5. **Merge.** Merge only when `make check` is green and the PR is mergeable.
   Fast-forward may be disabled; a merge commit is fine.
6. **Clean up after merge.** Update `main`, delete the remote and local branch,
   remove the worktree with `git worktree remove`, and stop any gateway or app
   the verification started. Keep `.glint-evidence/`; never commit it.

For pstack runs, the Opening a PR, Babysit, and Shipping playbooks drive steps
3-5; this repo's `make` targets and CI are the gates they use.

## Docs discipline

- `README.md` = how-to. `docs/ARCHITECTURE.md` = explanation (shape, contract,
  failure behaviour). `docs/RUNBOOK.md` = operations. `docs/DECISIONS.md` = why.
- The living architecture diagram (`docs/architecture/`) follows the same rule:
  when a port, route, module or the shape in `docs/ARCHITECTURE.md` changes,
  check its mapping table and regenerate (commands in
  `docs/architecture/README.md`).
- Behaviour change ⇒ the matching doc moves in the same commit.
  `make docs-check` is the gate: run it before finishing any change to
  README, docs/, Makefile, gateway routes/schemas, compose files, config knobs
  or a doc-named script. docs-check reads AGENTS.md, so this file's own target
  and path references are gated; `CLAUDE.md` is only a stub that imports it.
- New decisions are appended to docs/DECISIONS.md with the next unused number
  (0016 at the time of writing). Never rewrite a historical entry; add a dated
  update note (see the 2026-11-30 note at its end).
- Before writing docs, run `make docs-check` and read
  `.agents/skills/verify-docs/SKILL.md` for its blind spots (it cannot check
  numbers, counts, hot keys, behavioural prose, or DECISIONS prose).
- Any claim you have not measured in this session is marked `UNVERIFIED` in
  the text until you measure it.

## Code conventions

- Python (`gateway/`): managed by **uv** (`uv --directory gateway run …`),
  linted with **ruff**, tested with **pytest**. `pyproject.toml` allows
  `>=3.12`; uv resolves 3.13 here and the gateway image uses 3.13.
- Python (`tts/`): a single Docker service from `requirements.txt` on
  python:3.12-slim. No uv project, no local test suite; verify it with the
  `tts` compose profile and the app's speech path.
- Swift (`mac/`): SwiftPM, **zero third-party dependencies** (DECISIONS 0005 —
  Carbon hot keys, URLSession, AppKit + SwiftUI).
- Comments state **why**, not what. No restating the code in prose.
- No new dependency (Python or Swift) without stating the reason in the
  commit/PR text; the app's zero-dependency rule is a recorded decision.

## Prohibitions

- Never commit `.env`, `state/`, `models/`, `tts-cache/`, `build/`,
  `mac/.build/`, `.glint-evidence/` (all gitignored; `.env` holds the bearer
  token).
- Do not push to or merge shared branches from agent sessions; leave commits
  local unless the task says otherwise.
- Do not modify ad-hoc-signing behaviour in `scripts/bundle-app.sh` (it
  prefers the stable "Glint Dev" identity from docs/RUNBOOK.md) without saying
  why in the change description — signature changes silently revoke the
  Accessibility grant.
- Do not run `make clean` during a verification run, and never on the homelab:
  it deletes `build/`, `mac/.build/`, `gateway/.venv` and the caches. It keeps
  `state/current.env` and `state/previous.env` unless `CLEAN_STATE=1` is set —
  those two are the rollback state `make rollback` depends on.

## Rule → enforcement

| Rule | Enforced by |
|---|---|
| Docs claims match the tree | `make docs-check` (in `make check`, and CI) |
| Lint + gateway tests green | `make check` (lint, test) and CI |
| Docs updated with behaviour | docs-check for mechanical claims; human review for prose |
| AGENTS.md references stay true | docs-check (AGENTS.md is in its scan list) |
| CLAUDE.md stays a stub | docs-check (must import `@AGENTS.md`, at most 3 non-blank lines) |
| Config default URLs are addresses compose wires | docs-check config-default check; an unset `GLINT_TTS_BASE_URL` with `tts_mode=openai` refuses to start (`gateway/tests`) |
| Count claims in docs ("N event types", "N profiles") | docs-check count check; other counted sets are judgment calls |
| README stall threshold matches UITest.swift | docs-check threshold check |
| Rollback state survives `make clean` | the Makefile itself: `state/` removed only with `CLEAN_STATE=1`; no automated gate |
| Deploy runs the image it built | `deploy.sh`/`rollback.sh` post-up image-ID assertion (`scripts/deploy-lib.sh`) |
| Pin skips are printed, not silent | no automated gate — judgment call (the script header and its skip line state it) |
| Panel/UI behaviour intact | `make uitest` (a main-thread gap of 350 ms or more fails it) |
| App↔gateway path intact | `make selftest`; gateway contract also `make smoke` |
| Nothing gitignored is committed | git + reviewer; no automated gate |

## Skills to read before acting

- `.agents/skills/verify-glint/SKILL.md` — read before any `make
  uitest`/`selftest`/`smoke` run or feature drive: launch order, doctor
  preconditions, evidence layout, feature recipes in
  `.agents/skills/verify-glint/features/`.
- `.agents/skills/verify-docs/SKILL.md` — read before any docs edit or
  `docs-check` failure triage: when to run it, how to read FAIL lines, and the
  blind spots a green run does not cover.

These are plain Markdown; if your harness does not auto-load skills, open the
files directly. Their commands are `make` targets, so any harness can run them.
