# Reuse from Zeitlos, Kakao, Mach86 and machboot

They are ours and the exception to the clean-room rule
([cleanroom.md](cleanroom.md)). A file is copied when it is first
needed, into `shell/ext/<project>/`, with the commit recorded beside
it, and kept unchanged where possible so that fixes can move both ways.

## Copied

| What | From | Where |
|---|---|---|
| The DVI encoder and serialiser | Mach86's rtl/soc/m86_dvi.v, commit `b06aa90` | `shell/ext/mach86/m86_dvi.v` |
| The block RAM model for gate-level simulation | Mach86's tools/ecp5_bram_sim.py, commit `b06aa90` | `shell/ext/mach86/tools/ecp5_bram_sim.py` |
| Lakritz's pins: clock, LED, DDMI | Mach86's boards/lakritz.lpf, commit `b06aa90` (from Zeitlos's lakritz_v0.lpf) | `boards/lakritz.lpf` |
| Mozart ML2's pins: clock, LED, DDMI, the DDR3's reset | Zeitlos's boards/mozart_ml2.lpf, commit `b62a74b` | `boards/mozart_ml2.lpf` |
| Mozart ML1's pins: clock, LED, DDMI, the DAC, the card, the USB host ports, the SDRAM | Zeitlos's boards/mozart_ml1.lpf, commit `e4a2b42` (its lines for these, unchanged) | `boards/mozart_ml1.lpf` |
| Lakritz's pins: the USB host ports, the SDRAM, the card | Mach86's boards/lakritz.lpf, commit `b06aa90` (Zeitlos's names and pins) | `boards/lakritz.lpf` |
| Mozart ML2's pins: the DDR3, the card | Zeitlos's boards/mozart_ml2.lpf, commit `b62a74b` | `boards/mozart_ml2.lpf` |
| The DDR3 controller, PHY, read assembly, PHY start-up, clocks and their PLL (six files), unchanged | Zeitlos's rtl/mem/ddr3_ctrl.v, ddr3_phy_ecp5.v, ddr3_rdasm.v, ddr3_phy_init.v, ddr3_clk.v and rtl/clk/pll2.v, commit `b62a74b` | `shell/ext/zeitlos/ddr3/` |
| The DDR3's top, **forked**: a second master on the PHY's command side (57 lines differ; the file's head says which) | Zeitlos's rtl/mem/ddr3.v, commit `b62a74b` | `shell/ext/zeitlos/ddr3/ddr3_m65.v` |
| The DDR3 training | Zeitlos's BIOS (its DDR3 part), commit `b62a74b`, ported to the I/O processor: the scans, the choice and the registers are its; the output goes to the screen | `shell/fw/mem_ddr3.c` |
| Zeitlos's bench of its controller, its simulation PHY and its model of the DRAM, unchanged | Zeitlos's rtl/tb/tb_ddr3.v, ddr3_phy_sim.v, ddr3_model.v, commit `b62a74b` | `sim/zeitlos/` |
| Mozart ML2's pins: the USB host ports | Mach86's boards/mozart_ml2.lpf, commit `b06aa90` | `boards/mozart_ml2.lpf` |
| zeitlos32, the multi-cycle RISC-V core (five files) | machboot's rtl/cpu/zeitlos32, commit `56f7ae6` (Zeitlos's). **Forked**: `zeitlos32.v` has `ENABLE_COMPRESSED` and `ENABLE_FETCH_BUFFER` options, off by default, and `zeitlos32_cexp.v` is new; the other four unchanged. Meant to go back to Zeitlos: [zeitlos32-compressed.md](zeitlos32-compressed.md) | `shell/ext/zeitlos/zeitlos32*.v` |
| The compressed-instruction expander's table | Kakao's soc/rtl/cpu/kakao64/kakao64_cexp.v (RV64C), commit `030a634`, adapted to RV32C | `shell/ext/zeitlos/zeitlos32_cexp.v` |
| zeitlos32's test suite, with additions (a compressed test, the generator's `--compressed`, the options in its Makefile; one illegal encoding changed in `t_illegal.S`) | Zeitlos's rtl/cpu/zeitlos32/tests, commit `b62a74b` | `shell/ext/zeitlos/tests/` |
| The SPI master | machboot's rtl/zeitlos/spim.v, commit `56f7ae6` (Zeitlos's) | `shell/ext/zeitlos/spim.v` |
| The SD card in SPI mode, FAT12/16/32 read-only, the small C library | machboot's fw/sd.c, fat.c, lib.c and their headers, commit `56f7ae6`. Changed: the two clock dividers in `sd.c`, for our 25.2 MHz; long names read in `fat.c` (an addition machboot may want back). `console.h` and `usb.h` beside them are ours, stand-ins for the parts of machboot they would pull in; `fatw.c` (writing) is ours and new | `shell/fw/` |
| The USB host controller (five files), unchanged | Zeitlos's rtl/usb, commit `b62a74b` (machboot carries the same at `56f7ae6`, one fix older) | `shell/ext/zeitlos/usb/` |
| The USB stack: enumeration, hubs, keyboards, flash drives | machboot's fw/usb.c and usb.h, commit `56f7ae6`. **Forked**: game pads added, marked "mach65" in the file (an addition machboot or Zeitlos may want); the register accessors and the silent console are ours | `shell/fw/usb.c`, `usb.h` |
| The USB HID host (third-party, Apache 2.0) | Mach86's rtl/ext/usb_hid_host, commit `b06aa90`; one path changed ([third-party.md](third-party.md)) | `shell/ext/usb_hid_host/` |
| The 8 x 8 font (public domain) | Mach86's sw/font/font8x8.mem, commit `b06aa90` (from Zeitlos) | `roms/common/font8x8.mem` |

## Not code, but taken all the same

- From Mach86: the clean-room rule, a C model beside the gateware, the
  single-step tests as the first check of a processor, the gate-level
  run on the same bench, a document per subsystem, the PLL's
  loop-filter settings and how the DVI output cells are wired.
- From Mach86 and Zeitlos: 48 x 21/8 = 126 MHz as the proven DVI
  clock on these boards (the one-PLL display, `V=b`).

## Looked at, not copied

- Zeitlos's SDRAM controller (`sdram_kianv.v`): it answers when it is
  ready, and main memory here has to answer at a fixed time
  ([shell.md](shell.md)). From it: the SDRAM's clock is the fabric
  clock inverted on these boards.
- machboot's SoC (`mb_soc.v`, `mb_ram.v`, `mb_text.v`): how the core,
  its memory and the SPI master are wired, and the idea of the text
  cells. `shell/rtl/sh_iop.v` and `sh_text.v` are written for the
  pixel clock and for text over a machine's picture.
- Mach86's rtl/boards/lakritz.v: the USB hosts' 12 MHz from the
  board's 48.

## Notes for Zeitlos

- **Compressed instructions and a fetch buffer for zeitlos32**, as
  options ([zeitlos32-compressed.md](zeitlos32-compressed.md)).

- Its controller counts the refresh interval from each refresh it
  issues, after whatever it was doing: in our simulations it refreshes
  every 7.85 us on average, not 7.8. Harmless (the part's data is safe
  for far longer), but its own model of the DRAM would say so if it
  counted refreshes owed instead of the longest gap.
- The RTLIL round trip its Makefile does for DDR3 boards is needed
  here too (Yosys 0.69), for the same reason.
- Its USB documentation gives a poll slot's `changed` bit as
  write-one-to-clear; the gateware stores the bit as written (writing 1
  sets it). mach65's pad code writes 0 and reads it.
- `sim/usbdev.h` is a second device model at the wire, in C++ for
  Verilator, written apart from Zeitlos's: a boot keyboard and a pad
  with a report descriptor, at either speed.
