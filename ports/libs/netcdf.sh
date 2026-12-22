#!/bin/bash
# netCDF-C with netCDF-4 (HDF5) support; no remote access (DAP, S3, byte ranges).
set -euo pipefail
VERSION=4.10.1
SHA256=33c27231c478c3b35da7c7758fbdd02da1fe407abcb16ddfe195f69d164f930d
PREFIX=$WEBR_ROOT/wasm
[ -f "$PREFIX/lib/libnetcdf.a" ] && exit 0
cd "$PORTS_CACHE"
[ -s netcdf-c-$VERSION.tar.gz ] ||
  curl -fsSL -o netcdf-c-$VERSION.tar.gz https://github.com/Unidata/netcdf-c/archive/refs/tags/v$VERSION.tar.gz
echo "$SHA256  netcdf-c-$VERSION.tar.gz" | sha256sum -c --quiet
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tar xzf netcdf-c-$VERSION.tar.gz -C "$work"
emcmake cmake -S "$work/netcdf-c-$VERSION" -B "$work/build" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_C_FLAGS="-Oz -fPIC -fwasm-exceptions -s SUPPORT_LONGJMP=wasm -s USE_ZLIB=1" \
  -DCMAKE_FIND_ROOT_PATH="$PREFIX" \
  -DBUILD_SHARED_LIBS=OFF -DNETCDF_BUILD_UTILITIES=OFF -DNETCDF_ENABLE_TESTS=OFF \
  -DNETCDF_ENABLE_EXAMPLES=OFF -DNETCDF_ENABLE_HDF5=ON -DHDF5_ROOT="$PREFIX" \
  -DNETCDF_ENABLE_REMOTE_FUNCTIONALITY=OFF -DNETCDF_ENABLE_DAP=OFF \
  -DNETCDF_ENABLE_BYTERANGE=OFF -DNETCDF_ENABLE_NCZARR=OFF -DNETCDF_ENABLE_LIBXML2=OFF \
  -DNETCDF_ENABLE_MMAP=OFF -DHAVE_SYS_XATTR_H=OFF \
  -DNETCDF_ENABLE_FILTER_ZSTD=OFF -DNETCDF_ENABLE_FILTER_BZ2=OFF \
  -DNETCDF_ENABLE_FILTER_BLOSC=OFF -DNETCDF_ENABLE_PLUGINS=OFF -DNETCDF_ENABLE_FILTER_TESTING=OFF
cmake --build "$work/build" -j2
cmake --install "$work/build"
