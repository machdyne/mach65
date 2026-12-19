#!/bin/sh
# mach65 -- build a release into build/release (docs/releases.md).
#
#   tools/release.sh 2026.12.06.1                  every board
#   BOARDS=lakritz tools/release.sh test           one board
#   ONLY=bits BOARDS=mozart_ml2 tools/release.sh TAG   one board's bitstreams only
#   ONLY=rest tools/release.sh TAG                 the card, MANIFEST and sums,
#                                                  over the bitstreams already there
#
# Each bitstream is tried with seeds until every clock meets its
# constraint; the first that does is kept, and if none does, the fastest,
# marked so in MANIFEST.json. Running it again builds only what is
# missing: delete build/release (or one file) to build it again.
#
#   mach65-nes-c-<board>.bit, -b-     the NES (c: two PLLs for the picture; b: one)
#   mach65-nes-p-lakritz.bit          the NES with the SDRAM read at the other edge
#   mach65-a2600-c-<board>.bit, -b-   the Atari 2600
#   mach65-snes-a-mozart_ml1.bit, -b- the SNES, under way (b: the SDRAM's answers taken earlier)
#   mach65-snes-test-a|b-mozart_ml1.bit  its test bitstreams, our test cartridge built in
#   mach65-nes-test-a|b|c-<board>.bit the test bitstreams (and m, n on Lakritz)
#   mach65-card.zip                   the card's files: sys/mach65/nes/MAUSRUN.NES
#                                     (Maus Run, our game), the empty folders the
#                                     menu reads, and docs/mach65/
#   mach65-*.nes, mach65-*.a26, mach65-*.sfc  our test cartridges (docs/getting-started.md, docs/snes.md)
#   MANIFEST.json, NOTES.md, SHA256SUMS
#
# Needs: Yosys, nextpnr-ecp5, ecppack (the OSS CAD Suite), clang and ld.lld
# with the RISC-V target, cc65, python3, zip.
# Sources: none.
set -eu
cd "$(dirname "$0")/.."

TAG=${1:-${TAG:-$(git describe --tags --always --dirty 2>/dev/null || echo untagged)}}
OUT=build/release
BOARDS=${BOARDS:-"lakritz mozart_ml1 mozart_ml2"}
SEEDS=${SEEDS:-"1 2 3 4 5 6 7 8"}
# bitstreams that have run on a board, by their names without "mach65-"
# and ".bit" (for example nes-c-mozart_ml2): MANIFEST.json says so
TESTED=${TESTED:-""}
ONLY=${ONLY:-}

case "$ONLY" in
    bits) need="yosys nextpnr-ecp5 ecppack clang ld.lld ca65 ld65 python3" ;;
    rest) need="ca65 ld65 python3 zip" ;;
    *)    need="yosys nextpnr-ecp5 ecppack clang ld.lld ca65 ld65 python3 zip" ;;
esac
for t in $need; do
    command -v "$t" >/dev/null 2>&1 || { echo "release: $t is missing (docs/releases.md)"; exit 1; }
done

mkdir -p "$OUT/log"
echo "release: mach65 $TAG into $OUT"

# What each board gets: machine-variant.
builds() {
    case "$1" in
        lakritz) echo "nes-c nes-b nes-p a2600-c a2600-b nes-test-a nes-test-b nes-test-c nes-test-m nes-test-n" ;;
        mozart_ml1) echo "nes-c nes-b a2600-c a2600-b nes-test-a nes-test-b nes-test-c nes-test-m nes-test-n snes-a snes-b snes-test-a snes-test-b" ;;
        *)       echo "nes-c nes-b a2600-c a2600-b nes-test-a nes-test-b nes-test-c" ;;
    esac
}

# The slowest clock against its target, from a nextpnr log (each clock's last report).
timing() {
    python3 - "$1" <<'EOF'
import re, sys
last = {}
for l in open(sys.argv[1], errors="replace"):
    m = re.search(r"Max frequency for clock\s+'([^']+)':\s*([\d.]+) MHz \((PASS|FAIL) at ([\d.]+) MHz\)", l)
    if m:
        last[m.group(1)] = (float(m.group(2)), m.group(3), float(m.group(4)))
worst = None
for f, ok, t in last.values():
    k = (ok == "PASS", f / t)
    if worst is None or k < worst[0]:
        worst = (k, ok.lower(), f, t)
print("unknown 0 0" if worst is None else f"{worst[1]} {worst[2]} {worst[3]}")
EOF
}

# One bitstream with one seed: board, machine-variant, seed. Leaves build/<board>/...
build_one() {
    b=$1; mv=$2; s=$3
    case "$mv" in
        nes-test-*) v=${mv#nes-test-}
                    rm -f "build/$b/mach65-nes-test-$v-$b.bit"
                    make -C boards "../build/$b/mach65-nes-test-$v-$b.bit" BOARD="$b" SEED="$s" ;;
        *)          make -C boards "${mv%-*}" BOARD="$b" V="${mv##*-}" SEED="$s" ;;
    esac
}

failed=""
[ "$ONLY" = rest ] && BOARDS=""
for b in $BOARDS; do
    for mv in $(builds "$b"); do
        name=$mv-$b
        dest="$OUT/mach65-$name.bit"
        if [ -f "$dest" ]; then echo "release: $name: have it"; continue; fi
        best=""; best_f=0
        for s in $SEEDS; do
            echo "release: $name, seed $s"
            touch "$OUT/log/.start"
            # (the build's last step, tools/pnrsum.py, fails when timing is missed:
            # a fresh bitstream then still counts, and its timing is read below)
            if ! build_one "$b" "$mv" "$s" > "$OUT/log/$name-seed$s.log" 2>&1 &&
               ! [ "build/$b/mach65-$name.bit" -nt "$OUT/log/.start" ]; then
                echo "release: $name, seed $s: the build failed ($OUT/log/$name-seed$s.log)"
                continue
            fi
            pnr="build/$b/${mv}.pnr.log"
            cp "$pnr" "$OUT/log/$name-seed$s-pnr.log"
            set -- $(timing "$pnr")
            echo "release: $name, seed $s: $1, slowest clock $2 MHz against $3"
            if [ "$1" = pass ]; then
                cp "build/$b/mach65-$name.bit" "$dest"
                echo "$name seed=$s timing=pass fmax=$2 target=$3" > "$OUT/log/$name.result"
                best=pass
                break
            fi
            if python3 -c "import sys; sys.exit(0 if float('$2') > float('$best_f') else 1)"; then
                best_f=$2
                cp "build/$b/mach65-$name.bit" "$OUT/log/$name-best.bit"
                echo "$name seed=$s timing=fail fmax=$2 target=$3" > "$OUT/log/$name.result"
                best=fail
            fi
        done
        if [ "$best" = fail ]; then
            mv "$OUT/log/$name-best.bit" "$dest"
            echo "release: $name: no seed met timing; keeping the fastest (MANIFEST.json says so)"
        elif [ -z "$best" ]; then
            failed="$failed $name"
        fi
    done
done

if [ "$ONLY" = bits ]; then
    [ -z "$failed" ] || { echo "release: NOT BUILT:$failed (see $OUT/log)"; exit 1; }
    echo "release: the bitstreams are in $OUT"; exit 0
fi

# Our cartridges, and the card.
make roms > "$OUT/log/roms.log" 2>&1 || { echo "release: make roms failed ($OUT/log/roms.log)"; exit 1; }
for f in mach65-test.nes mach65-memtest.nes mach65-savetest.nes mach65-a2600-test.a26 mach65-snes-test.sfc; do
    cp "build/roms/$f" "$OUT/$f"
done
if [ ! -f "$OUT/mach65-card.zip" ]; then
    rm -rf "$OUT/card"
    mkdir -p "$OUT/card/sys/mach65/nes" "$OUT/card/sys/mach65/a2600" "$OUT/card/sys/mach65/snes" "$OUT/card/docs/mach65"
    cp build/roms/mausrun.nes "$OUT/card/sys/mach65/nes/MAUSRUN.NES"
    cp docs/getting-started.md docs/nes.md docs/a2600.md docs/snes.md docs/usb.md docs/test-cartridge.png \
        "$OUT/card/docs/mach65/"
    cp LICENSE.md "$OUT/card/docs/mach65/LICENSE.md"
    (cd "$OUT/card" && zip -q -r -X -D ../mach65-card.zip sys docs &&
        zip -q ../mach65-card.zip sys/ sys/mach65/ sys/mach65/nes/ sys/mach65/a2600/ sys/mach65/snes/)
    rm -rf "$OUT/card"
fi

# MANIFEST.json and the release notes.
python3 - "$OUT" "$TAG" "$(git rev-parse HEAD 2>/dev/null || echo unknown)" "$TESTED" <<'EOF'
import json, os, sys, datetime
out, tag, commit, tested = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4].split()
bits = {}
for f in sorted(os.listdir(os.path.join(out, "log"))):
    if f.endswith(".result"):
        parts = open(os.path.join(out, "log", f)).read().split()
        n, kv = parts[0], dict(p.split("=") for p in parts[1:])
        board = n.rsplit("-", 1)[1]
        bits[n] = {"file": f"mach65-{n}.bit", "board": board, "seed": int(kv["seed"]),
                   "timing": kv["timing"], "fmax_mhz": float(kv["fmax"]),
                   "target_mhz": float(kv["target"]), "run_on_board": n in tested}
man = {"project": "mach65", "version": tag, "commit": commit, "status": "experimental",
       "date": datetime.date.today().isoformat(), "bitstreams": bits,
       "card": {"file": "mach65-card.zip",
                "contents": "sys/mach65/nes/MAUSRUN.NES, sys/mach65/a2600/, sys/mach65/snes/, docs/mach65/"},
       "cartridges": ["mach65-test.nes", "mach65-memtest.nes", "mach65-savetest.nes",
                      "mach65-a2600-test.a26", "mach65-snes-test.sfc"]}
json.dump(man, open(os.path.join(out, "MANIFEST.json"), "w"), indent=1)
rows = "\n".join(f"| `{v['file']}` | {v['fmax_mhz']:.1f} MHz against {v['target_mhz']:.1f} | "
                 f"{v['timing']} |" for n, v in bits.items())
open(os.path.join(out, "NOTES.md"), "w").write(f"""mach65 {tag} ({commit[:12]}). **Experimental**: it has run real games on a
board, but only a few. Game reports are welcome as issues: the game, the
board, the bitstream, and what happened.

Load a bitstream with openFPGALoader (Mozart: `-c dirtyJtag`; Lakritz:
`-c usb-blaster` or `-c dirtyJtag`), unzip `mach65-card.zip` onto a FAT
microSD card, and put your own images in `\\SYS\\MACH65\\NES\\` or
`\\SYS\\MACH65\\A2600\\`. Try `c` first; `b` if the monitor does not take
it. docs/mach65/getting-started.md on the card says the rest.

| Bitstream | Slowest clock | Timing |
|---|---|---|
{rows}

The test bitstreams (`nes-test`) run our test cartridge from block RAM,
no card needed. The `.nes` and `.a26` files are our test cartridges.
No game is included except Maus Run, our own.
""")
EOF

(cd "$OUT" && rm -f SHA256SUMS && sha256sum mach65-*.bit mach65-card.zip mach65-*.nes mach65-*.a26 mach65-*.sfc \
    MANIFEST.json > SHA256SUMS)
echo "release: done: $OUT"
cat "$OUT/NOTES.md"
if [ -n "$failed" ]; then
    echo "release: NOT BUILT:$failed (see $OUT/log): a release needs every bitstream"
    exit 1
fi
