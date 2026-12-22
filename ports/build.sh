#!/bin/bash
#
# Build the CRAN packages that repo.r-wasm.org lacks, or has in a version that
# does not work, into the repository of a Bioconductor release.
#
#   docker compose run --rm ports [package ...]
#
# versions.txt pins the CRAN version and checksum of every package. For each
# one the CRAN source is unpacked, <package>/*.patch is applied, and
# <package>/overlay/ is copied over it. The changed source goes to src/contrib
# and is compiled with rwasm. <package>/libs names the C libraries, from
# libs/<name>.sh, to build first. A package with a `host` file is also
# installed natively, because other packages compile against its headers.

set -uo pipefail

PORTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${SITE_DIR:?SITE_DIR is required}"
: "${BIOC_VERSION:?BIOC_VERSION is required}"
CRAN_URL="${CRAN_URL:-https://cloud.r-project.org}"

export SITE_DIR
export WEBR_ROOT="${WEBR_ROOT:-/opt/webr}"
export PORTS_CACHE="${PORTS_CACHE:-/root/.cache/R/ports}"
LOG_DIR="${LOG_DIR:-/logs}/ports"
SRC="${SITE_DIR}/src/contrib"
mkdir -p "$SRC" "$PORTS_CACHE" "$LOG_DIR"

fetch() { # name version sha256
  local file="${PORTS_CACHE}/$1_$2.tar.gz"
  if [ ! -s "$file" ]; then
    curl -fsSL -o "$file" "${CRAN_URL}/src/contrib/$1_$2.tar.gz" ||
      curl -fsSL -o "$file" "${CRAN_URL}/src/contrib/Archive/$1/$1_$2.tar.gz" ||
      { rm -f "$file"; return 1; }
  fi
  echo "$3  ${file}" | sha256sum -c --quiet
}

build() { # name version sha256
  local pkg=$1 version=$2 port="${PORTS_DIR}/$1" work patch lib
  fetch "$pkg" "$version" "$3" || return 1

  if [ -f "${port}/libs" ]; then
    while read -r lib; do
      bash "${PORTS_DIR}/libs/${lib}.sh" || return 1
    done < "${port}/libs"
  fi

  work=$(mktemp -d)
  tar xzf "${PORTS_CACHE}/${pkg}_${version}.tar.gz" -C "$work" || return 1
  for patch in "$port"/*.patch; do
    [ -f "$patch" ] || continue
    patch -d "${work}/${pkg}" -p1 --no-backup-if-mismatch < "$patch" || return 1
  done
  if [ -d "${port}/overlay" ]; then
    cp -R "${port}/overlay/." "${work}/${pkg}/"
  fi
  rm -f "${SRC}/${pkg}"_*.tar.gz
  tar czf "${SRC}/${pkg}_${version}.tar.gz" -C "$work" "$pkg"
  rm -rf "$work"

  PORT_DIR="$port" Rscript "${PORTS_DIR}/build_port.R" "$pkg" "$version" || return 1

  if [ -f "${port}/host" ]; then
    R CMD INSTALL "${SRC}/${pkg}_${version}.tar.gz" || return 1
  fi
}

status=0
while read -r pkg version sum; do
  case "$pkg" in '' | '#'*) continue ;; esac
  if [ $# -gt 0 ] && [[ " $* " != *" ${pkg} "* ]]; then continue; fi
  if build "$pkg" "$version" "$sum" > "${LOG_DIR}/${pkg}.log" 2>&1; then
    echo "built   ${pkg} ${version}"
  else
    echo "FAILED  ${pkg} ${version}, see ${LOG_DIR}/${pkg}.log"
    status=1
  fi
done < "${PORTS_DIR}/versions.txt"

echo "Indexing ${SITE_DIR}"
Rscript -e 'rwasm::write_packages(commandArgs(TRUE))' "$SITE_DIR" > /dev/null || status=1
Rscript "${PORTS_DIR}/mark_origin.R" "$SITE_DIR" || status=1
if [ -f "${SITE_DIR}/BUILDINFO" ]; then
  count=$(find "$SITE_DIR" -name '*.tgz' | wc -l)
  sed -i "s/^packages_built:.*/packages_built: ${count}/" "${SITE_DIR}/BUILDINFO"
fi
bash "${PORTS_DIR}/../scripts/make_index.sh" "$SITE_DIR" || status=1

if [ -n "${HOST_UID:-}" ] && [ -n "${HOST_GID:-}" ]; then
  chown -R "${HOST_UID}:${HOST_GID}" "$SITE_DIR" "$LOG_DIR"
fi
exit "$status"
