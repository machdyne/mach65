# Maus Run for the NES -- building it.
#
#   make            build/mausrun.nes (here, or O=elsewhere)
#
# Needs cc65 (cc65, ca65, ld65 -- the cc65 package) and Python 3.
# mach65's top-level Makefile builds it as build/roms/mausrun.nes.
# Sources: none needed (a build file).

O ?= build
ROOT ?= ../../..
FONT ?= $(ROOT)/roms/common/font8x8.mem
PALETTE ?= $(ROOT)/build/nes_palette.hex
CC65 ?=
CC := $(CC65)cc65
AS := $(CC65)ca65
LD := $(CC65)ld65

SRC := main world mouse foes sprites status sound save
OBJ := $(SRC:%=$(O)/%.o) $(O)/crt0.o $(O)/oam.o $(O)/column.o $(O)/gen_data.o

$(O)/mausrun.nes: $(OBJ) mausrun.cfg
	$(LD) -C mausrun.cfg -o $@ -m $(O)/mausrun.map -Ln $(O)/mausrun.lbl $(OBJ) none.lib

# the art and the levels, converted
$(O)/gen_data.s $(O)/gen_data.h $(O)/chr.bin: $(O)/.gen
	@true
$(O)/.gen: tools/mrconv.py data/tiles.zsp data/sprites.zsp $(wildcard data/levels/*.txt) $(FONT) $(PALETTE)
	@mkdir -p $(O)
	python3 tools/mrconv.py data $(FONT) $(PALETTE) $(O)
	@touch $@

# C: -O optimise, -r keep variables in registers, -Cl make locals static
# (faster on the 6502 than the C stack; none of our functions call
# themselves)
$(O)/%.s: src/%.c src/game.h src/nes.h $(O)/gen_data.h
	$(CC) -g -O -r -Cl -t none -I src -I $(O) -o $@ $<
$(O)/%.o: $(O)/%.s
	$(AS) -g -o $@ $<
$(O)/oam.o $(O)/column.o: $(O)/%.o: src/%.s
	$(AS) -g -o $@ $<
$(O)/crt0.o: src/crt0.s $(O)/chr.bin
	$(AS) -g --bin-include-dir $(O) -o $@ $<

clean:
	rm -rf $(O)

.PHONY: clean
.SECONDARY:
