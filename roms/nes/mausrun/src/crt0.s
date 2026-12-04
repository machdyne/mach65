; Maus Run for the NES -- start-up and the NMI.
;
; This is the part of the game written in 6502 assembly (ca65), because
; it is the part the C compiler cannot write for us: what the CPU does
; at power-on, and what it does at the start of every vertical blank.
; Everything else is C (src/*.c), compiled by cc65.
;
; cc65 normally brings its own start-up file (crt0) with its library;
; we supply ours by exporting __STARTUP__, and use only the library's
; helpers (multiplication, the C stack, copydata, zerobss).
;
; Sources: NESDEV-PPU (start-up, the NMI, scrolling and the split,
; sprite-0 hit), NESDEV-CPU (sprite DMA, the controller port),
; NESDEV-MAP (MMC1), NESDEV-INES (the header).

.export __STARTUP__ : absolute = 1
.export _frame_done, _ppu_off, _ppu_on, _prg_bank, _oam_clear
.export _vbuf, _vbuf_len, _scroll_x, _split_on, _pad, _pad_new, _frame_count

.import _main, copydata, zerobss
.import __STACKTOP__
.importzp sp, ptr1

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
OAMADDR   = $2003
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
OAMDMA    = $4014
JOY1      = $4016

CTRL_NMI     = $80
CTRL_SPR1000 = $08
CTRL_INC32   = $04
CTRL         = CTRL_NMI | CTRL_SPR1000    ; what we normally keep in PPUCTRL
MASK_ON      = $1E

; ---------------------------------------------------------------------
; The cartridge's header (iNES): what kind of board this is, for an
; emulator or a mach65 to know how to wire it up.

.segment "HEADER"
    .byte "NES", $1A
    .byte 4             ; PRG: 4 x 16 KB
    .byte 0             ; CHR: none, the board has 8 KB of picture RAM
    .byte $12           ; mapper 1 (MMC1) in the high nibble; bit 1: the
                        ; cartridge RAM keeps its contents (battery)
    .byte $00           ; mapper's high nibble: 0
    .byte 0, 0, 0, 0, 0, 0, 0, 0

; ---------------------------------------------------------------------
; Variables the NMI and C share. In the zero page: quicker to reach.

.segment "ZEROPAGE"
_pad:         .res 1    ; the pad now (PAD_ bits in nes.h)
_pad_new:     .res 1    ; pressed this frame
_frame_count: .res 1
nmi_ready:    .res 1    ; 1: the frame is ready, copy it in
mask:         .res 1    ; what the NMI writes to PPUMASK
nmi_x:        .res 1    ; the scroll the NMI uses: x within the nametable,
nmi_nt:       .res 1    ;   and which of the two (0 or 1)
nmi_split:    .res 1

.segment "BSS"
_vbuf:        .res 160  ; the writes for the NMI (nes.h)
_vbuf_len:    .res 1
_scroll_x:    .res 2
_split_on:    .res 1

; ---------------------------------------------------------------------
; The patterns. Copied into the cartridge's picture RAM at start-up.

.segment "CHARS"
chr_data:
    .incbin "chr.bin"

; ---------------------------------------------------------------------
; Power-on, and the reset button.

.segment "STARTUP"

reset:
    sei                 ; no interrupts while we set up
    cld                 ; (the NES's 6502 has no decimal mode anyway)
    ldx #$40
    stx $4017           ; no APU frame interrupt
    ldx #$FF
    txs                 ; the 6502 stack from $01FF down
    inx                 ; X = 0
    stx PPUCTRL         ; no NMI yet
    stx PPUMASK         ; rendering off
    stx $4010           ; no DMC interrupt
    stx $4015           ; sound channels off

    ; The PPU needs two frames to wake up. Wait for the first vertical
    ; blank (bit 7 of PPUSTATUS)...
    bit PPUSTATUS
@vb1:
    bit PPUSTATUS
    bpl @vb1

    ; ... clear the RAM meanwhile ...
    lda #0
    tax
@clear:
    sta $0000,x
    sta $0100,x
    sta $0300,x
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $0700,x
    inx
    bne @clear
    lda #$FF            ; every sprite off the bottom of the screen
@hide:
    sta $0200,x
    inx
    bne @hide

    ; ... and wait for the second.
@vb2:
    bit PPUSTATUS
    bpl @vb2

    ; The MMC1. Its registers are written one bit at a time: five
    ; writes, lowest bit first, the fifth one's address saying which
    ; register. A write with bit 7 set starts it over.
    lda #$80
    sta $8000
    lda #$0E            ; control: vertical mirroring (the nametables
    jsr mmc1_8000       ; side by side), $C000 fixed to the last bank,
                        ; 8 KB of picture memory at once
    lda #$00
    jsr mmc1_A000       ; picture bank 0
    lda #1
    jsr _prg_bank       ; bank 1 at $8000, and the cartridge RAM on

    ; The patterns, 8 KB of them, into the picture RAM at $0000.
    lda #<chr_data
    sta ptr1
    lda #>chr_data
    sta ptr1+1
    lda #0
    sta PPUADDR
    sta PPUADDR
    ldx #32             ; 32 x 256 bytes
    ldy #0
@chr:
    lda (ptr1),y
    sta PPUDATA
    iny
    bne @chr
    inc ptr1+1
    dex
    bne @chr
    lda #0
    jsr _prg_bank       ; bank 0 from now on

    ; C's world: its stack pointer, its initialised variables copied
    ; from ROM, its others zeroed.
    lda #<__STACKTOP__
    sta sp
    lda #>__STACKTOP__
    sta sp+1
    jsr copydata
    jsr zerobss

    ; The NMI on, and off we go. Rendering stays off until the game
    ; has drawn something (ppu_on).
    lda #CTRL
    sta PPUCTRL
    jmp _main

; One MMC1 register: five writes of A's low five bits.
mmc1_8000:
    ldx #5
@b: sta $8000
    lsr a
    dex
    bne @b
    rts
mmc1_A000:
    ldx #5
@b: sta $A000
    lsr a
    dex
    bne @b
    rts

; void __fastcall__ prg_bank(unsigned char n): bank n at $8000. Bit 4
; of the register would turn the cartridge RAM off: it stays 0. (cc65's
; __fastcall__ passes the last argument in A.)
_prg_bank:
    ldx #5
@b: sta $E000
    lsr a
    dex
    bne @b
    rts

; ---------------------------------------------------------------------
; The NMI: the start of vertical blank, every frame.
;
; If the game has a frame ready, copy in the sprite table (OAM DMA: the
; CPU stops while 256 bytes go across) and the list of writes. Then set
; the scroll. With the status line on, the top of the picture is shown
; unscrolled, and we wait -- here, in the NMI -- for the PPU to draw
; sprite 0, which sits under the status line's cheese: when one of its
; pixels lands on one of the background's, PPUSTATUS bit 6 goes up, and
; we change the scroll for the rest of the picture. Doing it in the NMI
; means the split happens every frame, even one where the game was too
; slow to finish its work.

nmi:
    pha
    txa
    pha
    tya
    pha

    lda nmi_ready
    beq @shown

    lda #0
    sta OAMADDR
    lda #$02            ; the table at $0200
    sta OAMDMA

    ; the writes: address, count, bytes; a 0 ends them
    ldx #0
@entry:
    lda _vbuf,x
    beq @written
    bmi @down
    ldy #CTRL           ; along a row
    sty PPUCTRL
    bne @addr
@down:
    ldy #CTRL | CTRL_INC32   ; down a column
    sty PPUCTRL
    and #$3F
@addr:
    sta PPUADDR
    lda _vbuf+1,x
    sta PPUADDR
    ldy _vbuf+2,x
    inx
    inx
    inx
@copy:
    lda _vbuf,x
    sta PPUDATA
    inx
    dey
    bne @copy
    beq @entry
@written:

    ; this frame's scroll and split
    lda _scroll_x
    sta nmi_x
    lda _scroll_x+1
    and #1
    sta nmi_nt
    lda _split_on
    sta nmi_split
    lda #0
    sta nmi_ready
@shown:

    lda mask
    sta PPUMASK
    bit PPUSTATUS       ; the next PPUSCROLL write is the X one
    lda nmi_split
    beq @plain
    lda mask
    beq @plain          ; nothing drawn, no sprite 0 hit to wait for

    ; the status line: unscrolled
    lda #CTRL
    sta PPUCTRL
    lda #0
    sta PPUSCROLL
    sta PPUSCROLL
    ; wait for vertical blank to end (the hit flag goes down)...
@end_vb:
    bit PPUSTATUS
    bvs @end_vb
    ; ... and for the hit (or, should it never come, the next blank)
@hit:
    lda PPUSTATUS
    and #$C0
    beq @hit
@plain:
    lda nmi_nt
    ora #CTRL
    sta PPUCTRL
    lda nmi_x
    sta PPUSCROLL
    lda #0
    sta PPUSCROLL

    inc _frame_count
    pla
    tay
    pla
    tax
    pla
irq:
    rti

; ---------------------------------------------------------------------
; For C.

.segment "CODE"

; void frame_done(void): hand the frame to the NMI, wait for it to take
; it, then read the pad.
_frame_done:
    lda #1
    sta nmi_ready
@wait:
    lda nmi_ready
    bne @wait
    lda #0
    sta _vbuf_len
    sta _vbuf

    ; The pad: strobe it, then read eight buttons one bit at a time --
    ; A, B, Select, Start, Up, Down, Left, Right. The 1 we start with is
    ; shifted out to the carry after eight reads, which ends the loop.
    ldx _pad
    lda #1
    sta _pad
    sta JOY1
    lsr a
    sta JOY1
@bit:
    lda JOY1
    and #3              ; the pad, or a Famicom's own controller
    cmp #1              ; carry = the button
    rol _pad
    bcc @bit
    txa
    eor #$FF
    and _pad
    sta _pad_new
    rts

; void oam_clear(void): every sprite but sprite 0 off the bottom of the
; screen (Y = $FF). Done every frame before the sprites are put in, so
; whatever is not used this frame is hidden. Written out 63 times
; rather than as a loop: 252 cycles instead of about 1000.
_oam_clear:
    lda #$FF
.repeat 63, I
    sta $0204 + I * 4
.endrepeat
    rts

; void ppu_off(void): rendering off at the next vertical blank, then
; the NMI off, so the game can write to the PPU directly.
_ppu_off:
    lda #0
    sta mask
    lda _frame_count
@wait:
    cmp _frame_count
    beq @wait
    lda #CTRL_SPR1000
    sta PPUCTRL
    rts

; void ppu_on(void): the NMI on, rendering on from the next frame,
; the frame's sprites and writes with it.
_ppu_on:
    bit PPUSTATUS       ; (a pending vertical blank would NMI at once)
    lda #CTRL
    sta PPUCTRL
    lda #MASK_ON
    sta mask
    jmp _frame_done

; ---------------------------------------------------------------------

; At power-on some MMC1s are in a mode where $C000 could be bank 1 as
; well as bank 3. So both end with the same few bytes: reset the MMC1
; (which makes $C000 bank 3 -- the next instruction is then fetched
; from bank 3's copy of these bytes) and go to reset.
.macro RESET_STUB
    sei
    ldx #$FF
    txs
    stx $8000
    jmp reset
.endmacro

.segment "STUB1"
stub1:
    RESET_STUB
    .word stub1, stub1, stub1

.segment "STUB3"
stub3:
    RESET_STUB

.segment "VECTORS"
    .word nmi, stub3, irq
