# Documentation drift audit — 2026-11-30

Every claim below was checked against the tree at commit `0d6ba39` (branch
`t3/9c4538a5`). Verdicts: `true` (matches reality), `false` (contradicts
reality), `stale` (was true when written, is not now), `missing` (a claim with
no backing), `unverifiable` (cannot be checked in this environment).

| # | Location | Claim | Evidence | Verdict | Fix |
|---|---|---|---|---|---|
| 1 | README.md:13 | network diagram `tts :8880 (optional)` | compose.yaml:94-108 — the `tts` service runs uvicorn on port **8000** (`command: ... --port "8000"`, tts/Dockerfile:22,29) and uses `network_mode: host`, bound to `GLINT_TTS_BIND` (default `172.18.0.1`) | **stale** | README now reads `tts :8000 (optional)`. `gateway/app/config.py:39` still defaults to 8880 — product code, out of scope here (see gaps) |
| 2 | compose.yaml:26 | gateway env default `http://tts:8000/v1` | the `tts` container is on the **host** network, not the compose network, so the name `tts` never resolves for the gateway; the reachable address is the host bridge address it binds (assumed `172.18.0.1`; see gaps) | **false** | unchanged (deploy behavior, out of this branch's doc scope); recorded as a product gap below |
| 3 | .env.example:47 | `GLINT_TTS_IMAGE=ghcr.io/speaches-ai/speaches:latest-cpu` | compose.yaml:84-89 builds `./tts` and defaults the image to `glint/tts:dev`; docs/RUNBOOK.md:98-100 and tts/app.py:4-8 record *why* the prebuilt speaches-style image was rejected (espeak has no Mandarin, Chinese requests 500) | **stale** | value changed to `glint/tts:dev`, matching compose's local build; the comment explains why prebuilt images crash-loop |
| 4 | .env.example:43 | "Images (pinned by scripts/pin-images.sh)" | pin-images.sh pins `GLINT_LLAMA_IMAGE`, `GLINT_GATEWAY_IMAGE`, `GLINT_PROM_IMAGE` only — no TTS pin | **stale** | comment narrowed to the three remote images |
| 5 | README.md:5, README.md:36, docs/DECISIONS.md:55 | app is "~800 KB" | `make app` re-run in this worktree: binary `build/Glint.app/Contents/MacOS/Glint` = 954,208 B (932 KiB); bundle `du -sk build/Glint.app` = 944 KB | **stale** | README now says "~950 KB" (×2). DECISIONS.md history left as written; the drift is noted in an update note at the end of that file |
| 6 | README.md:24-25 | "Measured on an 8-core CPU box: first characters in about a second, a full sentence in 2–3 s" | no model server or GPU box in this environment; the numbers cannot be reproduced here. RUNBOOK.md:88 does define `glint_llm_first_token_seconds` with a 5 s p95 alert bound, which is consistent with the order of magnitude but is not the same measurement | **unverifiable** | reworded as a historical measurement on the original 8-core CPU box, not a guarantee; readers pointed at the metric |
| 7 | README.md:74 | uitest "fails … if the main thread stalls for more than 350 ms" | mac/Sources/Glint/Core/UITest.swift:215 — `check("no main-thread stall over 350 ms", heartbeat.maxGap < 0.35, ...)` | **true** | no change |
| 8 | README.md:88 | `models/`, `tts-cache/` "2–3 GB, reproducible with scripts/fetch-model.sh" | fetch-model.sh exists and downloads the GGUF; tts-cache is HF weights (~330 MB per RUNBOOK.md:105), not reproducible by fetch-model.sh but by first TTS use | **partly false** | README now attributes `models/` to `scripts/fetch-model.sh` and `tts-cache/` to first TTS use |
| 9 | README.md:117 | `make selftest` = "headless app→gateway check (`--selftest`)" | Makefile:73-74 runs `Glint --selftest` | **true** | no change |
| 10 | README.md:65 | "a 4B Q4 model runs a few tokens per second per core" without GPU | no CPU model server here to measure against; consistent with common llama.cpp CPU numbers but not reproduced | **unverifiable** | left as an order-of-magnitude statement with "expect", no numeric promise added |
| 11 | docs/RUNBOOK.md:105 | first request per language downloads ~330 MB into tts-cache | weight sizes depend on HF state at download time; no TTS run in this environment | **unverifiable** | left, phrased as "~" |
| 12 | docs/RUNBOOK.md:105-106 | "Warm synthesis is 1–2 s per sentence on CPU" | same as above | **unverifiable** | left |
| 13 | README.md:127 | "Glint wakes it on the first selection, so no fallback is needed" (Chromium AX tree) | matches commit 0d6ba39 "Wake Chromium's AX tree…"; implementation in mac/, out of audit scope | **true** (per changelog) | no change |
| 14 | README.md:62 | `curl -H "Authorization: Bearer $TOKEN" http://<homelab>:8787/readyz` | gateway has /readyz (RUNBOOK.md:134) and bearer auth per .env.example:11-13 | **true** | no change |

## Product gaps (not fixed here — deploy/product behavior is out of scope for this branch)

- `gateway/app/config.py:39` — `tts_base_url` default `http://tts:8880/v1` is
  wrong twice: port 8880 does not exist anywhere in the tree, and the `tts`
  service name does not resolve for a gateway container while tts runs on the
  host network. The reachable address is the bridge IP it binds.
- `compose.yaml:26` — same problem in the gateway env default
  `http://tts:8000/v1`: with `network_mode: host` on the tts service (line 94),
  the name `tts` never resolves from the compose network, and no script sets
  `GLINT_TTS_BASE_URL`, so this is live in every `--profile tts` start.
- `172.18.0.1` (`GLINT_TTS_BIND`, RUNBOOK.md:109) assumes the compose network's
  gateway address. Docker assigns user-defined subnets sequentially from
  172.17.0.0/16, so with other stacks present the glint network is 172.19+ and
  uvicorn binding 172.18.0.1 fails. A deploy-independent fix would derive the
  bridge address at startup instead of defaulting it.
- `scripts/pin-images.sh` cannot pin `GLINT_TTS_IMAGE` because the image is
  built locally, not pulled; rollback of a TTS image therefore depends on
  compose rebuilding from the checked-out `tts/` directory, not on an immutable
  digest. Worth a DECISIONS.md entry if it stays that way.
- `scripts/pin-images.sh:45` has the same structural problem for
  `GLINT_GATEWAY_IMAGE`: the gateway image is also built locally, so
  `docker manifest inspect glint/gateway:dev` cannot resolve and the pin is
  silently skipped by `|| true`. The script header's "rollback is only honest
  if the images are immutable" claim does not hold for two of the four images.
- (fixed in this audit) `docs/RUNBOOK.md` showed `make deploy --ref 2026-11`,
  which make rejects; the flag belongs to `./scripts/deploy.sh` (deploy.sh:20).
  Now documented correctly.

## Update — same day, second pass

The product gaps above were closed on branch t3/4dfa75a1 (commits
"Make the TTS address explicit…", "Keep the rollback state out of make
clean", "Give docs-check the drift classes the audit found"): no default
`GLINT_TTS_BASE_URL` remains anywhere — an unset address with
`GLINT_TTS_MODE=openai` fails at startup and names the knob; compose no
longer points the gateway at the unresolvable service name; `.env.example`
and docs/RUNBOOK.md tell the reader how to find the real bridge address
instead of assuming 172.18.0.1; `make clean` no longer deletes the rollback
state without CLEAN_STATE=1; and docs-check now asserts config-default URLs
against compose wiring, spelled-number count claims, and the README stall
threshold against UITest.swift.
