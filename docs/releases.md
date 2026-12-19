# Making a release

A release is a GitHub release of a tag, with every bitstream, the card's
files and our test cartridges. Users take a release; they need none of
the tools. Releases are marked as pre-releases while mach65 is
experimental.

| File | What it is |
|---|---|
| `mach65-nes-c-lakritz.bit`, `...-mozart_ml1.bit`, `...-mozart_ml2.bit` | The NES, `c` (two PLLs for the picture) |
| `mach65-nes-b-lakritz.bit`, `...-mozart_ml1.bit`, `...-mozart_ml2.bit` | The NES, `b` (one PLL) |
| `mach65-nes-p-lakritz.bit` | The NES with the SDRAM read at the other clock edge |
| `mach65-a2600-c-...bit`, `mach65-a2600-b-...bit` | The Atari 2600, every board |
| `mach65-nes-test-a\|b\|c-...bit` | The test bitstreams (and `m`, `n` on the SDRAM boards) |
| `mach65-snes-a\|b-mozart_ml1.bit`, `mach65-snes-test-a\|b-mozart_ml1.bit` | The SNES, under way, and its test bitstreams ([snes.md](snes.md)) |
| `mach65-card.zip` | The card's files: `sys/mach65/nes/MAUSRUN.NES` (our game), the empty `sys/mach65/a2600/` and `sys/mach65/snes/`, and the user documents (docs/mach65 on the card) |
| `mach65-test.nes`, `mach65-memtest.nes`, `mach65-savetest.nes`, `mach65-a2600-test.a26`, `mach65-snes-test.sfc` | Our test cartridges ([roms.md](roms.md), [snes.md](snes.md)) |
| `MANIFEST.json` | The version (the tag), the commit, and for each bitstream its seed, its slowest clock against its target, whether it met timing, and whether it has run on a board |
| `SHA256SUMS` | The files' checksums (`sha256sum -c SHA256SUMS`) |

The tag is the version. Any tag will do; Machdyne's are dates,
`yyyy.mm.dd.n` (`2026.12.06.1`, with `.2` for a second release that
day).

There are two ways to make one. Both give the same files.

## A. Let GitHub build it (the usual way)

The workflow `.github/workflows/release.yml` runs when a tag is pushed.

1. Commit and push everything that should be in the release.
2. Make the tag and push it:
   ```
   git tag -a 2026.12.06.1 -m "mach65 2026.12.06.1"
   git push origin 2026.12.06.1
   ```
3. Watch it under **Actions → release** on GitHub. There is a job for
   each board, side by side: every bitstream of that board, each tried
   with seeds until timing is met. Lakritz takes about half an hour,
   Mozart ML2 longer (DDR3). Then **publish** adds the card and the
   cartridges, and publishes the release.

If a job fails, nothing is published. Open the job, read its last
lines, fix the cause, then make the tag again:

```
git tag -d 2026.12.06.1 && git push origin :refs/tags/2026.12.06.1
git tag -a 2026.12.06.1 -m "mach65 2026.12.06.1" && git push origin 2026.12.06.1
```

(Delete a half-made release under **Releases** first, if there is one.)
A job may also be started by hand: **Actions → release → Run workflow**,
with the name of a tag that exists.

## B. Build it on your own computer

For when a job runs out of GitHub's six hours, or to look at the files
before anyone else does.

1. Once: install the tools.
   - The [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build/releases)
     (Yosys, nextpnr-ecp5, ecppack), unpacked, with its `bin` on the
     `PATH`.
   - clang and ld.lld (RISC-V target), cc65, python3, zip:
     `sudo apt install clang lld cc65 python3 zip`
   - For publishing: the GitHub CLI, `gh`, logged in (`gh auth login`).
2. Make the tag (not yet pushed is fine):
   ```
   git tag -a 2026.12.06.1 -m "mach65 2026.12.06.1"
   ```
3. Build it:
   ```
   tools/release.sh 2026.12.06.1
   ```
   It ends by printing the notes: each bitstream's slowest clock and
   whether it met timing. Everything is in `build/release`. Running it
   again builds only what is missing; delete `build/release` to start
   over.
4. Try a bitstream or two on a board.
5. Publish it (this pushes the tag too):
   ```
   tools/gh-release.sh 2026.12.06.1
   ```
   Add `--draft` to look at it on GitHub first, then publish it there.

## Options

| | |
|---|---|
| `BOARDS="lakritz"` | Only these boards (default: `lakritz mozart_ml1 mozart_ml2`) |
| `SEEDS="1 2 3"` | The seeds to try, in order (default 1 to 8) |
| `TESTED="nes-c-lakritz nes-b-mozart_ml2"` | Bitstreams that have run on a board, for `MANIFEST.json` |
| `ONLY=bits` | Only the bitstreams (GitHub's board jobs) |
| `ONLY=rest` | Only the card, cartridges, manifest and sums, over the bitstreams in `build/release` (GitHub's publish job) |

For example: `BOARDS=lakritz SEEDS=1 tools/release.sh test`.

## If timing is not met

The script tries each seed in turn and keeps the first bitstream that
meets every clock's constraint. If none does, it keeps the fastest and
`MANIFEST.json` says `"timing": "fail"`. Such a bitstream often works,
but is not certain to: try more seeds (`SEEDS="9 10 11 12"`, after
deleting that file from `build/release`).
