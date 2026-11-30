#!/usr/bin/env bash
# docs-check — assert mechanically checkable documentation claims.
#
# Read-only: it never writes a file. Idempotent: two runs in a row print the
# same thing. Exits 0 when every claim holds, 1 with actionable failures.
#
# What it checks (each failure names the file:line and the fix):
#   agent contract      AGENTS.md is canonical; CLAUDE.md is a tiny @-import stub
#   make targets        `make <x>` mentioned in docs exists in the Makefile
#   top-level layout    README's Layout block covers every non-ignored top-level directory
#   module paths        backticked paths (and file:line refs) exist in the tree
#   routes              documented GET/POST paths exist in gateway/app (or tts/)
#   ports               :NNNN in http URLs and the README diagram are compose ports
#   env vars            GLINT_* named in docs exist in compose/config/.env/scripts
#   wire contract       request fields and SSE event names appear in gateway source
#   error codes         codes quoted in docs/ARCHITECTURE.md appear in gateway source
#   config defaults     http literal defaults in config.py are compose-wired addresses
#   count claims        "N event types" / "N profiles" in docs match the tree
#   stall threshold     README's "more than N ms" matches UITest.swift's constant
#
# What it deliberately does not check: rationale, history, benchmarks, and
# DECISIONS.md prose (see .agents/skills/verify-docs/SKILL.md).
set -u
cd "$(dirname "$0")/.."

DOCS=(AGENTS.md README.md docs/ARCHITECTURE.md docs/RUNBOOK.md)
fail=0

say_fail() { # file:line, claim, fix
  printf 'FAIL %s: %s\n     fix: %s\n' "$1" "$2" "$3" >&2
  fail=1
}

# ── one canonical agent contract ────────────────────────────────────────────
# Every harness reads AGENTS.md; CLAUDE.md exists only for Claude Code's
# @-import. A second copy drifts, so the stub stays tiny and mechanical.
if [ ! -f AGENTS.md ]; then
  say_fail "AGENTS.md" "the canonical agent contract is missing" \
    "restore AGENTS.md; CLAUDE.md and every other harness read it"
fi
if ! grep -qx '@AGENTS.md' CLAUDE.md 2>/dev/null; then
  say_fail "CLAUDE.md" "CLAUDE.md does not import @AGENTS.md" \
    "make CLAUDE.md a stub whose last line is @AGENTS.md; put instructions in AGENTS.md"
fi
stub_lines=$(grep -cvE '^[[:space:]]*$' CLAUDE.md 2>/dev/null || true)
if [ -n "$stub_lines" ] && [ "$stub_lines" -gt 3 ]; then
  say_fail "CLAUDE.md" "CLAUDE.md carries its own instructions ($stub_lines non-blank lines)" \
    "keep CLAUDE.md to at most 3 non-blank lines (title, one sentence, @AGENTS.md); edit AGENTS.md instead"
fi
if [ ! -d .agents/skills ]; then
  say_fail ".agents/skills" "the canonical skills directory is missing" \
    "restore .agents/skills; Claude Code reaches it through the .claude/skills symlink"
fi
if [ ! -e .claude/skills ]; then
  say_fail ".claude/skills" "Claude Code's skills path is missing" \
    "add the compatibility symlink: ln -s ../.agents/skills .claude/skills"
fi

# ── make targets ────────────────────────────────────────────────────────────
makefile_targets=$(grep -oE '^[a-zA-Z_][a-zA-Z_-]*:' Makefile | tr -d ':' | tr '\n' ' ')
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  tgt=$(printf '%s' "$text" | grep -oE '\bmake [a-z_-]+' | head -1 | cut -d' ' -f2)
  [ -z "$tgt" ] && continue
  case " $makefile_targets " in *" $tgt "*) ;; *)
    say_fail "$file:$line" "\`make $tgt\` is not a Makefile target" \
      "the Makefile has no \`$tgt:\`; either add that target or fix $file to name an existing one (run: make help)"
    ;; esac
done < <(grep -nE 'make [a-z_-]+' "${DOCS[@]}")

# ── top-level layout ────────────────────────────────────────────────────────
layout_line=$(grep -n '^## Layout' README.md | cut -d: -f1)
if [ -n "$layout_line" ]; then
  layout_block=$(awk '/^## Layout/{f=1;next} f&&/^```/{c++;next} f&&c==1&&NF{print $1}' README.md)
  while IFS= read -r d; do
    d=${d%/}
    [ -z "$d" ] && continue
    [ -e "$d" ] || say_fail "README.md:$layout_line" \
      "Layout block lists \`$d\` but it does not exist" \
      "remove the line for \`$d\` from README's Layout block, or restore the directory"
  done <<<"$layout_block"
  layout_flat=$(printf '%s' "$layout_block" | tr '\n' ' ')
  for d in */; do
    d=${d%/}
    [ "$d" = ".git" ] && continue
    git check-ignore -q "$d" && continue
    case " $layout_flat " in *" $d/"*) ;; *)
      say_fail "README.md:$layout_line" \
        "top-level directory \`$d/\` is missing from the Layout block" \
        "add a \`$d/\` line to README's Layout block describing what it is"
      ;; esac
  done
fi

# ── backticked paths ────────────────────────────────────────────────────────
# A backticked token counts as a path claim when it has a "/" plus a known
# extension, or is a gateway module name, or a Mac module like Core/Speech.
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; tok=${rest#*:}
  tok=$(printf '%s' "$tok" | sed -e 's/^`//' -e 's/`$//' -e 's/:[0-9]*$//' -e 's/[.,)]*$//')
  case "$tok" in
    '~'*|'http'*|'<'*|'/'*|'$'*|'{'*|'-'*|'POST '*|'GET '*|*' '*|'text/event-stream') continue ;;
  esac
  case "$tok" in ./.models|./models|./tts-cache) continue ;; esac
  path=""
  case "$tok" in
    Core/*|Selection/*|UI/*) path="mac/Sources/Glint/$tok.swift" ;;
    *.py)
      case "$tok" in
        core/*|api/*|providers/*) path="gateway/app/$tok" ;;
        */*) path="$tok" ;;
        *) path="gateway/app/$tok" ;;
      esac ;;
    core/*|api/*|providers/*) path="gateway/app/$tok.py" ;;
    */*) path="$tok" ;;
  esac
  [ -z "$path" ] && continue
  case "$tok" in *'/*') continue ;; esac
  # Runtime dirs (gitignored, absent in a fresh worktree or CI) and git refs
  # are not tree paths; skipping them keeps docs-check usable from any checkout.
  case "$path" in state/*|build/*|models/|tts-cache/|.glint-evidence/*|origin/*) continue ;; esac
  d=${path%/}
  case "$d" in models|tts-cache|state|build|.venv|mac/.build|gateway/.venv|.glint-evidence) continue ;; esac
  [ -e "$path" ] || [ -d "$d" ] || \
    say_fail "$file:$line" "\`$tok\` points at a path that does not exist" \
      "no file or directory \`$path\` in the tree; fix $file to name the real path, or create the file if the doc is ahead of the code"
done < <(grep -noE '`[^`]+`' "${DOCS[@]}" docs/DECISIONS.md)

# bare *.sh mentions in DECISIONS.md resolve to scripts/
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  tok=$(printf '%s' "$text" | grep -oE '[a-z_-]+\.sh' | head -1)
  [ -z "$tok" ] && continue
  case "$tok" in */*) continue ;; esac
  [ -e "scripts/$tok" ] || \
    say_fail "$file:$line" "\`$tok\` is not in scripts/" \
      "scripts/$tok does not exist; fix $file to name the real script name"
done < <(grep -nE '[a-z_-]+\.sh' docs/DECISIONS.md)

# markdown link targets
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  target=$(printf '%s' "$text" | sed -E 's/.*\]\(([^)#]+)\).*/\1/')
  case "$target" in http*|'#'*|'') continue ;; esac
  [ -e "$target" ] || \
    say_fail "$file:$line" "link target \`$target\` does not exist" \
      "fix $file to link the real path"
done < <(grep -nE '\]\([^)]+\)' "${DOCS[@]}")

# ── routes ──────────────────────────────────────────────────────────────────
routes=$(find gateway/app -name '*.py' | while IFS= read -r f; do
  prefix=$(grep -o 'APIRouter([^)]*)' "$f" | grep -o 'prefix="[^"]*"' | head -1 | sed -E 's/prefix="([^"]*)"/\1/')
  grep -nE '@(app|router)\.(get|post)\("' "$f" | while IFS= read -r decl; do
    ln=${decl%%:*}; rest=${decl#*:}
    method=$(printf '%s' "$rest" | sed -E 's/.*(get|post)\("([^"]*)".*/\1/')
    rpath=$(printf '%s' "$rest" | sed -E 's/.*(get|post)\("([^"]*)".*/\2/')
    printf '%s %s%s %s:%s\n' "$(printf '%s' "$method" | tr '[:lower:]' '[:upper:]')" "$prefix" "$rpath" "$f" "$ln"
  done
done)
# the TTS server's own route, kept by string match (see skill: blind spots)
if grep -q 'audio/speech' tts/app.py; then
  routes="$routes
POST /v1/audio/speech tts/app.py"
fi

check_route() { # file line method path
  case "
$routes " in *"
$3 $4 "*) ;;
  *)
    say_fail "$1:$2" "\`$3 $4\` is not a served route" \
      "routes served:$(printf '%s' "$routes" | awk '{printf " %s %s", $1, $2}'). Fix $1 to name a real route, or add the route in gateway/app if the doc is ahead of the code"
    ;; esac
}

# wire-contract style lines at line start: `GET  /healthz  …`
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  method=$(printf '%s' "$text" | grep -oE '^(GET|POST)')
  rpath=$(printf '%s' "$text" | grep -oE '(GET|POST) +/[^ {]*' | head -1 | awk '{print $2}')
  [ -n "$method" ] && [ -n "$rpath" ] && check_route "$file" "$line" "$method" "$rpath"
done < <(grep -nE '^[[:space:]]*(GET|POST)[[:space:]]+/' "${DOCS[@]}")

# inline `POST /v1/...` mentions (not DECISIONS.md: it cites upstream protocols)
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  method=$(printf '%s' "$text" | grep -oE '\b(GET|POST) /' | head -1 | awk '{print $1}')
  rpath=$(printf '%s' "$text" | grep -oE '\b(GET|POST) /[A-Za-z0-9_/]+' | head -1 | awk '{print $2}')
  [ -n "$method" ] && [ -n "$rpath" ] && check_route "$file" "$line" "$method" "$rpath"
done < <(grep -nE '\b(GET|POST) /[A-Za-z0-9_]+' "${DOCS[@]}")

# curl examples: default GET, -X POST / -d when stated
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  case "$text" in *curl*) ;; *) continue ;; esac
  url=$(printf '%s' "$text" | grep -oE 'https?://[^ "`]+')
  [ -n "$url" ] || continue
  rpath=$(printf '%s' "$url" | sed -E 's|https?://[^/]+||')
  [ -n "$rpath" ] || continue
  case "$text" in *'-X POST'*|*' -d '*|*--data*) method=POST ;; *) method=GET ;; esac
  check_route "$file" "$line" "$method" "$rpath"
done < <(grep -n 'curl' "${DOCS[@]}")

# ── ports ───────────────────────────────────────────────────────────────────
# Only lines with http:// or the README diagram box: elsewhere a :NNNN may be
# a uid:gid or an RSA key size, which is not a port claim.
compose_ports=$(
  {
    grep -oE '[0-9]{4}:[0-9]{4}' compose.yaml | cut -d: -f1,2 | cut -d: -f2
    grep -A1 -- '--port' compose.yaml | grep -oE '"[0-9]{4}"' | tr -d '"'
    grep -oE ':[0-9]{4}/' compose.yaml | tr -d ':/'
  } | sort -u)
while IFS= read -r port; do
  [ -z "$port" ] && continue
  case "
$compose_ports" in *"
$port"*) ;;
  *)
    loc=$(grep -nE "(^|[^0-9]):$port([^0-9]|\$)" "${DOCS[@]}" | grep -E 'https?://|─|│' | head -1)
    file=${loc%%:*}; rest=${loc#*:}; line=${rest%%:*}
    say_fail "$file:$line" "port $port is named in docs but is not a port in compose.yaml" \
      "compose.yaml serves on: $(printf '%s' "$compose_ports" | tr '\n' ' '). Fix $file to use the real port for that service"
    ;;
  esac
done <<<"$(grep -hE '(https?://|─|│)' "${DOCS[@]}" | grep -oE '[^0-9]:[0-9]{4}' | cut -d: -f2 | sort -u)"

# ── env vars ────────────────────────────────────────────────────────────────
env_known=$(
  {
    grep -rhoE 'GLINT_[A-Za-z0-9_]+' compose.yaml compose.gpu.yaml scripts Makefile 2>/dev/null
    grep -E '^[[:space:]]+[a-z_0-9]+:' gateway/app/config.py | awk '{gsub(":", "", $1); print "GLINT_" toupper($1)}'
  } | sort -u)
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}
  while IFS= read -r var; do
    [ -z "$var" ] && continue
    case "
$env_known" in *"
$var"*) ;;
    *)
      say_fail "$file:$line" "\`$var\` is not a known env var" \
        "no GLINT_ knob named $var exists in gateway/app/config.py, compose.yaml, .env.example or scripts/. Fix $file to name the real variable (or add the knob in code if the doc is ahead)"
      ;;
    esac
  done < <(printf '%s' "$ref" | grep -oE 'GLINT_[A-Za-z0-9_]+')
done < <(grep -nE 'GLINT_[A-Za-z0-9_]+' "${DOCS[@]}" docs/DECISIONS.md)

# ── wire contract: request fields and SSE events ────────────────────────────
schemas=$(cat gateway/app/core/schemas.py)
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  fields=$(printf '%s' "$text" | grep -oE '\{[^}]*\}' | tr -d '{}' | tr ',' '\n' | tr -d ' ')
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    case "$schemas" in *"$f"*) ;;
    *)
      say_fail "$file:$line" "wire field \`$f\` is not in gateway/app/core/schemas.py" \
        "the request model does not have \`$f\`. Fix $file's wire contract to match schemas.py, or add the field there first"
      ;;
    esac
  done <<<"$fields"
done < <(grep -nE 'POST /v1/[a-z]+[[:space:]]*\{' docs/ARCHITECTURE.md)

while IFS= read -r evt; do
  [ -z "$evt" ] && continue
  grep -q "\"type\": \"$evt\"" gateway/app/core/streaming.py || \
    say_fail "docs/ARCHITECTURE.md" "SSE event \`$evt\` is not emitted by gateway/app/core/streaming.py" \
      "streaming.py emits: $(grep -oE '"type": "[a-z]+"' gateway/app/core/streaming.py | tr '\n' ' '). Fix ARCHITECTURE.md's event list to match"
done < <(grep -oE '"type":"[a-z]+"' docs/ARCHITECTURE.md | sed -E 's/.*:"([a-z]+)"/\1/' | sort -u)

# ── error codes and identifiers quoted in ARCHITECTURE.md ───────────────────
gw_src=$(cat gateway/app/*.py gateway/app/*/*.py)
check_ident() { # token
  case "$gw_src" in *"$1"*) ;;
  *)
    say_fail "docs/ARCHITECTURE.md" "code \`$1\` quoted in ARCHITECTURE.md does not appear in gateway source" \
      "fix ARCHITECTURE.md to name the real error code or identifier used in gateway/app"
    ;;
  esac
}
while IFS= read -r tok; do
  [ -n "$tok" ] && check_ident "$tok"
done < <(grep -oE '"code":"[a-z_]+"' docs/ARCHITECTURE.md | sed -E 's/.*:"([a-z_]+)"/\1/' | sort -u)
while IFS= read -r tok; do
  [ -n "$tok" ] && check_ident "$tok"
done < <(grep -oE '`[a-z][a-z0-9_]+`' docs/ARCHITECTURE.md | tr -d '`' | sort -u)

# ── metrics and other glint_* identifiers named in docs ─────────────────────
gw_src_all=$(cat gateway/app/*.py gateway/app/*/*.py)
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}
  while IFS= read -r met; do
    [ -z "$met" ] && continue
    case "$gw_src_all" in *"$met"*) ;;
    *)
      say_fail "$file:$line" "\`$met\` is not a gateway metric or identifier" \
        "gateway/app defines no $met (metrics live in gateway/app/metrics.py). Fix $file to name the real metric name"
      ;;
    esac
  done < <(printf '%s' "$ref" | grep -oE 'glint_[a-z_]+')
done < <(grep -nE 'glint_[a-z_]+' "${DOCS[@]}")

# ── compose profiles named in docs ──────────────────────────────────────────
compose_profiles=$(grep -oE 'profiles: \["[a-z]+"\]' compose.yaml compose.gpu.yaml | grep -oE '\["[a-z]+"\]' | tr -d '[]"')
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  while IFS= read -r prof; do
    [ -z "$prof" ] && continue
    case "
$compose_profiles" in *"
$prof"*) ;;
    *)
      say_fail "$file:$line" "compose profile \`$prof\` does not exist" \
        "compose.yaml defines profiles: $(printf '%s' "$compose_profiles" | tr '\n' ' '). Fix $file to name a real profile"
      ;;
    esac
  done < <(printf '%s' "$text" | grep -oE '\-\-profile [a-z]+' | cut -d' ' -f2)
done < <(grep -nE '\-\-profile [a-z]+' "${DOCS[@]}")

# ── script flags named in docs ──────────────────────────────────────────────
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  mention=$(printf '%s' "$text" | grep -oE 'scripts/[a-z-]+\.sh --[a-z-]+' | head -1)
  [ -z "$mention" ] && continue
  script=${mention%% *}; flag=${mention#* }
  grep -q -- "$flag" "$script" || \
    say_fail "$file:$line" "\`$flag\` is not an option of $script" \
      "$script has no $flag (read its usage header). Fix $file to name a real flag, or add the flag to the script first"
done < <(grep -nE 'scripts/[a-z-]+\.sh --[a-z-]+' "${DOCS[@]}")

# ── every knob in .env.example must be consumable somewhere ─────────────────
while IFS= read -r var; do
  [ -z "$var" ] && continue
  case "
$env_known" in *"
$var"*) ;;
  *)
    say_fail ".env.example" "\`$var\` is declared in .env.example but nothing reads it" \
      "no GLINT_ knob named $var exists in gateway/app/config.py, compose.yaml, compose.gpu.yaml or scripts/. Remove it from .env.example or wire it in code"
    ;;
  esac
done < <(grep -hoE 'GLINT_[A-Za-z0-9_]+' .env.example | sort -u)

# ── config.py default URLs must be wired in compose ─────────────────────────
# A made-up default (the original http://tts:8880/v1) pointed every non-Docker
# start at an address nothing serves. Each quoted http default in config.py
# must appear verbatim (host, port and path, trailing slash ignored) in a
# compose file's non-comment lines, or have no default at all.
compose_url_list=$(grep -hE '^[^#]*http://' compose.yaml compose.gpu.yaml \
  | grep -oE 'http://[A-Za-z0-9_.:-]+(/[^"[:space:]]*)?' | sed 's:/*$::' | sort -u)
while IFS= read -r ref; do
  line=${ref%%:*}; text=${ref#*:}
  url=$(printf '%s' "$text" | grep -oiE '"http://[A-Za-z0-9_.:-]+(/[^"]*)?' | head -1 | tr -d '"')
  [ -z "$url" ] && continue
  norm=$(printf '%s' "$url" | sed 's:/*$::')
  wired=0
  while IFS= read -r u; do
    [ "$u" = "$norm" ] && wired=1
  done <<<"$compose_url_list"
  [ "$wired" = "1" ] || \
    say_fail "gateway/app/config.py:$line" "default \`$url\` is not an address compose wires" \
      "compose wires: $(printf '%s' "$compose_url_list" | tr '\n' ' '). Fix gateway/app/config.py line $line to a compose-wired address, or drop the default so an unset knob fails at startup instead"
done < <(grep -nE '"http://[A-Za-z0-9_.:-]+' gateway/app/config.py)

# ── count claims: spelled numbers before sets the tree counts ───────────────
# "three event types" drifted once; names are checked elsewhere, counts were
# not. Checked sets: SSE event types (streaming.py) and compose profiles.
# Matching is case-insensitive and covers singular/plural and "types of
# events" phrasings; DECISIONS.md and dated audits are historical and skipped.
event_type_count=$(grep -oE '"type": "[a-z]+"' gateway/app/core/streaming.py | sort -u | wc -l | tr -d ' ')
profile_count=$(grep -hoE 'profiles: \["[a-z]+"\]' compose.yaml compose.gpu.yaml | sort -u | wc -l | tr -d ' ')
num_to_int() { case "$1" in one) echo 1 ;; two) echo 2 ;; three) echo 3 ;; four) echo 4 ;; five) echo 5 ;; six) echo 6 ;; seven) echo 7 ;; eight) echo 8 ;; nine) echo 9 ;; ten) echo 10 ;; 1[0-9] | [1-9]) echo "$1" ;; esac; }
count_docs=("${DOCS[@]}")
for f in docs/*.md; do
  [ "$f" = "docs/DECISIONS.md" ] && continue
  case " ${DOCS[*]} " in *" $f "*) continue ;; esac
  count_docs+=("$f")
done
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  while IFS= read -r phrase; do
    lower=$(printf '%s' "$phrase" | tr '[:upper:]' '[:lower:]')
    num=$(printf '%s' "$lower" | awk '{print $1}')
    want=$(num_to_int "$num")
    [ -z "$want" ] && continue
    case "$lower" in
      *event*) count=$event_type_count; src="gateway/app/core/streaming.py emits" ;;
      *profile*) count=$profile_count; src="compose.yaml defines" ;;
      *) continue ;;
    esac
    [ "$want" = "$count" ] || \
      say_fail "$file:$line" "\`$phrase\` claims $want, but $src $count" \
        "fix $file line $line to the real count ($count), or add the missing item in the source first"
  done <<<"$(printf '%s' "$text" | grep -oiE '(one|two|three|four|five|six|seven|eight|nine|ten|1[0-9]|[1-9]) (event types?|types? of events|profiles?)')"
done < <(grep -niE '(one|two|three|four|five|six|seven|eight|nine|ten|1[0-9]|[1-9]) (event types?|types? of events|profiles?)' "${count_docs[@]}")

# ── docs' stall threshold must match UITest.swift ───────────────────────────
# Any doc line about a stall quoting an N ms limit mirrors the 0.35 constant
# in mac/Sources/Glint/Core/UITest.swift; either side changing must fail.
while IFS= read -r ref; do
  file=${ref%%:*}; rest=${ref#*:}; line=${rest%%:*}; text=${rest#*:}
  while IFS= read -r ms; do
    [ -z "$ms" ] && continue
    secs=$(awk "BEGIN{printf \"%.2g\", $ms/1000}")
    # Anchored to the real assertion, not any 0.35 in the file (UITest.swift
    # also holds unrelated 0.4 constants that would swallow a bare match).
    grep -qE "maxGap < ${secs}([^0-9]|$)" mac/Sources/Glint/Core/UITest.swift || \
      say_fail "$file:$line" "this line claims a $ms ms stall threshold, but UITest.swift's heartbeat.maxGap has no $secs" \
        "fix $file line $line to match mac/Sources/Glint/Core/UITest.swift (heartbeat.maxGap), or change the constant and the docs together"
  done < <(printf '%s' "$text" | grep -oiE '[0-9]+[[:space:]]*ms' | grep -oE '[0-9]+')
done < <(grep -niE 'stall' "${count_docs[@]}" | grep -iE '[0-9]+[[:space:]]*ms')

# ── verdict ─────────────────────────────────────────────────────────────────
if [ "$fail" -eq 0 ]; then
  echo "docs-check: PASS — docs match the tree on make targets, layout, paths, routes, ports, env vars, wire contract and error codes. Nothing was modified."
  exit 0
fi
echo "docs-check: FAIL — fix the lines above, then re-run. Nothing was modified." >&2
exit 1
