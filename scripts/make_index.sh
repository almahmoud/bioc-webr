#!/bin/bash
#
# Generate `pathlist` and `index.html` for a built repository.
#
#   make_index.sh <site_dir>
#
# BIOC_VERSION must be set: every path in `pathlist` is prefixed with it,
# because the published tree lives under <remote>/<version>/ and the listing
# is consumed relative to the bucket root.
#
# `index.html` is site/release.html rendered for this release and the R
# version under bin/emscripten/contrib/ (RELEASE_TEMPLATE overrides the path).
#
# `pathlist` is generated before `index.html`, so the listing contains
# `pathlist` but not `index.html`. Consumers may depend on that shape.

set -euo pipefail

SITE_DIR="${1:?usage: make_index.sh <site_dir>}"
: "${BIOC_VERSION:?BIOC_VERSION is required}"

if [ ! -d "$SITE_DIR" ]; then
  echo "error: $SITE_DIR does not exist" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="${RELEASE_TEMPLATE:-${SCRIPT_DIR}/../site/release.html}"

if [ ! -s "$TEMPLATE" ]; then
  echo "error: release page template $TEMPLATE not found" >&2
  exit 1
fi

# The values are substituted into HTML and JSON unescaped, so only
# dotted version numbers are accepted.
if [[ ! "$BIOC_VERSION" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo "error: BIOC_VERSION '$BIOC_VERSION' is not a release number such as 3.24" >&2
  exit 1
fi

shopt -s nullglob
R_DIRS=("${SITE_DIR}"/bin/emscripten/contrib/*/)
shopt -u nullglob
if [ ${#R_DIRS[@]} -ne 1 ]; then
  echo "error: expected one R version directory under ${SITE_DIR}/bin/emscripten/contrib/, found ${#R_DIRS[@]}" >&2
  exit 1
fi
R_VERSION="$(basename "${R_DIRS[0]}")"
if [[ ! "$R_VERSION" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo "error: ${R_DIRS[0]} is not named after an R version such as 4.6" >&2
  exit 1
fi

PATHLIST="${SITE_DIR}/pathlist"
INDEX="${SITE_DIR}/index.html"

# Remove any previous run's artifacts first so they are not listed as content.
rm -f "$PATHLIST" "$INDEX"

echo "Generating ${PATHLIST}"

# Create pathlist empty before walking the tree so it appears in its own
# listing; consumers may rely on that.
: > "$PATHLIST"

# Sorted for a stable, diffable listing; `find` order depends on the filesystem.
TMPLIST="$(mktemp)"
trap 'rm -f "$TMPLIST"' EXIT

find "$SITE_DIR" -type f -print \
  | sed "s#^${SITE_DIR}/#${BIOC_VERSION}/#" \
  | LC_ALL=C sort \
  > "$TMPLIST"

cat "$TMPLIST" > "$PATHLIST"

COUNT=$(wc -l < "$PATHLIST" | tr -d ' ')
echo "  ${COUNT} paths"

echo "Generating ${INDEX} (Bioconductor ${BIOC_VERSION}, R ${R_VERSION})"
sed -e "s/@BIOC_VERSION@/${BIOC_VERSION}/g" \
    -e "s/@R_VERSION@/${R_VERSION}/g" \
    "$TEMPLATE" > "$INDEX"

if grep -q '@[A-Z_][A-Z_]*@' "$INDEX"; then
  echo "error: ${INDEX} still contains a placeholder" >&2
  exit 1
fi

echo "  ${INDEX} written"
