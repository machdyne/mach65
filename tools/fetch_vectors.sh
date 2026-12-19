#!/bin/sh
# mach65 -- fetch the single-step tests for the 8-bit core and the
# 65816 and pack them for the harnesses: build/vec/nes6502/*.bin,
# build/vec/6502/*.bin, build/vec/65816/*.bin, build/vec/spc700/*.bin.
#
# They are not kept in this repository (2.2 GB as JSON). The commit is
# pinned so that a result can be repeated.
# Sources: SST-65 (github.com/SingleStepTests/65x02, MIT licence),
# SST-816 (github.com/SingleStepTests/65816, MIT licence).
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

# the 65816: 2.7 GB as JSON, 475 MB packed
COMMIT816=307c63f5673c8c6b861c52f71ddb89212a227480
SRC816=${VEC816_SRC:-build/vec/src816}
if [ ! -d "$SRC816/.git" ]; then
    git clone --filter=blob:none --no-checkout https://github.com/SingleStepTests/65816 "$SRC816"
fi
git -C "$SRC816" fetch -q origin "$COMMIT816" 2>/dev/null || true
git -C "$SRC816" checkout -q -f "$COMMIT816" -- v1
mkdir -p build/vec/65816
for f in "$SRC816"/v1/*.json; do
    o=build/vec/65816/$(basename "$f" .json).bin
    [ -s "$o" ] || python3 tools/vec816bin.py "$f" "$o"
done
echo "65816: $(ls build/vec/65816/*.bin | wc -l) files"

# the SPC700 (the SNES's sound processor): 81 MB as JSON, 15 MB packed
# Sources: SST-SPC (github.com/SingleStepTests/spc700, MIT licence).
COMMITSPC=67d15f492b2740964abd4efd1229e0ec9c342228
SRCSPC=${VECSPC_SRC:-build/vec/srcspc}
if [ ! -d "$SRCSPC/.git" ]; then
    git clone --filter=blob:none --no-checkout https://github.com/SingleStepTests/spc700 "$SRCSPC"
fi
git -C "$SRCSPC" fetch -q origin "$COMMITSPC" 2>/dev/null || true
git -C "$SRCSPC" checkout -q -f "$COMMITSPC" -- v1
mkdir -p build/vec/spc700
for f in "$SRCSPC"/v1/*.json; do
    o=build/vec/spc700/$(basename "$f" .json).bin
    [ -s "$o" ] || python3 tools/vecspcbin.py "$f" "$o"
done
echo "spc700: $(ls build/vec/spc700/*.bin | wc -l) files"
