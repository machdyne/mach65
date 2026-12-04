#!/bin/sh
# mach65 -- fetch the single-step tests for the 8-bit core and pack
# them for the harnesses: build/vec/nes6502/*.bin, build/vec/6502/*.bin.
#
# They are not kept in this repository (2.2 GB as JSON). The commit is
# pinned so that a result can be repeated.
# Sources: SST-65 (github.com/SingleStepTests/65x02, MIT licence).
set -e
COMMIT=2f6980a2d95757486c7bee24355c360e40e2a224
SRC=${VEC_SRC:-build/vec/src}
mkdir -p build/vec
if [ ! -d "$SRC/.git" ]; then
    git clone --filter=blob:none --sparse https://github.com/SingleStepTests/65x02 "$SRC"
fi
git -C "$SRC" fetch -q origin "$COMMIT" 2>/dev/null || true
git -C "$SRC" checkout -q "$COMMIT"
git -C "$SRC" sparse-checkout set nes6502 6502
for set in nes6502 6502; do
    mkdir -p build/vec/$set
    for f in "$SRC"/$set/v1/*.json; do
        o=build/vec/$set/$(basename "$f" .json).bin
        [ -s "$o" ] || python3 tools/vec2bin.py "$f" "$o"
    done
    echo "$set: $(ls build/vec/$set/*.bin | wc -l) files"
done
