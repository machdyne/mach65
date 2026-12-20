# mach65 -- everything that needs no board.  `make help` says what there is.
CC65 ?=
CA65 := $(CC65)ca65
LD65 := $(CC65)ld65
CFLAGS := -O2 -Wall -Wextra
VFLAGS := -O2 -Wno-fatal -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-BLKSEQ -Irtl/cpu/m65 -Irtl/nes
VEC := build/vec

help:
	@echo "make check        every test below, in order"
	@echo "make check-docs   documents name files that exist"
	@echo "make check-model  the CPU model against the single-step tests (needs make vectors)"
	@echo "make check-m65    the CPU gateware against the same, and in lockstep with the model with interrupts"
	@echo "make check-model816  the 65816 model against its single-step tests (needs make vectors)"
	@echo "make check-m816   the 65816 gateware against the same, and in lockstep with its model"
	@echo "make check-testroms  other people's NES test programs on the model (needs make testroms)"
	@echo "make check-nes    the NES in gateware against the model: our cartridge, and the shorter test programs"
	@echo "make check-mem    the test bitstream's system running from SDRAM, against the model"
	@echo "make check-spc    the SPC700 (the SNES's sound processor): model and gateware against its single-step tests"
	@echo "make check-snes   the SNES: the SDRAM controller, the gateware against the model, the test bitstream's system"
	@echo "make check-iop    from the card to a game: the I/O processor, the menu, the loader"
	@echo "make check-zeitlos32  the I/O processor's core with compressed instructions: expander, Zeitlos's tests"
	@echo "make check-settings  the pads' settings: set up on the screen, kept on the card, read back, undone"
	@echo "make check-a2600  the Atari 2600: model against the fact sheets, gateware against model, from the card"
	@echo "make check-fatw   the firmware's FAT write code against card images, power cuts included"
	@echo "make check-catalog the menu's list of images against card images with long folders"
	@echo "make check-save   saves on the whole system: written, read back at the next power-on, written during play"
	@echo "make check-gate-iop   ... on the synthesised netlist (a quarter of an hour; not part of check)"
	@echo "make firmware     the I/O processor's firmware (clang, lld)"
	@echo "make check-nes-all   ... and all of them (an hour and more)"
	@echo "make check-sys    the test bitstream's system: display pins against the model, and the timing"
	@echo "make check-gate   the same system as Yosys synthesises it for the ECP5"
	@echo "make testroms     fetch other people's NES test programs (33 MB)"
	@echo "make vectors      fetch and pack the single-step tests (4.9 GB to fetch, 785 MB packed)"
	@echo "make check-maps   every mapper: a program of random writes, gateware against model, 60 frames each"
	@echo "make check-eeprom  Bandai's serial EEPROMs, model and gateware"
	@echo "make check-mausrun  Maus Run, our game: played by script on the model, and on the gateware"
	@echo "make roms         our test cartridges and Maus Run (needs cc65)"
	@echo "make -C boards nes-test BOARD=lakritz|mozart_ml2    bitstreams"

check: check-docs check-model check-m65 check-model816 check-m816 check-spc check-snes check-snes-save check-testroms check-nes check-maps check-eeprom check-mausrun check-sys check-pad check-mem check-fatw check-catalog check-iop check-save check-ddr3 check-usb check-settings check-a2600 check-zeitlos32 check-gate check-gate-a2600
	@echo "all passed"

check-docs:
	python3 tools/checkdocs.py

# ---- tables made by tools ----
model/nes_apu_tab.h rtl/nes/nes_apu_p.hex rtl/nes/nes_apu_t.hex: tools/mkapu.py
	python3 tools/mkapu.py model/nes_apu_tab.h rtl/nes/nes_apu_p.hex rtl/nes/nes_apu_t.hex
model/m65_dec.h rtl/cpu/m65/m65_dec.vh: tools/optab.py
	python3 tools/optab.py model/m65_dec.h rtl/cpu/m65/m65_dec.vh
build/nes_palette.hex: tools/mkpalette.py
	@mkdir -p build
	python3 tools/mkpalette.py $@

# ---- vectors ----
vectors:
	sh tools/fetch_vectors.sh

# ---- the 8-bit CPU ----
build/vectest: sim/vectest.c model/m65.c model/m65.h model/m65_dec.h
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ sim/vectest.c model/m65.c
check-model: build/vectest
	@test -d $(VEC)/nes6502 || { echo "no vectors: make vectors"; exit 1; }
	./build/vectest $(VEC)/nes6502/*.bin
	./build/vectest -d $(VEC)/6502/*.bin

build/vm65_%/m65_vec: rtl/cpu/m65/m65.v rtl/cpu/m65/m65_dec.vh sim/m65_vec.cpp
	verilator --cc --exe --build --public-flat-rw $(VFLAGS) -GDECIMAL=$* --Mdir build/vm65_$* -o m65_vec rtl/cpu/m65/m65.v sim/m65_vec.cpp >build/vm65_$*.log 2>&1 || { tail -20 build/vm65_$*.log; exit 1; }
build/vlock_%/m65_lock: rtl/cpu/m65/m65.v rtl/cpu/m65/m65_dec.vh sim/m65_lock.cpp model/m65.c model/m65.h
	verilator --cc --exe --build $(VFLAGS) -GDECIMAL=$* -CFLAGS "-DDEC=$*" --Mdir build/vlock_$* -o m65_lock rtl/cpu/m65/m65.v sim/m65_lock.cpp model/m65.c >build/vlock_$*.log 2>&1 || { tail -20 build/vlock_$*.log; exit 1; }
# ---- the 65816 ----
M816_SRC := rtl/cpu/m816/m816.v rtl/cpu/m816/m816_uc.vh
rtl/cpu/m816/m816_uc.vh: tools/m816uc.py
	python3 tools/m816uc.py $@
build/vec816: sim/vec816.c model/m816.c model/m816.h
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ sim/vec816.c model/m816.c
check-model816: build/vec816
	@test -d $(VEC)/65816 || { echo "no vectors: make vectors"; exit 1; }
	./build/vec816 $(VEC)/65816/*.bin
build/vm816/m816_vec: $(M816_SRC) sim/m816_vec.cpp
	verilator --cc --exe --build --public-flat-rw $(VFLAGS) -Irtl/cpu/m816 --Mdir build/vm816 -o m816_vec rtl/cpu/m816/m816.v sim/m816_vec.cpp >build/vm816.log 2>&1 || { tail -20 build/vm816.log; exit 1; }
build/vlock816/m816_lock: $(M816_SRC) sim/m816_lock.cpp model/m816.c model/m816.h
	verilator --cc --exe --build $(VFLAGS) -Irtl/cpu/m816 --Mdir build/vlock816 -o m816_lock rtl/cpu/m816/m816.v sim/m816_lock.cpp model/m816.c >build/vlock816.log 2>&1 || { tail -20 build/vlock816.log; exit 1; }
# the SPC700 (the SNES's sound processor): model and gateware against SST-SPC
build/vecspc: sim/vecspc.c model/spc700.c model/spc700.h
	@mkdir -p build
	$(CC) -O2 -Wall -Wextra -o $@ sim/vecspc.c model/spc700.c
rtl/apu/spc700_uc.vh: tools/spcuc.py
	python3 tools/spcuc.py $@
# our boot program for the sound processor (kept in the repository, as the microcode is)
model/snes_gauss.h rtl/apu/dsp_gauss.vh: tools/mkgauss.py
	python3 tools/mkgauss.py model/snes_gauss.h rtl/apu/dsp_gauss.vh
model/spc_ipl.h rtl/apu/spc_ipl.vh: tools/mkipl.py
	python3 tools/mkipl.py model/spc_ipl.h rtl/apu/spc_ipl.vh
build/vspc/spc700_vec: rtl/apu/spc700.v rtl/apu/spc700_uc.vh sim/spc700_vec.cpp
	verilator --cc --exe --build --public-flat-rw $(VFLAGS) -Irtl/apu --top-module spc700 --Mdir build/vspc -o spc700_vec rtl/apu/spc700.v sim/spc700_vec.cpp >build/vspc.log 2>&1 || { tail -20 build/vspc.log; exit 1; }
check-spc: build/vecspc build/vspc/spc700_vec
	@test -d $(VEC)/spc700 || { echo "no vectors: make vectors"; exit 1; }
	./build/vecspc $(VEC)/spc700/*.bin
	./build/vspc/spc700_vec $(VEC)/spc700/*.bin
	./build/vspc/spc700_vec -r $(VEC)/spc700/*.bin
check-m816: build/vm816/m816_vec build/vlock816/m816_lock
	@test -d $(VEC)/65816 || { echo "no vectors: make vectors"; exit 1; }
	./build/vm816/m816_vec $(VEC)/65816/*.bin
	./build/vlock816/m816_lock 30 600000

check-m65: build/vm65_0/m65_vec build/vm65_1/m65_vec build/vlock_0/m65_lock build/vlock_1/m65_lock
	@test -d $(VEC)/nes6502 || { echo "no vectors: make vectors"; exit 1; }
	./build/vm65_0/m65_vec $(VEC)/nes6502/*.bin
	./build/vm65_1/m65_vec $(VEC)/6502/*.bin
	./build/vlock_0/m65_lock 30 300000
	./build/vlock_1/m65_lock 30 300000

# ---- our ROMs ----
roms: build/roms/mach65-snes-test.sfc build/roms/mach65-snes-m7.sfc build/roms/mach65-snes-test.hex build/roms/mausrun.nes build/roms/mach65-test.nes build/roms/mach65-savetest.nes build/roms/mach65-memtest.nes build/roms/mach65-a2600-test.a26 build/a2600_palette.hex build/roms/nes-test-prg.hex build/nes_palette.hex
build/roms/test.chr: tools/mkchr.py roms/common/font8x8.mem
	@mkdir -p build/roms
	python3 tools/mkchr.py roms/common/font8x8.mem $@
build/roms/mach65-test.nes: roms/nes/test/test.s roms/nes/test/nrom.cfg build/roms/test.chr
	$(CA65) -o build/roms/nes-test.o --bin-include-dir build/roms roms/nes/test/test.s
	$(LD65) -C roms/nes/test/nrom.cfg -o $@ build/roms/nes-test.o
build/roms/mach65-savetest.nes: roms/nes/savetest/save.s roms/nes/test/nrom.cfg build/roms/test.chr
	$(CA65) -o build/roms/nes-savetest.o --bin-include-dir build/roms roms/nes/savetest/save.s
	$(LD65) -C roms/nes/test/nrom.cfg -o $@ build/roms/nes-savetest.o
build/roms/mach65-memtest.nes: roms/nes/memtest/memtest.s roms/nes/memtest/memtest.cfg build/roms/test.chr
	$(CA65) -o build/roms/nes-memtest.o --bin-include-dir build/roms roms/nes/memtest/memtest.s
	$(LD65) -C roms/nes/memtest/memtest.cfg -o $@ build/roms/nes-memtest.o
# Maus Run, the game (roms/nes/mausrun: its own Makefile)
MAUSRUN_SRC := $(wildcard roms/nes/mausrun/src/*) $(wildcard roms/nes/mausrun/data/*.zsp) $(wildcard roms/nes/mausrun/data/levels/*) roms/nes/mausrun/tools/mrconv.py roms/nes/mausrun/mausrun.cfg roms/nes/mausrun/Makefile
build/roms/mausrun.nes: $(MAUSRUN_SRC) build/nes_palette.hex roms/common/font8x8.mem
	$(MAKE) -C roms/nes/mausrun O=../../../build/roms/mausrun CC65=$(CC65)
	cp build/roms/mausrun/mausrun.nes $@
build/roms/nes-test-prg.hex: build/roms/mach65-test.nes tools/nes2hex.py
	python3 tools/nes2hex.py $< build/roms/nes-test-prg.hex build/roms/nes-test-chr.hex
# the SNES test cartridge (32 KB, LoROM), and as hex for block RAM
build/roms/snes-bg.bin: tools/mksnesfont.py roms/common/font8x8.mem
	@mkdir -p build/roms
	python3 tools/mksnesfont.py roms/common/font8x8.mem build/roms/snes-bg.bin build/roms/snes-obj.bin
build/roms/snes-spc.bin: tools/mkspctest.py
	@mkdir -p build/roms
	python3 tools/mkspctest.py $@
build/roms/mach65-snes-test.sfc: roms/snes/test/test.s roms/snes/test/lorom.cfg build/roms/snes-bg.bin build/roms/snes-spc.bin tools/snesck.py
	$(CA65) -o build/roms/snes-test.o --bin-include-dir build/roms roms/snes/test/test.s
	$(LD65) -C roms/snes/test/lorom.cfg -o $@ build/roms/snes-test.o
	python3 tools/snesck.py $@
build/roms/mach65-snes-m7.sfc: roms/snes/m7/m7.s roms/snes/test/lorom.cfg tools/snesck.py
	@mkdir -p build/roms
	$(CA65) -o build/roms/snes-m7.o roms/snes/m7/m7.s
	$(LD65) -C roms/snes/test/lorom.cfg -o $@ build/roms/snes-m7.o
	python3 tools/snesck.py $@
build/roms/mach65-snes-test.hex: build/roms/mach65-snes-test.sfc
	python3 -c "import sys; d = open(sys.argv[1], 'rb').read(); open(sys.argv[2], 'w').write(''.join('%02x\\n' % b for b in d))" $< $@

# ---- the SNES ----
SNES_RTL := rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v rtl/apu/spc700_uc.vh rtl/apu/spc_ipl.vh rtl/apu/dsp_gauss.vh $(M816_SRC)
SNES_MODEL := model/snes.c model/snes_ppu.c model/snes.h model/m816.c model/m816.h model/snes_apu.c model/snes_apu.h model/snes_dsp.c model/snes_dsp.h model/snes_gauss.h model/spc700.c model/spc700.h model/spc_ipl.h
build/snesrun: sim/snesrun.c $(SNES_MODEL)
	@mkdir -p build
	$(CC) -O2 -Wall -Wextra -o $@ sim/snesrun.c model/snes.c model/snes_ppu.c model/m816.c model/snes_apu.c model/snes_dsp.c model/spc700.c
build/vsdram2x/sdram2x_tb: shell/rtl/sh_sdram2x.v sim/sdram2x_tb.cpp sim/sdram2x_part.h
	verilator --cc --exe --build $(VFLAGS) --top-module sh_sdram2x --Mdir build/vsdram2x -o sdram2x_tb shell/rtl/sh_sdram2x.v sim/sdram2x_tb.cpp >build/vsdram2x.log 2>&1 || { tail -20 build/vsdram2x.log; exit 1; }
build/vsdram2x0/sdram2x_tb: shell/rtl/sh_sdram2x.v sim/sdram2x_tb.cpp sim/sdram2x_part.h
	verilator --cc --exe --build $(VFLAGS) -GCAPTURE_NEG=0 --top-module sh_sdram2x --Mdir build/vsdram2x0 -o sdram2x_tb shell/rtl/sh_sdram2x.v sim/sdram2x_tb.cpp >build/vsdram2x0.log 2>&1 || { tail -20 build/vsdram2x0.log; exit 1; }
build/vsnes/snes_tb: $(SNES_RTL) $(SNES_MODEL) sim/snes_tb.cpp
	verilator --cc --exe --build $(VFLAGS) -Irtl/cpu/m816 -Irtl/apu --top-module snes --Mdir build/vsnes -o snes_tb rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v rtl/cpu/m816/m816.v sim/snes_tb.cpp model/snes.c model/snes_ppu.c model/m816.c model/snes_apu.c model/snes_dsp.c model/spc700.c >build/vsnes.log 2>&1 || { tail -20 build/vsnes.log; exit 1; }
build/vsnessys/snes_sys_tb: $(SNES_RTL) $(SNES_MODEL) boards/snes_test/snes_sys.v shell/rtl/sh_sdram2x.v shell/rtl/sh_audio_st.v shell/rtl/sh_dotclk.v sim/snes_sys_tb.cpp sim/sdram2x_part.h
	verilator --cc --exe --build $(VFLAGS) -Irtl/cpu/m816 -Irtl/apu --top-module snes_sys --Mdir build/vsnessys -o snes_sys_tb boards/snes_test/snes_sys.v rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v rtl/cpu/m816/m816.v shell/rtl/sh_sdram2x.v shell/rtl/sh_audio_st.v shell/rtl/sh_dotclk.v sim/snes_sys_tb.cpp model/snes.c model/snes_ppu.c model/m816.c model/snes_apu.c model/snes_dsp.c model/spc700.c >build/vsnessys.log 2>&1 || { tail -20 build/vsnessys.log; exit 1; }
SNES_IOP_RTL := boards/snes/snes_sys.v rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v rtl/cpu/m816/m816.v \
       shell/rtl/sh_sdram2x.v shell/rtl/sh_audio_st.v shell/rtl/sh_dotclk.v shell/rtl/sh_iop.v shell/rtl/sh_text.v shell/rtl/sh_video15.v shell/ext/mach86/m86_dvi.v \
       shell/ext/zeitlos/zeitlos32.v shell/ext/zeitlos/zeitlos32_alu.v shell/ext/zeitlos/zeitlos32_decode.v shell/ext/zeitlos/zeitlos32_lsu.v \
       shell/ext/zeitlos/zeitlos32_muldiv.v shell/ext/zeitlos/zeitlos32_cexp.v shell/ext/zeitlos/spim.v
build/vsnesiop/snes_iop_tb: $(SNES_IOP_RTL) $(SNES_MODEL) sim/snes_iop_tb.cpp sim/sdram2x_part.h sim/sdcard_model.h
	verilator --cc --exe --build $(VFLAGS) -Irtl/cpu/m816 -Irtl/apu -Ishell/ext/zeitlos --top-module snes_sys --Mdir build/vsnesiop -o snes_iop_tb $(SNES_IOP_RTL) sim/snes_iop_tb.cpp model/snes.c model/snes_ppu.c model/m816.c model/snes_apu.c model/snes_dsp.c model/spc700.c >build/vsnesiop.log 2>&1 || { tail -20 build/vsnesiop.log; exit 1; }
# the controller alone, both capture edges; the machine against the model, 120 frames
# with a pad held (B, up, X), the sound processor's cycles too; the test bitstream's
# system with its SDRAM, 90 frames (past the sound program's loading); the whole SNES system
# from the card: the firmware's menu, Start, the image loaded, then the machine against the model
check-snes: roms firmware build/snesrun build/vsdram2x/sdram2x_tb build/vsdram2x0/sdram2x_tb build/vsnes/snes_tb build/vsnessys/snes_sys_tb build/vsnesiop/snes_iop_tb
	./build/vsdram2x/sdram2x_tb 300000
	./build/vsdram2x0/sdram2x_tb 100000
	./build/vsnes/snes_tb -f 120 -p 8840 build/roms/mach65-snes-test.sfc
	./build/vsnes/snes_tb -f 480 build/roms/mach65-snes-m7.sfc
	./build/vsnessys/snes_sys_tb -f 90 -p 8840 build/roms/mach65-snes-test.sfc
	python3 tools/mkfatimg.py build/cardsnes.img -d SNES "MACH65 SNES TEST.SFC=build/roms/mach65-snes-test.sfc"
	./build/vsnesiop/snes_iop_tb build/cardsnes.img build/roms/mach65-snes-test.sfc -f 90 -p 8840

# ---- the NES ----
NES_RTL := rtl/nes/nes.v rtl/nes/nes_cart.v rtl/nes/nes_mmc5.v rtl/nes/nes_eeprom.v rtl/nes/nes_ppu.v rtl/nes/nes_apu.v rtl/cpu/m65/m65.v
NES_MODEL := model/nes.c model/nes_apu.c model/m65.c
NES_MODEL_H := model/nes.h model/nes_apu.h model/nes_cart.h
TESTROMS ?= build/testroms
build/nesrun: sim/nesrun.c $(NES_MODEL) $(NES_MODEL_H)
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ sim/nesrun.c $(NES_MODEL)
build/nestest: sim/nestest.c $(NES_MODEL) $(NES_MODEL_H)
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ sim/nestest.c $(NES_MODEL)
# the gateware's bench, built with the patterns in ROM (0) and in RAM (1); with 16 KB of pattern RAM (mapper 13)
build/vnes/nes_tb: $(NES_RTL) rtl/cpu/m65/m65_dec.vh sim/nes_tb.cpp $(NES_MODEL) $(NES_MODEL_H)
	verilator --cc --exe --build $(VFLAGS) -GCHR16=1 --top-module nes --Mdir build/vnes -o nes_tb $(NES_RTL) sim/nes_tb.cpp $(NES_MODEL) >build/vnes.log 2>&1 || { tail -20 build/vnes.log; exit 1; }

# ---- the Atari 2600 ----
A26_MODEL := model/a2600.c model/m65.c
A26_RTL := rtl/a2600/a2600.v rtl/a2600/a26_tia.v rtl/a2600/a26_riot.v rtl/a2600/a26_cart.v rtl/cpu/m65/m65.v
build/a26_facts: sim/a26_facts.c $(A26_MODEL) model/a2600.h model/a26_board.h
	@mkdir -p build
	$(CC) -O1 -Wall -Wextra -o $@ sim/a26_facts.c $(A26_MODEL)
build/va2600/a2600_tb: $(A26_RTL) rtl/cpu/m65/m65_dec.vh sim/a2600_tb.cpp $(A26_MODEL) model/a2600.h model/a26_board.h
	verilator --cc --exe --build $(VFLAGS) --top-module a2600 --Mdir build/va2600 -o a2600_tb $(A26_RTL) sim/a2600_tb.cpp $(A26_MODEL) >build/va2600.log 2>&1 || { tail -20 build/va2600.log; exit 1; }
# ... the same machine as Yosys synthesises it, against the model
build/gate26/obj/a2600_gate: $(A26_RTL) sim/a2600_tb.cpp $(A26_MODEL) model/a2600.h model/a26_board.h
	@mkdir -p build/gate26
	yosys -q -l build/gate26/yosys.log -p "read_verilog -Irtl/cpu/m65 $(A26_RTL); synth_ecp5 -top a2600; write_verilog -noattr build/gate26/a2600_syn.v"
	@! grep -i "conflict" build/gate26/yosys.log
	python3 shell/ext/mach86/tools/ecp5_bram_sim.py build/gate26/bram_sim.v
	awk '/^module DP16KD\(/{skip=1} skip&&/^endmodule/{skip=0; next} !skip' $(ECP5DAT)/cells_sim.v | grep -v "^(\* blackbox \*)" > build/gate26/cells.v
	verilator --cc --exe --build $(VFLAGS) $(GATE_WNO) --top-module a2600 -I$(ECP5DAT) --Mdir build/gate26/obj -o a2600_gate \
	    build/gate26/a2600_syn.v build/gate26/cells.v build/gate26/bram_sim.v sim/gate_cells.v sim/a2600_tb.cpp $(A26_MODEL) >build/gate26/verilator.log 2>&1 || { tail -20 build/gate26/verilator.log; exit 1; }
build/a2600_palette.hex: tools/mka26pal.py
	@mkdir -p build
	python3 tools/mka26pal.py $@
build/roms/mach65-a2600-test.a26: roms/a2600/test/test.s roms/a2600/test/a26.cfg
	@mkdir -p build/roms
	$(CA65) -o build/roms/a26-test.o roms/a2600/test/test.s
	$(LD65) -C roms/a2600/test/a26.cfg -o $@ build/roms/a26-test.o

# the 2600's random stress program: 2K and 4K, and from the 4K build one image for each banked board
A26S := build/roms/a26s
build/roms/stress-4k.a26: roms/a2600/stress/stress.s roms/a2600/stress/4k.cfg roms/a2600/stress/2k.cfg roms/a2600/stress/4khi.cfg tools/a26stress.py
	@mkdir -p build/roms
	$(CA65) -o $(A26S)-4k.o roms/a2600/stress/stress.s
	$(LD65) -C roms/a2600/stress/4k.cfg -o $@ $(A26S)-4k.o
	$(LD65) -C roms/a2600/stress/2k.cfg -o build/roms/stress-2k.a26 $(A26S)-4k.o
	$(LD65) -C roms/a2600/stress/4khi.cfg -o build/roms/stress-4khi.bin $(A26S)-4k.o
	python3 tools/a26stress.py $@ build/roms build/roms/stress-4khi.bin
# each with its board named (the stress program is not what the guess is for)
A26_STRESS := 2k:2K 4k:4K f8:F8 f6:F6 f4:F4 f8sc:F8SC f6sc:F6SC f4sc:F4SC fa:FA e0:E0 e7:E7 3f:3F 3f32:3F f0:F0

# The 2600 (docs/a2600.md): the model against the fact sheets' worked examples; the gateware against
# the model, every bus cycle, colour clock and sound level, on the test cartridge and the stress
# program on every board; the whole system from the card (the firmware's board rule on four images,
# the menu and back), on SDRAM and on DDR3.
build/a26board_host: sim/a26board_host.c model/a26_board.h
	$(CC) -O1 -g -Wall -Wextra -Imodel -o $@ sim/a26board_host.c
check-a2600: build/a26board_host build/a26_facts build/va2600/a2600_tb build/viop26/iop_tb build/viopd26/iop_tb roms firmware build/roms/stress-4k.a26
	./build/a26board_host
	./build/a26_facts
	./build/va2600/a2600_tb -f 60 build/roms/mach65-a2600-test.a26 | tee build/a26.log; grep -q "every one equal" build/a26.log
	for s in $(A26_STRESS); do ./build/va2600/a2600_tb -f 30 -b $${s#*:} build/roms/stress-$${s%:*}.a26 | tee build/a26.log; grep -q "every one equal" build/a26.log || exit 1; done
	python3 tools/mkfatimg.py build/card26.img -d A2600 TEST.A26=build/roms/mach65-a2600-test.a26 \
	    "Stress F8 with a Superchip.a26=build/roms/stress-f8sc.a26" "Stress FA.bin=build/roms/stress-fa.a26" "Stress 2K.A26=build/roms/stress-2k.a26"
	./build/viop26/iop_tb build/card26.img build/roms/mach65-a2600-test.a26 -n 3 -f 30 -m
	./build/viop26/iop_tb build/card26.img build/roms/stress-f8sc.a26 -n 1 -f 10
	./build/viop26/iop_tb build/card26.img build/roms/stress-fa.a26 -n 2 -f 10
	./build/viop26/iop_tb build/card26.img build/roms/stress-2k.a26 -n 0 -f 10
	./build/viopd26/iop_tb build/card26.img build/roms/mach65-a2600-test.a26 -n 3 -f 10 -m
	python3 tools/mkfatimg.py build/card26B.img -t 32 -d A2600 "Stress F0.a26=build/roms/stress-f0.a26" "Stress [3F].a26=build/roms/stress-3f32.a26" \
	    "Stress [E0].a26=build/roms/stress-e0.a26" "Stress [E7].bin=build/roms/stress-e7.a26" TEST.A26=build/roms/mach65-a2600-test.a26
	./build/viop26/iop_tb build/card26B.img build/roms/stress-f0.a26 -n 0 -f 8
	./build/viop26/iop_tb build/card26B.img build/roms/stress-3f32.a26 -n 1 -f 8 -b 3F
	./build/viop26/iop_tb build/card26B.img build/roms/stress-e0.a26 -n 2 -f 8 -b E0
	./build/viopd26/iop_tb build/card26B.img build/roms/stress-e7.a26 -n 3 -f 8 -b E7
	python3 tools/mkfatimg.py build/card26P.img -t 32 -d A2600 TEST.A26=build/roms/mach65-a2600-test.a26
	./build/viop26/iop_tb build/card26P.img build/roms/mach65-a2600-test.a26 -f 10 -P -w build/card26Q.img
	python3 tools/fatcheck.py build/card26Q.img -x '\SYS\MACH65\PADS.CFG' build/pads26.cfg
	python3 tools/padscfg.py build/pads26.cfg | tee build/pads26.txt
	grep -qx "1235:0002 machine 2: A=00000010 B=00000000 Select=00000040 Start=00000001 Up=04000000 Down=00020000 Left=01000000 Right=00080000" build/pads26.txt
	grep -qx "0000:0000 machine 2: A=00000003 B=00000000 Select=00000000 Start=00000000 Up=00000000 Down=00000000 Left=00000000 Right=00000000" build/pads26.txt
	./build/viop26/iop_tb build/card26Q.img build/roms/mach65-a2600-test.a26 -f 10 -Q
# ... and the machine as synthesised, on the test cartridge
check-gate-a2600: build/gate26/obj/a2600_gate
	./build/gate26/obj/a2600_gate -f 10 build/roms/mach65-a2600-test.a26 | tee build/a26.log; grep -q "every one equal" build/a26.log

check-testroms: build/nestest
	@test -d $(TESTROMS) || { echo "no test programs: make testroms"; exit 1; }
	./build/nestest -f 3000 $$(grep -v "^#" tests/nes-testroms.txt | sed "s|^|$(TESTROMS)/|") > build/testroms.out || { grep -v "^PASS" build/testroms.out; exit 1; }
	@tail -1 build/testroms.out
# the gateware against the model: our cartridge, and the shorter of the test programs
check-nes: build/vnes/nes_tb roms
	./build/vnes/nes_tb -f 300 -p a5 build/roms/mach65-test.nes
	@test -d $(TESTROMS) || { echo "no test programs: make testroms"; exit 1; }
	./build/vnes/nes_tb -t -f 900 $$(grep -v "^#" tests/nes-testroms-gate.txt | sed "s|^|$(TESTROMS)/|") > build/nes_tb_1.out || { grep -v "^same, PASS" build/nes_tb_1.out; exit 1; }
	@tail -1 build/nes_tb_1.out
# Every mapper: images made from one program (roms/nes/mapstress), gateware against model
build/roms/mapstress.bin: roms/nes/mapstress/mapstress.s roms/nes/mapstress/mapstress.cfg
	@mkdir -p build/roms
	$(CA65) -o build/roms/mapstress.o roms/nes/mapstress/mapstress.s
	$(LD65) -C roms/nes/mapstress/mapstress.cfg -o $@ build/roms/mapstress.o
build/roms/maps/list.txt: build/roms/mapstress.bin tools/nesmaps.py
	@mkdir -p build/roms/maps
	python3 tools/nesmaps.py $< build/roms/maps > $@
check-maps: build/vnes/nes_tb build/roms/maps/list.txt
	./build/vnes/nes_tb -f 60 $$(cat build/roms/maps/list.txt) > build/maps.out || { grep -v "^same" build/maps.out | tail -20; exit 1; }
	@tail -1 build/maps.out
# Maus Run: by script on the model, then on the gateware in lockstep with
# the model, running right with A held from power-on (PLAY, then jumping)
check-mausrun: build/nesrun build/vnes/nes_tb build/roms/mausrun.nes
	python3 tools/mausrun_check.py build/nesrun build/roms/mausrun.nes build/roms/mausrun/mausrun.lbl
	./build/vnes/nes_tb -f 900 -p 81 build/roms/mausrun.nes
# ... and all of them (an hour and more)
check-nes-all: build/vnes/nes_tb
	./build/vnes/nes_tb -t -f 3000 $$(grep -v "^#" tests/nes-testroms.txt | sed "s|^|$(TESTROMS)/|") > build/nes_tb_2.out || { grep -v "^same, PASS" build/nes_tb_2.out; exit 1; }
	@tail -1 build/nes_tb_2.out
testroms:
	sh tools/fetch_testroms.sh

SYS_RTL := boards/nes_test/nes_test.v $(NES_RTL) shell/rtl/sh_dotclk.v shell/rtl/sh_video.v shell/rtl/sh_audio.v shell/ext/mach86/m86_dvi.v
build/vsys/sys_tb: $(SYS_RTL) sim/sys_tb.cpp $(NES_MODEL) model/nes.h
	verilator --cc --exe --build $(VFLAGS) --top-module nes_test --Mdir build/vsys -o sys_tb $(SYS_RTL) sim/sys_tb.cpp $(NES_MODEL) >build/vsys.log 2>&1 || { tail -20 build/vsys.log; exit 1; }
check-sys: build/vsys/sys_tb roms
	./build/vsys/sys_tb build/roms/mach65-test.nes 120

# ---- the same system as synthesised for the ECP5 ----
ECP5DAT = $(shell yosys-config --datdir)/ecp5
GATE_WNO := -Wno-UNUSED -Wno-CASEOVERLAP -Wno-UNOPTFLAT -Wno-LATCH -Wno-MULTIDRIVEN -Wno-PINMISSING -Wno-IMPLICIT \
            -Wno-TIMESCALEMOD -Wno-INITIALDLY -Wno-COMBDLY -Wno-STMTDLY -Wno-MODDUP -Wno-DECLFILENAME -Wno-BLKANDNBLK -Wno-SELRANGE
build/gate/obj/sys_gate: $(SYS_RTL) sim/sys_tb.cpp $(NES_MODEL) model/nes.h roms
	@mkdir -p build/gate
	yosys -q -l build/gate/yosys.log -p "read_verilog -Irtl/cpu/m65 $(SYS_RTL); synth_ecp5 -top nes_test; write_verilog -noattr build/gate/nes_test_syn.v"
	@! grep -i "conflict" build/gate/yosys.log
	@! grep -q "DATA_WIDTH_[AB](32'd36)" build/gate/nes_test_syn.v || { echo "a block RAM in its 36-bit mode: the model has none (docs/verification.md)"; exit 1; }
	python3 shell/ext/mach86/tools/ecp5_bram_sim.py build/gate/bram_sim.v
	awk '/^module DP16KD\(/{skip=1} skip&&/^endmodule/{skip=0; next} !skip' $(ECP5DAT)/cells_sim.v | grep -v "^(\* blackbox \*)" > build/gate/cells.v
	verilator --cc --exe --build $(VFLAGS) $(GATE_WNO) --top-module nes_test -I$(ECP5DAT) --Mdir build/gate/obj -o sys_gate \
	    build/gate/nes_test_syn.v build/gate/cells.v build/gate/bram_sim.v sim/sys_tb.cpp $(NES_MODEL) >build/gate/verilator.log 2>&1 || { tail -20 build/gate/verilator.log; exit 1; }
check-gate: build/gate/obj/sys_gate
	./build/gate/obj/sys_gate build/roms/mach65-test.nes 110

# ---- zeitlos32 with compressed instructions (mach65's fork, for Zeitlos: docs/reuse.md) ----
# The expander on every 16-bit parcel against LLVM's tables (and the random generator's table
# against it); then Zeitlos's own test suite (shell/ext/zeitlos/tests, with the additions) on a
# copy, with the option off and on: the directed tests at four latency profiles, random programs,
# random programs in part compressed at three latencies; the same with the fetch buffer. Uses LLVM's
# assembler and linker.
Z32 := shell/ext/zeitlos
Z32T := build/z32tests
Z32RTL := $(abspath $(Z32)/zeitlos32.v $(Z32)/zeitlos32_decode.v $(Z32)/zeitlos32_alu.v $(Z32)/zeitlos32_lsu.v $(Z32)/zeitlos32_muldiv.v $(Z32)/zeitlos32_cexp.v)
Z32MK = $(MAKE) -s -C $(Z32T) "AS=clang --target=riscv32-unknown-elf -c -x assembler -mno-relax" LD=ld.lld OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump "RTL=$(Z32RTL)"
check-zeitlos32:
	@mkdir -p build
	iverilog -o build/cexp_all sim/zeitlos32c/cexp_all.v $(Z32)/zeitlos32_cexp.v
	vvp -n build/cexp_all > build/cexp_all.txt
	python3 sim/zeitlos32c/cexp_check.py build/cexp_all.txt $(Z32)/tests
	rm -rf $(Z32T); cp -r $(Z32)/tests $(Z32T)
	$(Z32MK) COMPRESSED=0 run random
	$(Z32MK) clean
	$(Z32MK) COMPRESSED=1 run random
	$(Z32MK) COMPRESSED=1 RVC=0.8 random
	$(Z32MK) COMPRESSED=1 RVC=0.8 RLAT=rand1 random
	$(Z32MK) COMPRESSED=1 RVC=1 RLAT=lat12 random
	$(Z32MK) clean
	$(Z32MK) COMPRESSED=1 FETCHBUF=1 run random
	$(Z32MK) COMPRESSED=1 FETCHBUF=1 RVC=0.8 random
	$(Z32MK) COMPRESSED=1 FETCHBUF=1 RVC=0.8 RLAT=rand1 random
	$(Z32MK) COMPRESSED=1 FETCHBUF=1 RVC=1 RLAT=lat12 random

# ... and the core with the option off proven equivalent to Zeitlos's (the original from machboot's
# tree, given as Z32ORIG; about fifteen minutes)
Z32ORIG ?= ../repos/machboot/rtl/cpu/zeitlos32/zeitlos32.v
check-zeitlos32-equiv:
	@test -f $(Z32ORIG) || { echo "the original zeitlos32.v: make check-zeitlos32-equiv Z32ORIG=path"; exit 1; }
	@mkdir -p build
	sed 's/module zeitlos32_wb/module gold/' $(Z32ORIG) > build/z32_gold.v
	sed 's/module zeitlos32_wb/module gate/' $(Z32)/zeitlos32.v > build/z32_gate.v
	yosys -q -l build/z32_equiv.log -p "read_verilog build/z32_gold.v build/z32_gate.v $(filter-out %/zeitlos32.v,$(Z32RTL)); chparam -set ENABLE_COMPRESSED 0 -set ENABLE_FETCH_BUFFER 0 gate; hierarchy -check; proc; flatten; opt_clean; memory; opt -fast; equiv_make gold gate equiv; hierarchy -top equiv; async2sync; equiv_simple -seq 5; equiv_induct -seq 5; equiv_status -assert"
	grep "Equivalence successfully proven" build/z32_equiv.log

# ---- the I/O processor's firmware (shell/fw): RISC-V, RV32IMC ----
# clang and lld by default; a RISC-V gcc should do as well (untried):
#   make FW_CC="riscv64-unknown-elf-gcc" FW_LD=riscv64-unknown-elf-ld FW_OBJCOPY=riscv64-unknown-elf-objcopy
FW_CC ?= clang --target=riscv32-unknown-elf
FW_LD ?= ld.lld
FW_OBJCOPY ?= llvm-objcopy
FW_FLAGS := -march=rv32imc -mabi=ilp32 -Os -ffreestanding -fno-builtin -nostdlib -Wall -Wextra -ffunction-sections -fdata-sections
FW_SRC := shell/fw/start.S shell/fw/main.c shell/fw/sd.c shell/fw/fat.c shell/fw/fatw.c shell/fw/lib.c \
          shell/fw/usb.c shell/fw/hidpad.c shell/fw/pads.c shell/fw/settings.c shell/fw/catalog.c
firmware: build/fw/iop.hex build/fw/iop-ddr3.hex build/fw/iop-a2600.hex build/fw/iop-a2600-ddr3.hex build/fw/iop-snes.hex build/font8x8.hex
# one firmware a kind of main memory: iop.hex (SDRAM), iop-ddr3.hex
FW_DEPS := $(FW_SRC) $(wildcard shell/fw/*.h) shell/fw/link.ld tools/bin2hex32.py
FW_OBJS := start.o main.o sd.o fat.o fatw.o lib.o
build/fw/iop.hex: $(FW_DEPS) shell/fw/mem_sdram.c
	sh tools/fwbuild.sh sdram $@ "$(FW_CC) $(FW_FLAGS)" "$(FW_LD)" "$(FW_OBJCOPY)" $(FW_SRC)
build/fw/iop-ddr3.hex: $(FW_DEPS) shell/fw/mem_ddr3.c
	sh tools/fwbuild.sh ddr3 $@ "$(FW_CC) $(FW_FLAGS)" "$(FW_LD)" "$(FW_OBJCOPY)" $(FW_SRC)
build/fw/iop-a2600.hex: $(FW_DEPS) shell/fw/mem_sdram.c
	sh tools/fwbuild.sh sdram:a2600 $@ "$(FW_CC) $(FW_FLAGS) -DMACHINE_A2600" "$(FW_LD)" "$(FW_OBJCOPY)" $(FW_SRC)
build/fw/iop-a2600-ddr3.hex: $(FW_DEPS) shell/fw/mem_ddr3.c
	sh tools/fwbuild.sh ddr3:a2600 $@ "$(FW_CC) $(FW_FLAGS) -DMACHINE_A2600" "$(FW_LD)" "$(FW_OBJCOPY)" $(FW_SRC)
# the SNES's: its list shorter (512 images), for a smaller memory (boards/snes)
build/fw/iop-snes.hex: $(FW_DEPS) shell/fw/mem_sdram.c shell/fw/usb_none.c
	FW_KB=40 sh tools/fwbuild.sh sdram:snes $@ "$(FW_CC) $(FW_FLAGS) -DMACHINE_SNES -DCAT_MAX=512 -DSTACK_TOP=0xa000" "$(FW_LD)" "$(FW_OBJCOPY)" $(subst shell/fw/usb.c,shell/fw/usb_none.c,$(FW_SRC))
build/font8x8.hex: roms/common/font8x8.mem tools/mkfont.py
	@mkdir -p build
	python3 tools/mkfont.py $< $@

# ---- the whole system, from the card to a running game ----
IOP_RTL := boards/nes/nes_sys.v $(NES_RTL) shell/rtl/sh_dotclk.v shell/rtl/sh_video.v shell/rtl/sh_audio.v shell/rtl/sh_sdram.v \
           shell/rtl/sh_iop.v shell/rtl/sh_text.v shell/rtl/sh_usb.v shell/ext/mach86/m86_dvi.v \
           $(addprefix shell/ext/zeitlos/usb/,usb_host.v usb_port.v usb_sie.v usb_xact.v usb_hid_compat.v) \
           shell/ext/zeitlos/zeitlos32.v shell/ext/zeitlos/zeitlos32_alu.v shell/ext/zeitlos/zeitlos32_decode.v \
           shell/ext/zeitlos/zeitlos32_lsu.v shell/ext/zeitlos/zeitlos32_muldiv.v shell/ext/zeitlos/zeitlos32_cexp.v shell/ext/zeitlos/spim.v
build/viop/iop_tb: $(IOP_RTL) sim/iop_tb.cpp sim/sdram_model.h sim/usbdev.h $(NES_MODEL) model/nes.h
	verilator --cc --exe --build $(VFLAGS) -Wno-UNOPTFLAT -Wno-CASEOVERLAP -Wno-UNSIGNED -Wno-CMPCONST --pins-inout-enables --top-module nes_sys --Mdir build/viop -o iop_tb $(IOP_RTL) sim/iop_tb.cpp $(NES_MODEL) >build/viop.log 2>&1 || { tail -20 build/viop.log; exit 1; }

# the 2600's system, the same bench built for it
IOP26_RTL := boards/a2600/a2600_sys.v $(A26_RTL) $(filter-out boards/nes/nes_sys.v $(NES_RTL),$(IOP_RTL))
build/viop26/iop_tb: $(IOP26_RTL) sim/iop_tb.cpp sim/sdram_model.h sim/usbdev.h $(A26_MODEL) model/a2600.h model/a26_board.h
	verilator --cc --exe --build $(VFLAGS) -Wno-UNOPTFLAT -Wno-CASEOVERLAP -Wno-UNSIGNED -Wno-CMPCONST --pins-inout-enables --top-module a2600_sys --prefix Vnes_sys -CFLAGS -DA2600 --Mdir build/viop26 -o iop_tb $(IOP26_RTL) sim/iop_tb.cpp $(A26_MODEL) >build/viop26.log 2>&1 || { tail -20 build/viop26.log; exit 1; }

# the same, as synthesised for the ECP5 (the netlist with Mach86's block RAM model)
build/gate_iop/obj/iop_gate: $(IOP_RTL) sim/gate_cells.v sim/iop_tb.cpp sim/sdram_model.h sim/usbdev.h $(NES_MODEL) model/nes.h roms firmware
	@mkdir -p build/gate_iop
	yosys -q -l build/gate_iop/yosys.log -p "read_verilog -Irtl/cpu/m65 $(IOP_RTL); synth_ecp5 -top nes_sys; write_verilog -noattr build/gate_iop/nes_sys_syn.v"
	@! grep -i "conflict" build/gate_iop/yosys.log
	@! grep -q "DATA_WIDTH_[AB](32'd36)" build/gate_iop/nes_sys_syn.v || { echo "a block RAM in its 36-bit mode: the model has none (docs/verification.md)"; exit 1; }
	python3 shell/ext/mach86/tools/ecp5_bram_sim.py build/gate_iop/bram_sim.v
	awk '/^module DP16KD\(/{skip=1} skip&&/^endmodule/{skip=0; next} !skip' $(ECP5DAT)/cells_sim.v | grep -v "^(\* blackbox \*)" > build/gate_iop/cells.v
	verilator --cc --exe --build $(VFLAGS) $(GATE_WNO) --pins-inout-enables --top-module nes_sys -I$(ECP5DAT) --Mdir build/gate_iop/obj -o iop_gate \
	    build/gate_iop/nes_sys_syn.v build/gate_iop/cells.v build/gate_iop/bram_sim.v sim/gate_cells.v sim/iop_tb.cpp $(NES_MODEL) >build/gate_iop/verilator.log 2>&1 || { tail -20 build/gate_iop/verilator.log; exit 1; }

# the test bitstream's system running from SDRAM (the cartridge copied in at power-on)
build/vsysmem/sys_tb: $(SYS_RTL) shell/rtl/sh_sdram.v sim/sys_tb.cpp sim/sdram_model.h $(NES_MODEL) model/nes.h
	verilator --cc --exe --build $(VFLAGS) --top-module nes_test -GSDRAM=1 --Mdir build/vsysmem -o sys_tb $(SYS_RTL) shell/rtl/sh_sdram.v sim/sys_tb.cpp $(NES_MODEL) >build/vsysmem.log 2>&1 || { tail -20 build/vsysmem.log; exit 1; }
check-mem: build/vsysmem/sys_tb roms
	./build/vsysmem/sys_tb build/roms/mach65-test.nes 60

# from the card to a game: the menu, the loader, the machine switched on, off and on again;
# then two larger images from the test programs, under long names (MMC3 with its timing test to its verdict's frame, MMC1 with 256 KB)
check-iop: build/viop/iop_tb roms firmware
	python3 tools/mkfatimg.py build/card1.img TEST.NES=build/roms/mach65-test.nes
	./build/viop/iop_tb build/card1.img build/roms/mach65-test.nes -f 60 -m
	python3 tools/mkfatimg.py build/card3.img MEMTEST.NES=build/roms/mach65-memtest.nes
	./build/viop/iop_tb build/card3.img build/roms/mach65-memtest.nes -f 30
	@test -d $(TESTROMS) || { echo "no test programs: make testroms"; exit 1; }
	python3 tools/mkfatimg.py build/card2.img TEST.NES=build/roms/mach65-test.nes "MMC3 timing (a long name, cut where the line ends).nes=$(TESTROMS)/mmc3_test_2/rom_singles/4-scanline_timing.nes" "Instructions (MMC1) (256K).nes=$(TESTROMS)/instr_test-v5/official_only.nes"
	./build/viop/iop_tb build/card2.img $(TESTROMS)/mmc3_test_2/rom_singles/4-scanline_timing.nes -n 1 -f 330
	./build/viop/iop_tb build/card2.img $(TESTROMS)/instr_test-v5/official_only.nes -n 0 -f 120
# ... and the first of those on the synthesised netlist, worked by a USB keyboard, a pad beside it (twenty minutes)
check-gate-iop: build/gate_iop/obj/iop_gate
	python3 tools/mkfatimg.py build/card1.img TEST.NES=build/roms/mach65-test.nes
	./build/gate_iop/obj/iop_gate build/card1.img build/roms/mach65-test.nes -f 6 -u

# the firmware's FAT write code on this computer: saves made, written over, with the power cut at every write, the volume filled
build/catalog_host: sim/catalog_host.c shell/fw/catalog.c shell/fw/fat.c shell/fw/lib.c $(wildcard shell/fw/*.h)
	@mkdir -p build
	$(CC) -O1 -g -fsanitize=address -DMB_HOST -Wall -Wextra -Ishell/fw -o $@ sim/catalog_host.c shell/fw/catalog.c shell/fw/fat.c shell/fw/lib.c
build/catalog_host_small: sim/catalog_host.c shell/fw/catalog.c shell/fw/fat.c shell/fw/lib.c $(wildcard shell/fw/*.h)
	@mkdir -p build
	$(CC) -O1 -g -fsanitize=address -DMB_HOST -DCAT_MAX=300 -Wall -Wextra -Ishell/fw -o $@ sim/catalog_host.c shell/fw/catalog.c shell/fw/fat.c shell/fw/lib.c
check-catalog: build/catalog_host build/catalog_host_small
	python3 tools/catalogtest.py build/catalog_host build/catalog_host_small
build/fatw_host: sim/fatw_host.c shell/fw/fatw.c shell/fw/fat.c shell/fw/lib.c $(wildcard shell/fw/*.h)
	@mkdir -p build
	$(CC) -O1 -DMB_HOST -Wall -Wextra -Ishell/fw -o $@ sim/fatw_host.c shell/fw/fatw.c shell/fw/fat.c shell/fw/lib.c
check-fatw: build/fatw_host roms
	python3 tools/fatwtest.py build/fatw_host build/roms/mach65-test.nes

# the firmware's reading of game pads' report descriptors, on this computer (with the address sanitizer where
# the compiler has it: a descriptor cut short must not be read past its end)
build/hidpad_host: sim/hidpad_host.c sim/hidpad_r7.inc shell/fw/hidpad.c shell/fw/hidpad.h shell/fw/hw.h
	@mkdir -p build
	$(CC) -O1 -g -fsanitize=address -Wall -Wextra -Wno-int-to-pointer-cast -Ishell/fw -o $@ sim/hidpad_host.c shell/fw/hidpad.c 2>/dev/null || \
	    $(CC) -O1 -Wall -Wextra -Wno-int-to-pointer-cast -Ishell/fw -o $@ sim/hidpad_host.c shell/fw/hidpad.c
build/settings_host: sim/settings_host.c shell/fw/settings.c shell/fw/settings.h shell/fw/hidpad.h
	$(CC) -O1 -g -Wall -Wextra -DSETTINGS_HOST -Ishell/fw -o $@ sim/settings_host.c shell/fw/settings.c
check-hidpad: build/hidpad_host build/settings_host
	./build/hidpad_host
	./build/settings_host

# USB, on the whole system: a keyboard and a game pad at the wire (sim/usbdev.h, written from the specification),
# one at low speed and one at full, found and set up by the firmware on Zeitlos's host controller; the keyboard
# works the menu, starts the game and comes back with Esc; then pad and keyboard are tried to the machine's
# controller port. Both ways round, and once on DDR3.
check-usb: check-hidpad build/viop/iop_tb build/viopd/iop_tb roms firmware
	python3 tools/mkfatimg.py build/card1.img TEST.NES=build/roms/mach65-test.nes
	./build/viop/iop_tb build/card1.img build/roms/mach65-test.nes -f 20 -u -m
	./build/viop/iop_tb build/card1.img build/roms/mach65-test.nes -f 10 -U
	python3 tools/mkfatimg.py build/card3.img MEMTEST.NES=build/roms/mach65-memtest.nes
	./build/viopd/iop_tb build/card3.img build/roms/mach65-memtest.nes -f 20 -u

# the pads' settings (shell/fw/settings.c), on the whole system with USB: the Controllers screen
# reached by the keyboard, pad 1 set up by pressing its stick, hat and buttons, kept with its own
# new A; the file on the card exactly that, the volume sound; the game sees the new buttons. Then
# from power-on on that card: the same, read back. Then Select on the screen: as made again,
# written, and the game sees the default rule (the pad as made).
PADS_NES := 1235:0002 machine 1: A=00000010 B=00000020 Select=00000040 Start=00000001 Up=04000000 Down=00020000 Left=01000000 Right=00080000
check-settings: check-hidpad build/viop/iop_tb roms firmware
	python3 tools/mkfatimg.py build/cardP.img -t 32 TEST.NES=build/roms/mach65-test.nes "MMC3 timing.nes=build/testroms/mmc3_test_2/rom_singles/4-scanline_timing.nes"
	./build/viop/iop_tb build/cardP.img build/roms/mach65-test.nes -n 1 -f 20 -P -w build/cardQ.img
	python3 tools/fatcheck.py build/cardQ.img -x '\SYS\MACH65\PADS.CFG' build/pads.cfg
	python3 tools/padscfg.py build/pads.cfg | tee build/pads.txt; grep -qx "$(PADS_NES)" build/pads.txt
	./build/viop/iop_tb build/cardQ.img build/roms/mach65-test.nes -n 1 -f 10 -Q
	./build/viop/iop_tb build/cardQ.img build/roms/mach65-test.nes -n 1 -f 10 -R -w build/cardR.img
	python3 tools/fatcheck.py build/cardR.img -x '\SYS\MACH65\PADS.CFG' build/pads.cfg
	python3 tools/padscfg.py build/pads.cfg | tee build/pads.txt; test ! -s build/pads.txt

# saves, on the whole system: a battery cartridge of ours that counts its starts. First power-on, back to the
# menu (the save is written); second power-on from that card (the machine must agree with a model that has
# the saved bytes), played for seven seconds (the save is written while the game runs, and the game must not
# notice); after each, the card must be a sound volume holding exactly the bytes.
# the SNES's saves: the test cartridge counts its starts in its battery
# RAM; run from the card, back to the menu (the save written), and again
# from that card (the save read: the model given the same RAM)
check-snes-save: roms firmware build/vsnesiop/snes_iop_tb
	python3 tools/mkfatimg.py build/cardsnes.img -d SNES "MACH65 SNES TEST.SFC=build/roms/mach65-snes-test.sfc"
	./build/vsnesiop/snes_iop_tb build/cardsnes.img build/roms/mach65-snes-test.sfc -f 60 -p 8840 -o build/cardsnes1.img
	python3 tools/fatcheck.py build/cardsnes1.img -l -x '\SYS\MACH65\SAVES\SNES\MACH65~1.SAV' build/snes1.sav | tee build/cardsnes1.txt
	cmp build/snes1.sav build/snes_iop_model.sav
	./build/vsnesiop/snes_iop_tb build/cardsnes1.img build/roms/mach65-snes-test.sfc -f 60 -p 8840 -s build/snes1.sav -o build/cardsnes2.img
	python3 tools/fatcheck.py build/cardsnes2.img -l -x '\SYS\MACH65\SAVES\SNES\MACH65~1.SAV' build/snes2.sav
	cmp build/snes2.sav build/snes_iop_model.sav
	python3 -c "import sys; a = open('build/snes1.sav','rb').read(); b = open('build/snes2.sav','rb').read(); sys.exit(not (len(a) == 2048 and a[0] == 1 and b[0] == 2))"
	@echo "check-snes-save: passed"

check-save: build/viop/iop_tb roms firmware
	python3 tools/mkfatimg.py build/cardA.img -t 32 -c 8 SAVETEST.NES=build/roms/mach65-savetest.nes
	./build/viop/iop_tb build/cardA.img build/roms/mach65-savetest.nes -f 30 -m -w build/cardB.img
	python3 tools/fatcheck.py build/cardB.img -l | tee build/cardB.txt
	grep -q "^83168db5     8192 .*SAVES.NES.SAVETEST.SAV" build/cardB.txt
	./build/viop/iop_tb build/cardB.img build/roms/mach65-savetest.nes -f 420 -S 01fe -w build/cardC.img
	python3 tools/fatcheck.py build/cardC.img -l | tee build/cardC.txt
	grep -q "^86f7e254     8192 .*SAVES.NES.SAVETEST.SAV" build/cardC.txt

# the same system on DDR3: Zeitlos's controller, with a stand-in for its PHY and the DRAM (sim/ddr3_phy_model.v)
DDR_RTL := shell/rtl/sh_ddr3mem.v shell/ext/zeitlos/ddr3/ddr3_m65.v shell/ext/zeitlos/ddr3/ddr3_ctrl.v sim/ddr3_phy_model.v
build/viopd/iop_tb: $(IOP_RTL) $(DDR_RTL) sim/iop_tb.cpp sim/sdram_model.h sim/usbdev.h $(NES_MODEL) model/nes.h
	verilator --cc --exe --build $(VFLAGS) -Wno-UNOPTFLAT -Wno-CASEOVERLAP -Wno-UNSIGNED -Wno-CMPCONST -Wno-MULTIDRIVEN --pins-inout-enables -CFLAGS -DDDR3 -GMEM_DDR3=1 '-GFIRMWARE="build/fw/iop-ddr3.hex"' --top-module nes_sys --Mdir build/viopd -o iop_tb $(IOP_RTL) $(DDR_RTL) sim/iop_tb.cpp $(NES_MODEL) >build/viopd.log 2>&1 || { tail -20 build/viopd.log; exit 1; }

build/viopd26/iop_tb: $(IOP26_RTL) $(DDR_RTL) sim/iop_tb.cpp sim/sdram_model.h sim/usbdev.h $(A26_MODEL) model/a2600.h model/a26_board.h
	verilator --cc --exe --build $(VFLAGS) -Wno-UNOPTFLAT -Wno-CASEOVERLAP -Wno-UNSIGNED -Wno-CMPCONST -Wno-MULTIDRIVEN --pins-inout-enables -CFLAGS -DDDR3 -CFLAGS -DA2600 -GMEM_DDR3=1 '-GFIRMWARE="build/fw/iop-a2600-ddr3.hex"' --top-module a2600_sys --prefix Vnes_sys --Mdir build/viopd26 -o iop_tb $(IOP26_RTL) $(DDR_RTL) sim/iop_tb.cpp $(A26_MODEL) >build/viopd26.log 2>&1 || { tail -20 build/viopd26.log; exit 1; }

# DDR3 (Mozart ML2), three ways:
#  - Zeitlos's own bench of its controller, on the copy here (the files are its, unchanged)
#  - the engine of sh_ddr3mem.v against Zeitlos's model of the DRAM, which keeps the part's rules at the
#    pins, with the worst traffic the NES can make, at three starts of the pixel clock
#  - the whole system on DDR3: the card, the training, the loader, games in step with the model, the
#    menu and back, saves; the stand-in PHY (sim/ddr3_phy_model.v) keeps the rules again and has one
#    setting of the tuning that works, for the training to find
ZDDR := shell/ext/zeitlos/ddr3
check-ddr3: check-ddr3-eng check-ddr3-sys
check-ddr3-eng:
	@mkdir -p build
	iverilog -g2012 -o build/tb_ddr3 sim/zeitlos/tb_ddr3.v sim/zeitlos/ddr3_model.v sim/zeitlos/ddr3_phy_sim.v $(ZDDR)/ddr3_ctrl.v
	vvp -n build/tb_ddr3 | tee build/tb_ddr3.log | tail -3
	grep -q "== PASS: no errors ==" build/tb_ddr3.log
	for p in 3000 16500 31000; do \
	    iverilog -g2012 -Pddr3_eng_tb.PHASE=$$p -Pddr3_eng_tb.MS=20 -o build/ddr3_eng_tb sim/ddr3_eng_tb.v sim/ddr3_phy_zmodel.v \
	        sim/zeitlos/ddr3_phy_sim.v sim/zeitlos/ddr3_model.v shell/rtl/sh_ddr3mem.v $(ZDDR)/ddr3_m65.v $(ZDDR)/ddr3_ctrl.v || exit 1; \
	    vvp -n build/ddr3_eng_tb | grep -v "ddr3_model: M\|ZQCL" | tee build/ddr3_eng.log; grep -q "ddr3 engine: passed" build/ddr3_eng.log || exit 1; done
check-ddr3-sys: build/viopd/iop_tb roms firmware
	python3 tools/mkfatimg.py build/card1.img TEST.NES=build/roms/mach65-test.nes
	./build/viopd/iop_tb build/card1.img build/roms/mach65-test.nes -f 60 -m
	python3 tools/mkfatimg.py build/card3.img MEMTEST.NES=build/roms/mach65-memtest.nes
	./build/viopd/iop_tb build/card3.img build/roms/mach65-memtest.nes -f 60 -p 5000
	./build/viopd/iop_tb build/card3.img build/roms/mach65-memtest.nes -f 30 -p 17000
	@test -d $(TESTROMS) || { echo "no test programs: make testroms"; exit 1; }
	python3 tools/mkfatimg.py build/card4.img TEST.NES=build/roms/mach65-test.nes "MMC3 timing.nes=$(TESTROMS)/mmc3_test_2/rom_singles/4-scanline_timing.nes"
	./build/viopd/iop_tb build/card4.img $(TESTROMS)/mmc3_test_2/rom_singles/4-scanline_timing.nes -n 0 -f 100 -p 11000
	python3 tools/mkfatimg.py build/cardA.img -t 32 -c 8 SAVETEST.NES=build/roms/mach65-savetest.nes
	./build/viopd/iop_tb build/cardA.img build/roms/mach65-savetest.nes -f 30 -m -w build/cardBd.img
	python3 tools/fatcheck.py build/cardBd.img -l | tee build/cardBd.txt
	grep -q "^83168db5     8192 .*SAVES.NES.SAVETEST.SAV" build/cardBd.txt
	./build/viopd/iop_tb build/cardBd.img build/roms/mach65-savetest.nes -f 420 -S 01fe -w build/cardCd.img
	python3 tools/fatcheck.py build/cardCd.img -l | tee build/cardCd.txt
	grep -q "^86f7e254     8192 .*SAVES.NES.SAVETEST.SAV" build/cardCd.txt

clean:
	rm -rf build

# Bandai's serial EEPROMs, on the model and on the gateware, as a game drives them
check-eeprom:
	@mkdir -p build
	$(CC) -O1 -Imodel -o build/eeprom_host sim/eeprom_host.c model/nes_apu.c model/m65.c && ./build/eeprom_host
	iverilog -g2012 -o build/eeprom_tb sim/eeprom_tb.v rtl/nes/nes_eeprom.v && { vvp -n build/eeprom_tb > build/eeprom_tb.out; s=$$?; grep -v finish build/eeprom_tb.out; exit $$s; }

check-pad:
	@mkdir -p build
	iverilog -g2012 -o build/pad_tb sim/pad_tb.v shell/rtl/sh_pad.v && vvp -n build/pad_tb

.PHONY: check-spc check-snes check-snes-save check-model816 check-m816 check-eeprom check-catalog check-usb check-settings check-hidpad check-ddr3 check-ddr3-eng check-ddr3-sys check-fatw check-save firmware check-mem check-iop check-gate-iop check-pad help check check-docs check-model check-m65 check-testroms check-nes check-nes-all check-sys check-gate check-a2600 check-gate-a2600 check-zeitlos32 check-zeitlos32-equiv vectors testroms roms clean
