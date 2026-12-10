#!/usr/bin/env bash
# Fetch Betaflight at a pinned revision and build the two things dronesim can
# fly with, into third_party/build/:
#
#   betaflight_SITL.elf            stock SITL executable (separate process, UDP)
#   libbetaflight_inprocess.so     the same firmware as a library, stepped in
#                                  lockstep with the physics (needs our patch)
#
# Needs git, make, gcc, python3 and openssl. With Nix installed and no make on PATH it
# re-runs itself inside `nix shell`.
set -euo pipefail

REV=e1187fde5e6404eada0e0538666d2ab79f600f56
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/third_party/betaflight
OUT=$ROOT/third_party/build
JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

if ! command -v make >/dev/null && command -v nix >/dev/null; then
    exec nix shell nixpkgs#gnumake nixpkgs#gcc nixpkgs#python3 nixpkgs#git nixpkgs#openssl -c "$0" "$@"
fi

if [ ! -d "$SRC/.git" ]; then
    git init -q "$SRC"
    git -C "$SRC" remote add origin https://github.com/betaflight/betaflight.git
fi
if [ "$(git -C "$SRC" rev-parse -q --verify HEAD 2>/dev/null)" != "$REV" ]; then
    git -C "$SRC" fetch -q --depth 1 origin "$REV"
    git -C "$SRC" checkout -q -f FETCH_HEAD
fi
# Reset to the pinned source, then apply our patch. Without -DSITL_INPROCESS
# the patch changes nothing, so the executable below is stock Betaflight.
git -C "$SRC" checkout -q -f "$REV"
git -C "$SRC" apply "$ROOT/patches/betaflight-inprocess.patch"

mkdir -p "$OUT"
cd "$SRC"

# The two builds differ only in compiler flags, which make does not track
# reliably, so each starts from scratch.
echo "== Building SITL executable"
rm -rf obj/main
make TARGET=SITL -j"$JOBS" >"$OUT/build-sitl.log" 2>&1 || { tail -30 "$OUT/build-sitl.log"; exit 1; }
cp obj/main/betaflight_SITL.elf "$OUT/betaflight_SITL.elf"

echo "== Building in-process library"
rm -rf obj/main
make TARGET=SITL -j"$JOBS" EXTRA_FLAGS="-fPIC -DSITL_INPROCESS" >"$OUT/build-inprocess.log" 2>&1 \
    || { tail -30 "$OUT/build-inprocess.log"; exit 1; }
# Betaflight's makefile only links executables, so link the same objects into
# a shared library ourselves. Only the bfsim* API is exported; everything else
# stays private so it can never clash with symbols in the host process.
tr ' ' '\n' <obj/main/betaflight_SITL.elf.args | grep '\.o$' >"$OUT/objects.txt"
printf '{ global: bfsimInit; bfsimStep; bfsimShutdown; local: *; };\n' >"$OUT/exports.map"
gcc -shared -fPIC -O2 -ffunction-sections -fdata-sections \
    -o "$OUT/libbetaflight_inprocess.so" @"$OUT/objects.txt" \
    -lm -lpthread -lrt \
    -Wl,--version-script="$OUT/exports.map" -Wl,--gc-sections -Wl,-z,noexecstack \
    -Wl,-Lsrc/platform/SIMULATOR/link -Tsrc/platform/SIMULATOR/link/sitl.ld \
    2>"$OUT/link-inprocess.log" || { cat "$OUT/link-inprocess.log"; exit 1; }

echo "Done:"
ls -l "$OUT/betaflight_SITL.elf" "$OUT/libbetaflight_inprocess.so"
