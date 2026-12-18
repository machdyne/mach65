; mach65 -- an NES program for the lockstep test only: it does random
; things to a cartridge's logic at random moments, so that the gateware
; and the model are compared on far more than a game does. What it
; shows is noise.
;
; The picture is on all the time, both pattern tables in use, sixty-four
; sprites of random tiles (FDh and FEh among them, which MMC2 and MMC4
; watch for), the name tables full. Meanwhile, at random: writes of
; random bytes to random addresses from 4020h to FFFFh (some of them to
; the first sixteen addresses of a 4 KB block, where registers are
; thickest, and to MMC5's registers and RAM), reads from there, interrupts allowed and not, the picture
; unit's control changed (sprite size, pattern tables), reads of the
; patterns and writes of the name tables through 2007h in vertical
; blank, waits of random length.
; The interrupt handler writes at random too, which sooner or later
; acknowledges whatever asked.
;
; Every 8 KB bank of an image holds this same program, with the bank's
; number in its first sixteen bytes (tools/nesmaps.py), so whatever
; bank the writes put at E000h, the program goes on.
;
; Written for mach65. Lone Dynamics Open License.
;
; Sources: NESDEV-PPU, NESDEV-CPU (the registers, sprite DMA).

PPUCTRL = $2000
PPUMASK = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR = $2006
PPUDATA = $2007
OAMDMA = $4014

.segment "ZEROPAGE"
seed:   .res 2
ptr:    .res 2
ctrl:   .res 1
tmp:    .res 1
frame:  .res 1
irqs:   .res 2                  ; interrupts taken (to see that some were)

.segment "TAG"
        .res 16                 ; the bank's number goes here

.segment "CODE"
reset:  sei
        cld
        ldx #$ff
        txs
        inx
        stx PPUCTRL
        stx PPUMASK
        stx $4010               ; no sample interrupt
        lda #$40
        sta $4017               ; no frame interrupt: interrupts are the cartridge's
        bit PPUSTATUS
@vb1:   bit PPUSTATUS
        bpl @vb1
        txa
@clr:   sta $00,x
        sta $0100,x
        sta $0300,x
        inx
        bne @clr
        lda #$a5
        sta seed
        lda #$3c
        sta seed+1
@vb2:   bit PPUSTATUS
        bpl @vb2

        ; colours: 32 at random
        lda #$3f
        sta PPUADDR
        lda #0
        sta PPUADDR
        ldx #32
@pal:   jsr rnd
        and #$3f
        sta PPUDATA
        dex
        bne @pal
        ; both name tables' 4 KB (and so all four, however mirrored):
        ; tile numbers in a pattern, attributes at random
        lda #$20
        sta PPUADDR
        lda #0
        sta PPUADDR
        ldy #16
@nt:    ldx #0
@nt2:   txa
        eor seed
        sta PPUDATA
        inx
        bne @nt2
        jsr rnd
        dey
        bne @nt
        ; sprites
        ldx #0
@spr:   jsr rnd
        sta $0200,x
        inx
        bne @spr
        ldx #8                  ; some of the tiles MMC2/MMC4 watch for
@fd:    lda #$fd
        sta $0201,x
        lda #$fe
        sta $0205,x
        txa
        clc
        adc #32
        tax
        bcc @fd

        lda #$88
        sta ctrl
        sta PPUCTRL
        lda #$1e
        sta PPUMASK
        cli

main:   jsr rnd
        and #15
        cmp #8
        bcc wr8                 ; 0-7: a write somewhere in 8000h-FFFFh
        cmp #10
        bcc wr4                 ; 8, 9: in 4020h-7FFFh
        beq rd                  ; 10: a read
        cmp #12
        bcc irqf                ; 11: interrupts on or off
        beq pctl                ; 12: the picture unit's control
        cmp #13
        beq wait                ; 13: a wait
        cmp #15
        bne :+
        jmp m5                  ; 15: MMC5's registers and its RAM
:
        ; 14: one of the first sixteen addresses of a 4 KB block
        jsr rnd
        ora #$80
        and #$f0
        sta ptr+1
        jsr rnd
        and #$0f
        sta ptr
        jmp wrp
wr8:    jsr rnd
        ora #$80
        sta ptr+1
        jsr rnd
        sta ptr
        jmp wrp
wr4:    jsr rnd
        and #$3f
        ora #$40
        cmp #$40
        bne @ok
        lda #$41                ; not the sound unit's 4000h-40FFh
@ok:    sta ptr+1
        jsr rnd
        sta ptr
wrp:    jsr rnd
        ldy #0
        sta (ptr),y
        jmp main
rd:     jsr rnd
        ora #$41
        sta ptr+1
        jsr rnd
        sta ptr
        ldy #0
        lda (ptr),y
        sta tmp
        jmp main
irqf:   jsr rnd
        lsr a
        bcc @off
        cli
        jmp main
@off:   sei
        jmp main
pctl:   jsr rnd
        and #$38                ; sprite size, sprite and background tables
        ora #$80
        sta ctrl
        jmp main
wait:   jsr rnd
        tax
@w:     dex
        bne @w
        jmp main

; 16-bit xorshift (7, 9, 8): A = the new low byte
rnd:    lda seed+1
        lsr a
        lda seed
        ror a
        eor seed+1
        sta seed+1
        ror a
        eor seed
        sta seed
        eor seed+1
        sta seed+1
        rts

; MMC5: 5100h-513Fh, 5200h-5207h, its RAM at 5C00h-5FFFh; written, or read
m5:     jsr rnd
        and #3
        beq @r51
        cmp #1
        beq @r51
        cmp #2
        beq @r52
        jsr rnd                 ; the RAM
        jsr rnd
        and #3
        ora #$5c
        sta ptr+1
        jsr rnd
        sta ptr
        jmp @go
@r51:   lda #$51
        sta ptr+1
        jsr rnd                 ; (two draws: one after another their low bits follow each other)
        jsr rnd
        bmi @modes
        and #$3f
        sta ptr
        jmp @go
@modes: and #$07                ; half the time the modes, the name tables, the fill (5100h-5107h)
        sta ptr
        jmp @go
@r52:   lda #$52
        sta ptr+1
        jsr rnd
        jsr rnd
        and #7
        sta ptr
@go:    jsr rnd
        jsr rnd
        lsr a
        bcc @rd
        jsr rnd                 ; the byte: three draws on, not following the address's
        jsr rnd
        jsr rnd
        ldy #0
        sta (ptr),y
        jmp main
@rd:    ldy #0
        lda (ptr),y
        sta tmp
        jmp main

nmi:    pha
        txa
        pha
        tya
        pha
        lda seed
        pha
        lda seed+1
        pha
        lda #2
        sta OAMDMA
        inc frame
        ; read patterns through 2007h now and then (mapper 185 counts these)
        lda frame
        and #3
        bne @noread
        lda frame
        and #$1f
        sta PPUADDR
        lda frame
        sta PPUADDR
        lda PPUDATA
        lda PPUDATA
@noread:
        ; and on others write a few name-table bytes through 2007h, then
        ; read one back (MMC5's ExRAM, fill and maps answer these)
        lda frame
        and #3
        cmp #2
        bne @nowrite
        jsr rnd
        and #$0f
        ora #$20
        sta PPUADDR
        jsr rnd
        sta PPUADDR
        ldx #4
:       jsr rnd
        sta PPUDATA
        dex
        bne :-
        lda PPUDATA
        lda PPUDATA
@nowrite:
        ; a sprite or two moved, a tile changed
        lda frame
        and #$3f
        asl a
        asl a
        tax
        lda frame
        sta $0201,x
        eor $0203,x
        sta $0203,x
        lda ctrl
        sta PPUCTRL
        lda frame
        sta PPUSCROLL
        lsr a
        sta PPUSCROLL
        pla
        sta seed+1
        pla
        sta seed
        pla
        tay
        pla
        tax
        pla
        rti

irq:    inc irqs
        bne @n
        inc irqs+1
@n:     bit $5204               ; MMC5's acknowledge (others: nothing, or a counter read)
        pha
        tya
        pha
        lda ptr
        pha
        lda ptr+1
        pha
        ldy #3
@i:     jsr rnd
        ora #$80
        and #$f0
        sta ptr+1
        jsr rnd
        and #$0f
        sta ptr
        jsr rnd
        sty tmp
        ldy #0
        sta (ptr),y
        ldy tmp
        dey
        bne @i
        pla
        sta ptr+1
        pla
        sta ptr
        pla
        tay
        pla
        rti

.segment "VECTORS"
        .word nmi, reset, irq
