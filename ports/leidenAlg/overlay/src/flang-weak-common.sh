#!/bin/sh
# flang emits COMMON blocks as "common" symbols, which WebAssembly objects cannot
# represent. Compile through LLVM IR and make them weak, so that the definitions
# in different files still end up as one.
# usage: flang-weak-common.sh <flang flags> -c file.f -o file.o
set -e
out=
for a in "$@"; do
  [ "$prev" = -o ] && out=$a
  prev=$a
done
ir=${out%.o}.ll
$EMFC "$@" -S -emit-llvm -o "$ir"
sed -E '/^@/s/= common /= weak /' "$ir" > "$ir.tmp" && mv "$ir.tmp" "$ir"
emcc -O2 -fPIC -Wno-override-module -c "$ir" -o "$out"
rm -f "$ir"
