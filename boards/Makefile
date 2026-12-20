# mach65 -- bitstreams. Run from the repository's root:  make -C boards ...
# (the recipes change to the root: hex files are named from there)
#
#   make -C boards nes BOARD=lakritz [V=c]         the NES: the menu, images from the card (docs/getting-started.md)
#   make -C boards nes BOARD=mozart_ml2 [V=c]      the same on DDR3 (docs/getting-started.md)
#   make -C boards nes-test BOARD=lakritz          the test bitstreams (docs/getting-started.md)
#   make -C boards nes-test BOARD=mozart_ml2
#   make -C boards nes BOARD=mozart_ml1            Mozart with the ML1 module: SDRAM, as Lakritz
#   make -C boards a2600 BOARD=lakritz|mozart_ml2 [V=c|b]
#                                                  the Atari 2600: the menu, images from the card (docs/a2600.md)
#   make -C boards snes BOARD=mozart_ml1 [V=a|b]   the SNES: the menu, images from the card (docs/snes.md);
#                                                  b: the SDRAM's answers taken earlier
#   make -C boards snes-test BOARD=mozart_ml1 [V=a|b]
#                                                  the SNES's first board test: our cartridge in block RAM,
#                                                  work RAM in SDRAM (docs/snes.md); b: the SDRAM's answers taken earlier
#   make -C boards nes-game BOARD=lakritz ROM=/path/to/game.nes [V=c]
#                                                  a cartridge image built into block RAM (docs/getting-started.md)
#
# Tools: Yosys, nextpnr-ecp5, ecppack (the OSS CAD Suite), on the PATH.

BOARD ?= lakritz
SEED  ?= 1
V     ?= c
ROOT  := ..
B     := build/$(BOARD)

DEVICE_lakritz    := --25k
DEVICE_mozart_ml2 := --45k
DEVICE_mozart_ml1 := --45k
DEFS_lakritz      := -DBOARD_SIGMADELTA -DBOARD_USB -DBOARD_SDRAM -DBOARD_SD_DAT
DEFS_mozart_ml2   := -DBOARD_DDR3 -DBOARD_PT8211 -DBOARD_USB -DOSC48
DEFS_mozart_ml1   := -DBOARD_SDRAM -DBOARD_PT8211 -DBOARD_USB
DEVICE := $(DEVICE_$(BOARD))
DEFS   := $(DEFS_$(BOARD))

SRC := boards/nes_test/top.v boards/nes_test/nes_test.v \
       rtl/nes/nes.v rtl/nes/nes_cart.v rtl/nes/nes_mmc5.v rtl/nes/nes_eeprom.v rtl/nes/nes_ppu.v rtl/nes/nes_apu.v rtl/cpu/m65/m65.v \
       shell/rtl/sh_dotclk.v shell/rtl/sh_video.v shell/rtl/sh_audio.v shell/rtl/sh_pll_ecp5.v shell/rtl/sh_pad.v shell/rtl/sh_sdram.v \
       shell/ext/mach86/m86_dvi.v shell/ext/usb_hid_host/usb_hid_host.v shell/ext/usb_hid_host/usb_hid_host_rom.v

# a: one PLL, every frame full length   b: one PLL   c: two PLLs (the real thing)
PARAMS_a := -set PRECISE 0 -set ODD_SKIP 0
PARAMS_b := -set PRECISE 0 -set ODD_SKIP 1
PARAMS_c := -set PRECISE 1 -set ODD_SKIP 1
# m: as c, the machine running from SDRAM (Lakritz); n: the same, the SDRAM's answers taken at the other edge
PARAMS_m := -set PRECISE 1 -set ODD_SKIP 1 -set SDRAM 1
PARAMS_n := -set PRECISE 1 -set ODD_SKIP 1 -set SDRAM 1 -set SD_CAPTURE_NEG 0
# the NES proper (target nes): c and b as above; p: as c, the SDRAM's answers taken at the other edge
PARAMS_p := -set PRECISE 1 -set ODD_SKIP 1 -set SD_CAPTURE_NEG 0

# $(1) name, $(2) variant, $(3) extra read_verilog options
define build
	cd $(ROOT) && $(MAKE) roms && mkdir -p $(B)
	cd $(ROOT) && yosys -q -l $(B)/$(1)-$(2).yosys.log -p "read_verilog $(DEFS) $(3) -Irtl/cpu/m65 $(SRC); chparam $(PARAMS_$(2)) top; synth_ecp5 -top top -json $(B)/$(1)-$(2).json"
	cd $(ROOT) && nextpnr-ecp5 $(DEVICE) --package CABGA256 --speed 6 --seed $(SEED) --lpf boards/$(BOARD).lpf \
	    --json $(B)/$(1)-$(2).json --textcfg $(B)/$(1)-$(2).config --report $(B)/$(1)-$(2).report.json \
	    -q -l $(B)/$(1)-$(2).pnr.log
	cd $(ROOT) && ecppack --compress $(B)/$(1)-$(2).config $(B)/mach65-$(1)-$(2)-$(BOARD).bit
	cd $(ROOT) && python3 tools/pnrsum.py $(B)/$(1)-$(2).pnr.log
endef

# a, b, c; and on a board with SDRAM, m
TESTV := a b c $(if $(findstring BOARD_SDRAM,$(DEFS)),m n)
nes-test: $(foreach v,$(TESTV),$(ROOT)/$(B)/mach65-nes-test-$(v)-$(BOARD).bit)

$(ROOT)/$(B)/mach65-nes-test-%-$(BOARD).bit: $(addprefix $(ROOT)/,$(SRC)) $(ROOT)/boards/$(BOARD).lpf
	$(call build,nes-test,$*,)

# The NES itself: images from the card, by the menu (docs/getting-started.md).
# Main memory is the board's: SDRAM (Lakritz) or DDR3 (Mozart ML2).
# V=c two PLLs for the picture, V=b one.
NES_SRC := boards/nes/top.v boards/nes/nes_sys.v \
       rtl/nes/nes.v rtl/nes/nes_cart.v rtl/nes/nes_mmc5.v rtl/nes/nes_eeprom.v rtl/nes/nes_ppu.v rtl/nes/nes_apu.v rtl/cpu/m65/m65.v \
       shell/rtl/sh_dotclk.v shell/rtl/sh_video.v shell/rtl/sh_audio.v shell/rtl/sh_pll_ecp5.v \
       shell/rtl/sh_sdram.v shell/rtl/sh_iop.v shell/rtl/sh_text.v shell/rtl/sh_ddr3mem.v shell/rtl/sh_usb.v \
       $(addprefix shell/ext/zeitlos/usb/,usb_host.v usb_port.v usb_sie.v usb_xact.v usb_hid_compat.v) \
       $(addprefix shell/ext/zeitlos/ddr3/,ddr3_m65.v ddr3_ctrl.v ddr3_phy_ecp5.v ddr3_rdasm.v ddr3_clk.v ddr3_phy_init.v pll2.v) \
       shell/ext/mach86/m86_dvi.v \
       shell/ext/zeitlos/zeitlos32.v shell/ext/zeitlos/zeitlos32_alu.v shell/ext/zeitlos/zeitlos32_decode.v \
       shell/ext/zeitlos/zeitlos32_lsu.v shell/ext/zeitlos/zeitlos32_muldiv.v shell/ext/zeitlos/zeitlos32_cexp.v shell/ext/zeitlos/spim.v
# (The design goes through RTLIL once before synthesis, as in Zeitlos's Makefile: this Yosys
# otherwise re-reads the top from its Verilog at the very end, when the DDR3 PHY's DQSBUFM
# cells are derived, after everything was flattened, and fails.)
nes:
	cd $(ROOT) && $(MAKE) roms firmware && mkdir -p $(B)
	cd $(ROOT) && yosys -q -l $(B)/nes-$(V).yosys.log -p "read_verilog $(DEFS) -Irtl/cpu/m65 $(NES_SRC); chparam $(PARAMS_$(V)) top; hierarchy -top top; write_rtlil $(B)/nes-$(V).il; design -reset; read_rtlil $(B)/nes-$(V).il; synth_ecp5 -top top -json $(B)/nes-$(V).json"
	cd $(ROOT) && nextpnr-ecp5 $(DEVICE) --package CABGA256 --speed 6 --seed $(SEED) --lpf boards/$(BOARD).lpf \
	    --json $(B)/nes-$(V).json --textcfg $(B)/nes-$(V).config --report $(B)/nes-$(V).report.json \
	    -q -l $(B)/nes-$(V).pnr.log
	cd $(ROOT) && ecppack --compress $(B)/nes-$(V).config $(B)/mach65-nes-$(V)-$(BOARD).bit
	cd $(ROOT) && python3 tools/pnrsum.py $(B)/nes-$(V).pnr.log

# A cartridge image in block RAM. The image is yours: it is read, never
# copied into the repository; what is made of it stays under build/.
nes-game:
	@test -n "$(ROM)" || { echo "which image?  make -C boards nes-game BOARD=$(BOARD) ROM=/path/to/game.nes"; exit 1; }
	cd $(ROOT) && mkdir -p $(B)/game && python3 tools/nes2cart.py "$(abspath $(ROM))" $(B)/game
	$(call build,nes-game,$(V),-DCART -I$(B)/game)
	@echo "$(B)/mach65-nes-game-$(V)-$(BOARD).bit"

.PHONY: nes nes-test nes-game a2600 snes-test snes

# The SNES itself: the menu and images from the card (boards/snes). Boards with SDRAM.
SNESSYS_SRC := boards/snes/top.v boards/snes/snes_sys.v rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/cpu/m816/m816.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v \
       shell/rtl/sh_dotclk.v shell/rtl/sh_video15.v shell/rtl/sh_pll_ecp5.v shell/rtl/sh_pad_snes.v shell/rtl/sh_pad.v shell/rtl/sh_sdram2x.v shell/rtl/sh_audio_st.v \
       shell/rtl/sh_iop.v shell/rtl/sh_text.v shell/ext/mach86/m86_dvi.v shell/ext/usb_hid_host/usb_hid_host.v shell/ext/usb_hid_host/usb_hid_host_rom.v \
       shell/ext/zeitlos/zeitlos32.v shell/ext/zeitlos/zeitlos32_alu.v shell/ext/zeitlos/zeitlos32_decode.v \
       shell/ext/zeitlos/zeitlos32_lsu.v shell/ext/zeitlos/zeitlos32_muldiv.v shell/ext/zeitlos/zeitlos32_cexp.v shell/ext/zeitlos/spim.v
snes:
	@echo "$(DEFS)" | grep -q BOARD_SDRAM || { echo "the SNES wants a board with SDRAM (mozart_ml1)"; exit 1; }
	cd $(ROOT) && $(MAKE) build/fw/iop-snes.hex build/font8x8.hex && mkdir -p $(B)
	$(eval SV := $(if $(filter b,$(V)),b,a))
	cd $(ROOT) && yosys -q -l $(B)/snes-$(SV).yosys.log -p "read_verilog $(DEFS) -Irtl/cpu/m816 -Irtl/apu $(SNESSYS_SRC); chparam $(SPARAMS_$(SV)) top; synth_ecp5 -top top -json $(B)/snes-$(SV).json"
	cd $(ROOT) && nextpnr-ecp5 $(DEVICE) --package CABGA256 --speed 6 --seed $(SEED) --lpf boards/$(BOARD).lpf \
	    --json $(B)/snes-$(SV).json --textcfg $(B)/snes-$(SV).config --report $(B)/snes-$(SV).report.json \
	    -q -l $(B)/snes-$(SV).pnr.log
	cd $(ROOT) && ecppack --compress $(B)/snes-$(SV).config $(B)/mach65-snes-$(SV)-$(BOARD).bit
	cd $(ROOT) && python3 tools/pnrsum.py $(B)/snes-$(SV).pnr.log

# The SNES test (boards/snes_test): boards with SDRAM.
SNES_SRC := boards/snes_test/top.v boards/snes_test/snes_sys.v rtl/snes/snes.v rtl/snes/snes_ppu.v rtl/cpu/m816/m816.v rtl/apu/apu.v rtl/apu/dsp.v rtl/apu/spc700.v \
       shell/rtl/sh_dotclk.v shell/rtl/sh_video15.v shell/rtl/sh_pll_ecp5.v shell/rtl/sh_pad_snes.v shell/rtl/sh_sdram2x.v shell/rtl/sh_audio_st.v \
       shell/ext/mach86/m86_dvi.v shell/ext/usb_hid_host/usb_hid_host.v shell/ext/usb_hid_host/usb_hid_host_rom.v
SPARAMS_a :=
SPARAMS_b := -set CAPTURE_NEG 0
snes-test:
	@echo "$(DEFS)" | grep -q BOARD_SDRAM || { echo "the SNES test wants a board with SDRAM (mozart_ml1, lakritz)"; exit 1; }
	cd $(ROOT) && $(MAKE) build/roms/mach65-snes-test.hex && mkdir -p $(B)
	$(eval SV := $(if $(filter b,$(V)),b,a))
	cd $(ROOT) && yosys -q -l $(B)/snes-test-$(SV).yosys.log -p "read_verilog $(DEFS) -Irtl/cpu/m816 -Irtl/apu $(SNES_SRC); chparam $(SPARAMS_$(SV)) top; synth_ecp5 -top top -json $(B)/snes-test-$(SV).json"
	cd $(ROOT) && nextpnr-ecp5 $(DEVICE) --package CABGA256 --speed 6 --seed $(SEED) --lpf boards/$(BOARD).lpf \
	    --json $(B)/snes-test-$(SV).json --textcfg $(B)/snes-test-$(SV).config --report $(B)/snes-test-$(SV).report.json \
	    -q -l $(B)/snes-test-$(SV).pnr.log
	cd $(ROOT) && ecppack --compress $(B)/snes-test-$(SV).config $(B)/mach65-snes-test-$(SV)-$(BOARD).bit
	cd $(ROOT) && python3 tools/pnrsum.py $(B)/snes-test-$(SV).pnr.log

# The Atari 2600, as the NES: images from the card, by the menu (docs/a2600.md).
A26_SRC := boards/a2600/top.v boards/a2600/a2600_sys.v \
       rtl/a2600/a2600.v rtl/a2600/a26_tia.v rtl/a2600/a26_riot.v rtl/a2600/a26_cart.v rtl/cpu/m65/m65.v \
       $(filter-out boards/nes/% rtl/nes/% rtl/cpu/m65/m65.v,$(NES_SRC))
a2600:
	cd $(ROOT) && $(MAKE) roms firmware && mkdir -p $(B)
	cd $(ROOT) && yosys -q -l $(B)/a2600-$(V).yosys.log -p "read_verilog $(DEFS) -Irtl/cpu/m65 $(A26_SRC); chparam $(PARAMS_$(V)) top; hierarchy -top top; write_rtlil $(B)/a2600-$(V).il; design -reset; read_rtlil $(B)/a2600-$(V).il; synth_ecp5 -top top -json $(B)/a2600-$(V).json"
	cd $(ROOT) && nextpnr-ecp5 $(DEVICE) --package CABGA256 --speed 6 --seed $(SEED) --lpf boards/$(BOARD).lpf \
	    --json $(B)/a2600-$(V).json --textcfg $(B)/a2600-$(V).config --report $(B)/a2600-$(V).report.json \
	    -q -l $(B)/a2600-$(V).pnr.log
	cd $(ROOT) && ecppack --compress $(B)/a2600-$(V).config $(B)/mach65-a2600-$(V)-$(BOARD).bit
	cd $(ROOT) && python3 tools/pnrsum.py $(B)/a2600-$(V).pnr.log
