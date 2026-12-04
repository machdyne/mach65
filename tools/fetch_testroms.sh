#!/bin/sh
# mach65 -- fetch other people's NES test programs into build/testroms.
#
# They are not ours and are not kept in this repository; the collection
# has no licence of its own, and each program is its author's (most are
# Shay Green's, "blargg"). They are run as programs, which the
# clean-room rule allows; their sources are read only for how they
# report and what they expect (docs/cleanroom.md, docs/third-party.md).
# The commit is pinned so that a result can be repeated.
set -e
COMMIT=95d8f621ae55cee0d09b91519a8989ae0e64753b
DST=${TESTROMS:-build/testroms}
if [ ! -d "$DST/.git" ]; then
    mkdir -p "$(dirname "$DST")"
    git clone https://github.com/christopherpow/nes-test-roms "$DST"
fi
git -C "$DST" fetch -q origin "$COMMIT" 2>/dev/null || true
git -C "$DST" checkout -q "$COMMIT"
echo "test programs: $(grep -v '^#' tests/nes-testroms.txt | while read f; do [ -f "$DST/$f" ] && echo x; done | wc -l) of $(grep -vc '^#' tests/nes-testroms.txt) on the list are there"
