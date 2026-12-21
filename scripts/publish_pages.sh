#!/bin/bash
#
# Render the landing page and every release's package page, and upload them
# to the object store.
#
#   scripts/publish_pages.sh [--dry-run]
#
# Host-side orchestration. rclone runs in the `publish` service, configured
# from .env as for scripts/publish.sh:
#
#   1. list the releases that the init script in deploy/20-webr.yaml copies
#      (its `sh copy_version.sh <release>` lines) and that are under
#      RCLONE_REMOTE, and the one R version directory under each release's
#      bin/emscripten/contrib/
#   2. render site/index.html with that list, and site/release.html for each
#      release, into ${OUT_DIR:-./out}/pages/
#   3. upload each page with `rclone copyto`
#
# Nothing is uploaded unless every step before it succeeds, and nothing on
# the remote is deleted.
#
#   --dry-run  render, then rclone --dry-run. Shows what would change
#
# DEPLOY_TEMPLATE names another file to read the init script from, such as
# the patch of a site overlay that replaces it.
#
# The server copies each release's page at its next start, and serves the
# landing page once it is copied onto its volume; see docs/operations.md.

set -euo pipefail

DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

# Compose refuses to read compose.yaml without it, although no page uses it.
: "${BIOC_VERSION:?BIOC_VERSION is not set. Copy .env.example to .env}"
: "${RCLONE_REMOTE:?RCLONE_REMOTE is not set, e.g. js2:/webr}"
: "${RCLONE_CONFIG_DIR:?RCLONE_CONFIG_DIR is not set - absolute path to the directory holding rclone.conf}"

case "$RCLONE_CONFIG_DIR" in
  /*) ;;
  *) echo "RCLONE_CONFIG_DIR must be an absolute path (Compose does not expand ~)" >&2; exit 2 ;;
esac

DEPLOY_TEMPLATE="${DEPLOY_TEMPLATE:-deploy/20-webr.yaml}"

for f in site/index.html site/release.html "$DEPLOY_TEMPLATE"; do
  if [ ! -s "$f" ]; then
    echo "error: $f not found" >&2
    exit 1
  fi
done

REMOTE="${RCLONE_REMOTE%/}"
PAGES_DIR="${OUT_DIR:-./out}/pages"
mkdir -p "$PAGES_DIR"
PAGES_DIR="$(cd "$PAGES_DIR" && pwd)"

# Runs a service of compose.yaml without a TTY, so its output can be parsed.
compose_run() {
  docker compose --profile publish run --rm -T "$@"
}

# Directory names under a remote path, one per line, without the slash.
list_dirs() {
  compose_run publish lsf --dirs-only "$1" | tr -d '\r' | sed 's#/$##'
}

# ---------------------------------------------------------------- list
# The server copies only these releases at pod start, so the pages list no
# other release in object storage.
SERVED=$(sed -nE 's/^[[:space:]]*sh copy_version\.sh (3\.[0-9]+)[[:space:]]*$/\1/p' "$DEPLOY_TEMPLATE")
if [ -z "$SERVED" ]; then
  echo "error: no 'sh copy_version.sh <release>' lines in ${DEPLOY_TEMPLATE}" >&2
  exit 1
fi

echo "Listing releases in ${REMOTE}"
TOP_DIRS=$(list_dirs "${REMOTE}/")
RELEASES=$(printf '%s\n' "$TOP_DIRS" | grep -E '^3\.[0-9]+$' \
  | grep -Fx -f <(printf '%s\n' "$SERVED") | sort -t. -k1,1n -k2,2n || true)
for rel in $SERVED; do
  if ! printf '%s\n' "$RELEASES" | grep -qFx "$rel"; then
    echo "  ${rel} is in ${DEPLOY_TEMPLATE} but not under ${REMOTE}; not listed"
  fi
done
if [ -z "$RELEASES" ]; then
  echo "error: no release in ${DEPLOY_TEMPLATE} has a directory under ${REMOTE}" >&2
  exit 1
fi

JSON=""
PAIRS=""
for rel in $RELEASES; do
  R_DIRS=$(list_dirs "${REMOTE}/${rel}/bin/emscripten/contrib/")
  if [ "$(printf '%s\n' "$R_DIRS" | grep -c .)" -ne 1 ]; then
    echo "error: ${REMOTE}/${rel}/bin/emscripten/contrib/ should hold one R version directory, found:" >&2
    printf '%s\n' "${R_DIRS:-(none)}" | sed 's/^/  /' >&2
    exit 1
  fi
  # Substituted into HTML and JSON unescaped, so only version numbers pass.
  if [[ ! "$R_DIRS" =~ ^[0-9]+\.[0-9]+$ ]]; then
    echo "error: ${REMOTE}/${rel}/bin/emscripten/contrib/${R_DIRS}/ is not named after an R version" >&2
    exit 1
  fi
  echo "  ${rel}  R ${R_DIRS}"
  JSON="${JSON:+${JSON},}{\"release\":\"${rel}\",\"r\":\"${R_DIRS}\"}"
  PAIRS="${PAIRS} ${rel}:${R_DIRS}"
done
JSON="[${JSON}]"

# ---------------------------------------------------------------- render
echo ""
echo "Rendering into ${PAGES_DIR}"

MARKER='<script type="application/json" id="releases-data">'
if [ "$(grep -cF "$MARKER" site/index.html)" -ne 1 ]; then
  echo "error: site/index.html must have exactly one line containing ${MARKER}" >&2
  exit 1
fi
awk -v marker="$MARKER" -v json="$JSON" '
  index($0, marker) { print marker json "</script>"; next }
  { print }
' site/index.html > "${PAGES_DIR}/index.html"
if ! grep -qF "${MARKER}${JSON}</script>" "${PAGES_DIR}/index.html"; then
  echo "error: the releases list was not written into ${PAGES_DIR}/index.html" >&2
  exit 1
fi
echo "  index.html"

for pair in $PAIRS; do
  rel=${pair%:*}
  r=${pair#*:}
  mkdir -p "${PAGES_DIR}/${rel}"
  sed -e "s/@BIOC_VERSION@/${rel}/g" \
      -e "s/@R_VERSION@/${r}/g" \
      site/release.html > "${PAGES_DIR}/${rel}/index.html"
  if grep -q '@[A-Z_][A-Z_]*@' "${PAGES_DIR}/${rel}/index.html"; then
    echo "error: ${PAGES_DIR}/${rel}/index.html still contains a placeholder" >&2
    exit 1
  fi
  echo "  ${rel}/index.html"
done

# ---------------------------------------------------------------- upload
echo ""
echo "Uploading to ${REMOTE}"

RCLONE_ARGS=(copyto --verbose --checksum)
if [ "$DRY_RUN" -eq 1 ]; then
  echo "(--dry-run: no remote changes)"
  RCLONE_ARGS+=(--dry-run)
fi

upload() {
  compose_run -v "${PAGES_DIR}:/pages:ro" publish "${RCLONE_ARGS[@]}" "/pages/$1" "${REMOTE}/$1"
}

for pair in $PAIRS; do
  upload "${pair%:*}/index.html"
done
upload index.html

echo ""
echo "Done. To serve the pages before the next restart, see"
echo "\"Updating the pages\" in docs/operations.md."
