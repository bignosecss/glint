#!/usr/bin/env bash
# deploy-docs.sh — stage the static docs site and publish it to seoul-derp.
#
# The site is the landing page plus the interactive architecture page, staged
# the same way the retired GitHub Pages workflow staged it: landing/ (minus its
# README) with docs/architecture/index.html as /architecture.html. The staged
# directory is streamed as a tar archive over SSH (the server has no rsync),
# extracted beside the live root, then swapped into /var/www/glint atomically.
# Nginx (glint.bignose.xyz) serves that directory; TLS is acme.sh's job on the
# server. After the swap the public URLs are fetched and compared byte-for-byte
# with the staged files.
#
# Usage: scripts/deploy-docs.sh [--dry-run]
#   --dry-run  stage and list the files, do not touch the server
# Env: GLINT_DOCS_HOST (default seoul-derp), GLINT_DOCS_ROOT (/var/www/glint),
#      GLINT_DOCS_DOMAIN (glint.bignose.xyz)
set -euo pipefail
cd "$(dirname "$0")/.."

HOST=${GLINT_DOCS_HOST:-seoul-derp}
REMOTE_ROOT=${GLINT_DOCS_ROOT:-/var/www/glint}
DOMAIN=${GLINT_DOCS_DOMAIN:-glint.bignose.xyz}
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) awk 'NR>1 && /^set -euo/{exit} NR>1 {sub(/^# ?/, ""); print}' "$0"; exit 0 ;;
    *) echo "deploy-docs: unknown argument: $arg (try --help)" >&2; exit 2 ;;
  esac
done

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

cp -R landing/. "$stage/"
rm -f "$stage/README.md"
find "$stage" -name '.DS_Store' -delete
cp docs/architecture/index.html "$stage/architecture.html"

# Every local href/src in the landing page must have made it into the stage.
missing=0
while IFS= read -r ref; do
  [ -e "$stage/$ref" ] || { echo "deploy-docs: index.html references missing $ref" >&2; missing=1; }
done < <(grep -oE '(href|src)="[^"]+"' "$stage/index.html" \
  | sed -E 's/^[a-z]+="//; s/"$//' | sort -u \
  | grep -vE '^(https?:|#|data:|$)' || true)
[ "$missing" = 0 ] || exit 1
for f in index.html architecture.html; do
  [ -s "$stage/$f" ] || { echo "deploy-docs: staged site is missing $f" >&2; exit 1; }
done

count=$(find "$stage" -type f | wc -l | tr -d ' ')
if [ "$DRY_RUN" = 1 ]; then
  echo "deploy-docs: dry run — $count files staged, nothing uploaded"
  (cd "$stage" && find . -type f | sed 's|^\./||' | sort)
  exit 0
fi

# Extract into a sibling directory, fix ownership to match /var/www/bdesign
# (admin:admin, world-readable files, no executable bits), then swap. The old
# root is only removed after the new one is in place.
remote_cmd="set -euo pipefail
rm -rf '$REMOTE_ROOT.staging' '$REMOTE_ROOT.old'
mkdir -p '$REMOTE_ROOT.staging'
tar -xzf - -C '$REMOTE_ROOT.staging'
chown -R admin:admin '$REMOTE_ROOT.staging'
find '$REMOTE_ROOT.staging' -type d -exec chmod 755 {} +
find '$REMOTE_ROOT.staging' -type f -exec chmod 644 {} +
if [ -d '$REMOTE_ROOT' ]; then mv '$REMOTE_ROOT' '$REMOTE_ROOT.old'; fi
mv '$REMOTE_ROOT.staging' '$REMOTE_ROOT'
rm -rf '$REMOTE_ROOT.old'"
# --no-xattrs / COPYFILE_DISABLE keep macOS bsdtar from adding AppleDouble and
# xattr headers the server's GNU tar warns about.
COPYFILE_DISABLE=1 tar --no-xattrs -C "$stage" -czf - . | ssh -o BatchMode=yes "$HOST" "$remote_cmd"

echo "deploy-docs: published $count files to $REMOTE_ROOT on $HOST"

# The live site must be the bytes just staged, not a cached or stale copy.
for pair in "index.html:/" "architecture.html:/architecture.html"; do
  file=${pair%%:*}; path=${pair#*:}
  curl -fsS --max-time 15 "https://$DOMAIN$path" -o "$stage/.live-$file"
  cmp -s "$stage/$file" "$stage/.live-$file" || {
    echo "deploy-docs: https://$DOMAIN$path does not match the staged $file" >&2
    exit 1
  }
done
curl -fsS --max-time 15 -o /dev/null "https://$DOMAIN/assets/hero.jpg"
echo "deploy-docs: verified https://$DOMAIN/ and /architecture.html match the staged files"
