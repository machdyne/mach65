# What is not ours

| What | Where | Terms | Shipped? |
|---|---|---|---|
| Daniel Hepper's 8 x 8 font | `roms/common/font8x8.mem` (by way of Zeitlos and Mach86), and so in the test cartridge's patterns | public domain | yes |
| nand2mario's `usb_hid_host` (based on work by hi631) | `shell/ext/usb_hid_host/`, by way of Zeitlos and Mach86; in every bitstream with USB controllers | Apache 2.0 (`LICENSE` beside it) | yes |
| SingleStepTests, *65x02* (commit `2f6980a`) | fetched by `tools/fetch_vectors.sh` into `build/`, never in the repository | MIT | no |
| Other people's NES test programs (github.com/christopherpow/nes-test-roms at commit `95d8f62`; most are Shay Green's) | fetched by `tools/fetch_testroms.sh` into `build/`, never in the repository; `tests/nes-testroms.txt` names the ones run | each its author's; the collection states no licence | no |
| cc65 (`cc65`, `ca65`, `ld65`) | a build tool for our ROMs | zlib | no |
| cc65's runtime library (`none.lib`: the C stack, multiplication, shifts, `memset`, `copydata`, `zerobss`) | linked into Maus Run (`build/roms/mausrun.nes`) | zlib: may be used in a product; an acknowledgement is appreciated, not required | yes, in that image |
| clang, lld, llvm-objcopy | build tools for the I/O processor's firmware (llvm-objcopy optional: `tools/elf2bin.py` stands in) | Apache 2.0 with LLVM exceptions | no |
| Yosys, nextpnr, Project Trellis, Verilator | build and test tools; Yosys's ECP5 cell models are read by `make check-gate` from the installed Yosys | ISC, LGPL | no |

Everything else in the repository is ours, under the Lone Dynamics
Open License (`LICENSE.md` at the root), including what is copied from
Zeitlos, Kakao, Mach86 and machboot ([reuse.md](reuse.md)).

No ROM, game or firmware of any manufacturer is in the repository or
fetched by it.
