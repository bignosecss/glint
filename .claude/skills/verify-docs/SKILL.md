---
name: verify-docs
description: Run `make docs-check` and act on its failures when touching README, docs/, .env.example, Makefile targets, gateway routes or compose.yaml — the script asserts mechanically checkable doc claims against the tree and names the file and fix for every failure.
---

# Verify docs

Documentation drifts from the tree every time a port, path, make target or
route changes without the docs moving with it. `make docs-check` catches the
mechanical half of that; this skill tells you when to run it and what it cannot
see, so you do not mistake a green run for audited docs.

## When to run it

Run `make docs-check` before you finish any change that touches one of:

- `README.md` or anything under `docs/` (except DECISIONS.md prose — see blind spots)
- `Makefile` (target added, renamed or removed)
- `gateway/app/` routes or request models (`api/`, `core/schemas.py`, `core/streaming.py`)
- `compose.yaml` or `compose.gpu.yaml` (ports, env vars)
- `gateway/app/config.py` env knobs
- a script in `scripts/` that a doc names

Always run it as `make docs-check`, never `bash scripts/docs-check.sh` — the
make target is the documented entry point and keeps one way to invoke it.
It is read-only and idempotent; running it twice costs nothing and must print
the same thing. It never edits files, so "fix the docs" is still your job.

## How to read the output

- `docs-check: PASS …` — every mechanical claim holds. Done with this check;
  the blind spots below are still yours.
- `FAIL <file>:<line>: <claim>` followed by `fix: …` — the fix line names the
  file to change and what it should say. Fix the doc, not the check. If the
  doc is right and the code drifted, fix the code first, then re-run.
- A failure in `README.md`'s Layout block means the Layout fence and the
  actual non-ignored top-level directories disagree in either direction.
- The route checks print the list of served routes; pick from it instead of
  guessing a path.
- Exit code: 0 on PASS, 1 on any FAIL. Loop: fix → re-run → until PASS.

## What it checks

make targets named in docs exist in the Makefile; README's Layout block and
the non-ignored top-level directories agree both ways; backticked repo paths (including
`file.py:123` refs and `Core/Speech`-style Mac modules) exist; markdown link
and image targets exist; documented GET/POST paths and curl examples are
served routes; `:NNNN` in http URLs and the README diagram are compose ports;
compose profiles (`--profile x`) and script flags (`scripts/x.sh --flag`)
named in docs exist; every `GLINT_*` named in docs is a real knob and every
knob declared in `.env.example` is read by config, compose or a script;
`glint_*` metric names appear in gateway source; the wire contract's request
fields and SSE event names appear in gateway source; error codes quoted in
docs/ARCHITECTURE.md appear in gateway source.

## Known blind spots

- **Why, trade-offs, history.** DECISIONS.md prose is excluded by design: it
  cites upstream protocols (`POST /v1/chat/completions`) and historical
  measurements that were true when written. A green run says nothing about
  DECISIONS.md. Update entries there by hand, and add a dated update note
  instead of rewriting old records (see the 2026-11-30 note at its end).
- **Numbers you cannot reproduce without building.** The ~950 KB app size,
  2–3 GB model weights, "2–3 s per sentence" latency claims: the script
  checks none of these. If your change moves one, re-measure or reword —
  that is a human/agent judgment, not a script assertion.
- **config.py vs compose.yaml.** The script does not cross-check
  `gateway/app/config.py` defaults against compose.yaml; the known
  `tts_base_url: 8880` mismatch is a product gap tracked in
  docs/audit/doc-drift.md, and fixing it is out of scope for docs.
- **Port claims only where they look like ports.** `:NNNN` is only checked on
  lines with `http://` or in the README diagram. A stale port written as bare
  prose ("runs on 8880") passes. Write ports in http URLs or the diagram.
- **Env var names, not values.** `GLINT_TTS_BIND=172.18.0.1` is checked as a
  known knob, never as a correct value.
- **`/explain` and `/tts` in the README diagram** are not matched by the
  bare-path patterns (only `/v1/…` and the health routes are). Renaming those
  actions needs a human eye.
- **The TTS route is matched by string, not by decorator.** `POST
  /v1/audio/speech` counts as served whenever `tts/app.py` contains
  "audio/speech"; a restructure of tts/ that keeps the string passes.
- **Wire fields are presence-checked.** A field that exists in
  schemas.py but with changed semantics or type still passes.
- **Behavioral prose is unchecked.** Hot keys, panel labels (翻译 / 解释 /
  朗读 / 修正), "stalls for more than 350 ms", clipboard-restore promises,
  ATS/Info.plist keys: none are verified. Human review.
- **Counts and cardinalities.** "three event types", "two audio paths",
  "four images": the script checks names, never counts. A wrong count
  passes even when every named item is real.
- **Adversarial mutation testing is incomplete.** A read-only reviewer (Auditor
  A, fresh context, judged from this skill alone) agreed with the script's
  real coverage on all 15 probe claims. The reverse auditor (Auditor B), who
  was to mutate doc facts in a throwaway copy to hunt false greens, was
  stopped before producing results — the blind-spot list above has not been
  validated adversarially. Treat new drift classes found in practice as
  additions to this script, not as proof of completeness.
