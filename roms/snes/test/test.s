; mach65 -- our own SNES test cartridge.
;
; What it shows, and what each part exercises:
;   - text, redrawn every frame from work RAM by DMA (DMA to VRAM,
;     the NMI, mode 0's backgrounds)
;   - a frame counter, and the count of timer interrupts in the last
;     frame (one a frame: the V-timer at line 120)
;   - the results of checks run once at the start: the multiplier and
;     the divider, all 128 KB of work RAM, the work RAM port, 16-bit
;     decimal arithmetic, VRAM written and read back by DMA, and the
;     sound processor: a program loaded into it by the boot protocol,
;     its multiplier, divider and ports
;   - that program's count of its timer 0 (1 kHz), as it reports it,
;     and the envelope of the first of the three voices it plays
;   - a band of stripes waving sideways, a line at a time (HDMA on
;     BG2's horizontal scroll), on the sub screen: it shows only
;     between dots 64 and 191 (window 1 as the colour window), added
;     to the main screen there; every 32 frames the maths changes
;     (add, add and halve, subtract, subtract and halve), and every
;     128 the clip to black (never, outside, inside, always); a blue
;     fixed colour where the sub screen is empty
;   - the sprites hidden from dot 200 on (window 2, the main screen's
;     sprite window)
;   - four sprites bouncing, one of them 16x16 (OAM by DMA, sprites)
;   - both pads' buttons, as the automatic reading has them
;   - how many times it has started, counted in its battery RAM (2 KB
;     at 700000h): the count goes up by one each start if the RAM is
;     kept (saves)
;
; Written for mach65 from the published register descriptions
; (SNESDEV). Lone Dynamics Open License.

.p816
.smart

INIDISP  = $2100
OBSEL    = $2101
OAMADDL  = $2102
BGMODE   = $2105
BG1SC    = $2107
BG2SC    = $2108
BG12NBA  = $210B
BG1HOFS  = $210D
BG1VOFS  = $210E
BG2HOFS  = $210F
BG2VOFS  = $2110
VMAIN    = $2115
VMADDL   = $2116
VMDATAL  = $2118
CGADD    = $2121
WOBJSEL  = $2125
WH0      = $2126
WH1      = $2127
WH2      = $2128
WH3      = $2129
TM       = $212C
TS       = $212D
TMW      = $212E
CGWSEL   = $2130
CGADSUB  = $2131
COLDATA  = $2132
RDVRAML  = $2139
WMDATA   = $2180
WMADDL   = $2181
NMITIMEN = $4200
WRMPYA   = $4202
WRMPYB   = $4203
WRDIVL   = $4204
WRDIVB   = $4206
VTIMEL   = $4209
MDMAEN   = $420B
HDMAEN   = $420C
RDNMI    = $4210
TIMEUP   = $4211
HVBJOY   = $4212
RDDIVL   = $4214
RDMPYL   = $4216
JOY1L    = $4218
JOY2L    = $421A
DMAP0    = $4300
BBAD0    = $4301
A1T0L    = $4302
A1B0     = $4304
DAS0L    = $4305
DMAP1    = $4310
BBAD1    = $4311
A1T1L    = $4312
A1B1     = $4314

MAP      = $1000                ; work RAM (its first 8 KB, which bank 0 sees): the text map, 32 x 32 words
OAMBUF   = $1800                ; the sprites, 544 bytes
VRAMBUF  = $1C00                ; VRAM read back, 64 bytes

.segment "ZEROPAGE"
frame:   .res 3
irqs:    .res 1
irqshow: .res 1
ptr:     .res 2
col:     .res 2
tmp:     .res 2
results: .res 8                 ; 1 ok, 0 not, per check
sprx:    .res 8                 ; four sprites: x, y, dx, dy as words
spry:    .res 8
sprdx:   .res 8
sprdy:   .res 8
wave:    .res 1
boots:   .res 1

.segment "CODE"
reset:  sei
        clc
        xce                     ; native mode
        rep #$38                ; 16-bit A, X, Y; binary
        .a16
        .i16
        ldx #$1FFF
        txs
        lda #$0000
        tcd
        sep #$20
        .a8
        pha
        plb                     ; data bank 0
        lda #$01
        sta $420D               ; fast ROM: banks 80h-FFh in cycles of 6 master clocks
        jml fast + $800000      ; and on from there (the interrupts come back in bank 0, slow)
fast:
        lda #$80
        sta INIDISP             ; forced blank
        stz NMITIMEN
        stz HDMAEN

        ; the direct page and our buffers in work RAM to 0
        rep #$20
        .a16
        ldx #0
:       stz $00,x
        inx
        inx
        cpx #$0100
        bne :-
        ldx #0
:       stz MAP,x
        inx
        inx
        cpx #$0C40
        bne :-
        sep #$20
        .a8

        jsr checks

        ; VRAM to 0: one byte of 0, 64 KB, the source fixed
        lda #$80
        sta VMAIN
        ldx #0
        stx VMADDL
        lda #$09
        sta DMAP0
        lda #<VMDATAL
        sta BBAD0
        ldx #.loword(zero)
        stx A1T0L
        lda #^zero
        sta A1B0
        ldx #0
        stx DAS0L
        lda #1
        sta MDMAEN

        ; the font to VRAM 1000h, the sprite tiles to 4000h
        ldx #$1000
        stx VMADDL
        lda #$01
        sta DMAP0
        ldx #.loword(bgtiles)
        stx A1T0L
        lda #^bgtiles
        sta A1B0
        ldx #bgtiles_end - bgtiles
        stx DAS0L
        lda #1
        sta MDMAEN
        ldx #$4000
        stx VMADDL
        ldx #.loword(objtiles)
        stx A1T0L
        ldx #objtiles_end - objtiles
        stx DAS0L
        lda #1
        sta MDMAEN

        ; the colours
        stz CGADD
        stz DMAP0
        lda #$22
        sta BBAD0
        ldx #.loword(palette)
        stx A1T0L
        lda #^palette
        sta A1B0
        ldx #palette_end - palette
        stx DAS0L
        lda #1
        sta MDMAEN

        ; BG2's map: stripes on rows 20-27
        ldx #$0800 + 20 * 32
        stx VMADDL
        ldy #8 * 32
:       lda #$05
        sta VMDATAL
        lda #$04                ; its palette 1
        sta VMDATAL + 1
        dey
        bne :-

        ; the sprites: all off the bottom, then four on
        ldx #0
:       lda #$E0
        sta OAMBUF + 1,x
        stz OAMBUF,x
        stz OAMBUF + 2,x
        stz OAMBUF + 3,x
        inx
        inx
        inx
        inx
        cpx #512
        bne :-
:       stz OAMBUF,x
        inx
        cpx #544
        bne :-
        lda #%10000000          ; sprite 3 large (16x16)
        sta OAMBUF + 512
        rep #$20
        .a16
        ldx #0
:       lda sprinit,x
        sta sprx,x
        lda sprinit + 8,x
        sta spry,x
        lda sprinit + 16,x
        sta sprdx,x
        lda sprinit + 24,x
        sta sprdy,x
        inx
        inx
        cpx #8
        bne :-
        sep #$20
        .a8

        ; the picture: mode 0, BG1 the text, BG2 the band, sprites
        stz BGMODE
        lda #$04                ; BG1's map at 0400h
        sta BG1SC
        lda #$08                ; BG2's at 0800h
        sta BG2SC
        lda #$11                ; both use the tiles at 1000h
        sta BG12NBA
        lda #$02                ; sprites at 4000h, 8x8 and 16x16
        sta OBSEL
        lda #$FF                ; vertical scroll -1: map row 0 is the top line
        sta BG1VOFS
        sta BG2VOFS
        lda #$03
        sta BG1VOFS
        sta BG2VOFS
        lda #$11                ; main screen: BG1 and the sprites
        sta TM
        lda #$02                ; sub screen: BG2
        sta TS
        lda #64                 ; window 1: dots 64-191
        sta WH0
        lda #191
        sta WH1
        lda #200                ; window 2: dots 200-255
        sta WH2
        lda #255
        sta WH3
        lda #$28                ; sprites: window 2; colours: window 1
        sta WOBJSEL
        lda #$10                ; sprites hidden in their window
        sta TMW
        lda #$88                ; the fixed colour: blue 8
        sta COLDATA
        jsr maths
        lda f:$700000           ; the start count, kept in the battery RAM
        inc a
        sta f:$700000
        sta boots

        ; HDMA on channel 1: BG2's horizontal scroll, two writes a line
        lda #$02
        sta DMAP1
        lda #<BG2HOFS
        sta BBAD1
        ldx #.loword(wavetab)
        stx A1T1L
        lda #^wavetab
        sta A1B1
        lda #$02
        sta HDMAEN

        ; the timer at line 120; NMI and the pads read for us
        ldx #120
        stx VTIMEL
        lda #$A1
        sta NMITIMEN
        cli
        lda #$0F
        sta INIDISP

main:   wai
        bra main

; ---- the checks, once ----
checks: ; the multiplier: 90 x 195 = 17550
        lda #90
        sta WRMPYA
        lda #195
        sta WRMPYB
        nop
        nop
        nop
        nop
        rep #$20
        .a16
        lda RDMPYL
        cmp #17550
        sep #$20
        .a8
        bne :+
        inc results + 0
:       ; the divider: 48879 / 45 = 1086, 9 left over
        ldx #48879
        stx WRDIVL
        lda #45
        sta WRDIVB
        ldx #8
:       dex
        bne :-
        rep #$20
        .a16
        lda RDDIVL
        cmp #1086
        bne :+
        lda RDMPYL
        cmp #9
        bne :+
        sep #$20
        .a8
        inc results + 1
:       sep #$20
        .a8
        ; all of work RAM above our page: each word its own address, then read back
        jsr wramtest
        ; the work RAM port: 7F:8000 written through 2180h, read back by long address
        ldx #$8000
        stx WMADDL
        lda #$01
        sta WMADDL + 2
        ldx #0
:       txa
        eor #$5A
        sta WMDATA
        inx
        cpx #256
        bne :-
        ldx #0
:       txa
        eor #$5A
        cmp $7F8000,x
        bne :+
        inx
        cpx #256
        bne :-
        inc results + 3
:       ; 16-bit decimal: 1999 + 0001 = 2000, 5000 - 0001 = 4999
        rep #$28
        .a16
        sed
        clc
        lda #$1999
        adc #$0001
        cmp #$2000
        bne :+
        sec
        lda #$5000
        sbc #$0001
        cmp #$4999
        bne :+
        cld
        sep #$20
        .a8
        inc results + 4
:       cld
        sep #$20
        .a8
        ; VRAM: 64 bytes to 7000h by DMA, read back by DMA into work RAM
        lda #$80
        sta VMAIN
        ldx #$7000
        stx VMADDL
        lda #$01
        sta DMAP0
        lda #<VMDATAL
        sta BBAD0
        ldx #.loword(vramtest)
        stx A1T0L
        lda #^vramtest
        sta A1B0
        ldx #64
        stx DAS0L
        lda #1
        sta MDMAEN
        ldx #$7000
        stx VMADDL
        lda RDVRAML             ; the first word read is read again: one word as a dummy
        lda RDVRAML + 1
        lda #$81                ; B to A, two registers
        sta DMAP0
        lda #<RDVRAML
        sta BBAD0
        ldx #VRAMBUF
        stx A1T0L
        stz A1B0
        ldx #64
        stx DAS0L
        lda #1
        sta MDMAEN
        ldx #0
:       lda VRAMBUF,x
        cmp vramtest,x
        bne :+
        inx
        cpx #64
        bne :-
        inc results + 5
:       jsr apucheck
        rts

; The sound processor: wait for its boot program to say AAh BBh, load
; spcprog at 0200h by the boot protocol, run it, and check what it
; answers: 12 x 13 = 9Ch, 1234h / 56h = 36h, 10h left. Then tell it to
; go on (A5h): it counts its timer 0 into ports 2-3. Each wait gives
; up after 65536 tries.
apucheck:
        sep #$20
        .a8
        ldx #0
:       dex
        beq @fail
        lda $2140
        cmp #$AA
        bne :-
        lda $2141
        cmp #$BB
        bne :-
        ldx #$0200
        stx $2142
        lda #1
        sta $2141               ; a block follows
        lda #$CC
        sta $2140
        jsr @echo
        bne @fail
        ldy #0
@byte:  lda spcprog,y
        sta $2141
        tya
        sta $2140
        jsr @echo
        bne @fail
        iny
        cpy #spcprog_end - spcprog
        bne @byte
        ldx #$0200
        stx $2142
        stz $2141               ; run
        tya
        inc a                   ; the last index plus two
        sta $2140
        jsr @echo
        bne @fail
        ldx #0
:       dex
        beq @fail
        lda $2140
        cmp #$5A
        bne :-
        lda $2141
        cmp #$9C
        bne @fail
        lda $2142
        cmp #$36
        bne @fail
        lda $2143
        cmp #$10
        bne @fail
        inc results + 6
@fail:  lda #$A5
        sta $2140
        rts
; wait for port 0 to read back A; Z set if it did
@echo:  ldx #0
:       dex
        beq :+
        cmp $2140
        bne :-
        rts
:       lda #1                  ; Z clear: it never did
        rts

; the program for the sound processor, at 0200h: tools/mkspctest.py
; makes it (the checks' answers, then three voices playing, then its
; timer and voice 0's envelope reported in the ports)
spcprog:
        .incbin "snes-spc.bin"
spcprog_end:

; every word of 7E:2000-7FFF:FFFF its own address (and bank), then checked
wramtest:
        rep #$20
        .a16
        ldx #$2000
:       txa
        sta $7E0000,x
        inx
        inx
        bne :-
        ldx #0
:       txa
        eor #$FFFF
        sta $7F0000,x
        inx
        inx
        bne :-
        ldx #$2000
:       txa
        cmp $7E0000,x
        bne @bad
        inx
        inx
        bne :-
        ldx #0
:       txa
        eor #$FFFF
        cmp $7F0000,x
        bne @bad
        inx
        inx
        bne :-
        sep #$20
        .a8
        inc results + 2
        rts
@bad:   sep #$20
        .a8
        rts

; ---- the NMI, every frame ----
nmi:    rep #$30
        .a16
        .i16
        pha
        phx
        phy
        phb
        phd
        lda #$0000
        tcd
        sep #$20
        .a8
        pha
        plb
        lda RDNMI

        ; the text map to VRAM 0400h, the sprites to OAM
        lda #$80
        sta VMAIN
        ldx #$0400
        stx VMADDL
        lda #$01
        sta DMAP0
        lda #<VMDATAL
        sta BBAD0
        ldx #MAP
        stx A1T0L
        stz A1B0
        ldx #$0800
        stx DAS0L
        lda #1
        sta MDMAEN
        ldx #0
        stx OAMADDL
        stz DMAP0
        lda #$04                ; OAMDATA
        sta BBAD0
        ldx #OAMBUF
        stx A1T0L
        ldx #544
        stx DAS0L
        lda #1
        sta MDMAEN
        lda #$02                ; HDMA again from the table's start
        sta HDMAEN

        ; count
        rep #$20
        .a16
        inc frame
        bne :+
        sep #$20
        .a8
        inc frame + 2
:       sep #$20
        .a8
        lda irqs
        sta irqshow
        stz irqs

        jsr draw
        jsr move
        jsr maths

        rep #$30
        .a16
        .i16
        pld
        plb
        ply
        plx
        pla
        rti

; ---- the colour maths for this frame ----
        .a8
        .i16
maths:  lda frame               ; bits 5-6: subtract, halve
        asl a
        and #$C0
        ora #$31                ; on BG1, the sprites (palettes 4-7), the backdrop
        sta CGADSUB
        lda frame               ; bits 7-8: the clip to black
        rol a
        lda frame + 1
        rol a
        asl a
        asl a
        asl a
        asl a
        asl a
        asl a
        and #$C0
        ora #$12                ; maths inside the colour window; the sub screen
        sta CGWSEL
        rts

irq:    sep #$20
        .a8
        pha
        lda TIMEUP
        inc irqs
        pla
        rti

; ---- the text ----
draw:   ldx #.loword(t_title)
        ldy #1 * 32 + 2
        jsr print
        ldx #.loword(t_frame)
        ldy #3 * 32 + 2
        jsr print
        lda frame + 2
        ldy #3 * 32 + 9
        jsr hex
        lda frame + 1
        jsr hex
        lda frame
        jsr hex
        ldx #.loword(t_boot)
        ldy #3 * 32 + 21
        jsr print
        lda boots
        ldy #3 * 32 + 26
        jsr hex
        ldx #.loword(t_irq)
        ldy #4 * 32 + 2
        jsr print
        lda irqshow
        ldy #4 * 32 + 15
        jsr hex
        ; the checks
        ldx #0
@chk:   phx
        rep #$20
        .a16
        txa
        asl a
        tax
        lda checknames,x
        sta ptr
        sep #$20
        .a8
        plx
        phx
        rep #$20
        .a16
        txa
        clc
        adc #6
        asl a
        asl a
        asl a
        asl a
        asl a
        adc #2
        tay
        sep #$20
        .a8
        ldx ptr
        jsr print
        plx
        phx
        lda results,x
        bne @ok
        ldx #.loword(t_bad)
        bra @put
@ok:    ldx #.loword(t_ok)
@put:   rep #$20
        .a16
        pla
        pha
        and #$00FF
        clc
        adc #6
        asl a
        asl a
        asl a
        asl a
        asl a
        adc #14
        tay
        sep #$20
        .a8
        jsr print
        plx
        inx
        cpx #7
        bne @chk
        ; the sound processor's timer count
        ldx #.loword(t_stim)
        ldy #13 * 32 + 2
        jsr print
        lda $2143
        ldy #13 * 32 + 15
        jsr hex
        lda $2142
        jsr hex
        ; voice 0's envelope, as the sound processor reads it from the DSP
        ldx #.loword(t_senv)
        ldy #13 * 32 + 21
        jsr print
        lda $2141
        ldy #13 * 32 + 25
        jsr hex
        ; the pads
        ldx #.loword(t_pad1)
        ldy #14 * 32 + 2
        jsr print
        rep #$20
        .a16
        lda JOY1L
        ldy #14 * 32 + 8
        jsr buttons
        sep #$20
        .a8
        ldx #.loword(t_pad2)
        ldy #15 * 32 + 2
        jsr print
        rep #$20
        .a16
        lda JOY2L
        ldy #15 * 32 + 8
        jsr buttons
        sep #$20
        .a8
        rts

; A (16-bit): the buttons, B in bit 15; Y: where. A letter for each held, else a dot
buttons:
        .a16
        sta tmp
        tya
        asl a
        tay
        ldx #0
:       asl tmp
        lda #'.'
        bcc :+
        lda btnletters,x
:       and #$00FF
        phx
        tyx
        sta MAP,x
        txy
        plx
        iny
        iny
        inx
        cpx #12
        bne :--
        rts
        .a8

; X: a string ending in 0; Y: the map cell (row * 32 + column)
print:  rep #$20
        .a16
        tya
        asl a
        tay
        sep #$20
        .a8
:       lda a:0,x
        beq :+
        sta MAP,y
        lda #0
        sta MAP + 1,y
        inx
        iny
        iny
        bra :-
:       rep #$20
        .a16
        tya
        lsr a
        tay
        sep #$20
        .a8
        rts

; A: a byte, shown as two hex digits at map cell Y; Y moves on two
hex:    pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr digit
        pla
        and #$0F
digit:  phx
        rep #$20
        .a16
        and #$000F
        tax
        tya
        asl a
        tay
        lda hexdigits,x
        and #$00FF
        sta MAP,y
        tya
        lsr a
        inc a
        tay
        sep #$20
        .a8
        plx
        rts

; ---- the sprites: four bouncing ----
move:   rep #$20
        .a16
        ldx #0
@one:   lda sprx,x
        clc
        adc sprdx,x
        cmp #240
        bcc :+
        lda sprdx,x
        eor #$FFFF
        inc a
        sta sprdx,x
        lda sprx,x
:       sta sprx,x
        lda spry,x
        clc
        adc sprdy,x
        cmp #200
        bcc :+
        lda sprdy,x
        eor #$FFFF
        inc a
        sta sprdy,x
        lda spry,x
:       sta spry,x
        ; to OAM: x, y, tile, attributes
        txa
        asl a
        tay
        sep #$20
        .a8
        lda sprx,x
        sta OAMBUF,y
        lda spry,x
        sta OAMBUF + 1,y
        lda sprtile,x
        sta OAMBUF + 2,y
        lda sprattr,x
        sta OAMBUF + 3,y
        rep #$20
        .a16
        inx
        inx
        cpx #8
        bne @one
        sep #$20
        .a8
        rts

.segment "RODATA"
zero:      .byte 0
t_title:   .byte "MACH65 SNES TEST", 0
t_frame:   .byte "FRAME", 0
t_irq:     .byte "IRQS A FRAME", 0
t_ok:      .byte "OK ", 0
t_bad:     .byte "BAD", 0
t_pad1:    .byte "PAD 1", 0
t_pad2:    .byte "PAD 2", 0
t_mul:     .byte "MULTIPLY", 0
t_div:     .byte "DIVIDE", 0
t_wram:    .byte "WORK RAM", 0
t_port:    .byte "RAM PORT", 0
t_dec:     .byte "DECIMAL", 0
t_vram:    .byte "VRAM DMA", 0
t_snd:     .byte "SOUND CPU", 0
t_stim:    .byte "SOUND TIMER", 0
t_senv:    .byte "ENV", 0
t_boot:    .byte "BOOT", 0
checknames: .word t_mul, t_div, t_wram, t_port, t_dec, t_vram, t_snd
hexdigits: .byte "0123456789ABCDEF"
btnletters: .byte "BYsSUDLRAXLR"
sprinit:   .word 40, 120, 200, 80          ; x
           .word 60, 100, 140, 170         ; y
           .word 1, $FFFF, 2, $FFFE        ; dx
           .word 1, 2, $FFFF, $FFFF        ; dy
sprtile:   .word 0, 0, 1, 2
sprattr:   .word $30, $32, $34, $36        ; priority 3, palettes 0-3
vramtest:  .repeat 64, i
           .byte (i * 37 + 11) & $FF
           .endrepeat
palette:   ; BG1 (colours 0-3), BG2 (32-39), then sprites at 128
           .word $2800, $7FFF, $03FF, $001F      ; dark blue, white, yellow, red
           .res 56, 0
           .word $0000, $7C00, $03E0, $001F, $0000, $7FE0, $03FF, $7C1F   ; BG2 palettes 0, 1
           .res 176, 0
           .word $0000, $001F, $00BF, $017F, $023F, $02FF, $0000, $7FFF   ; sprite palette 0: reds to yellow, white ring
           .word $1084, $03E0, $7FFF, $001F, $0000, $0000, $0000, $0000
           .word $0000, $7C00, $7D00, $7E00, $7F00, $7FE0, $0000, $03FF   ; 1: blues
           .word $0842, $7FE0, $0000, $001F, $0000, $0000, $0000, $0000
           .word $0000, $03E0, $13E0, $23E0, $33E0, $43E0, $0000, $7C1F   ; 2: greens
           .word $0842, $7FE0, $0000, $001F, $0000, $0000, $0000, $0000
           .word $0000, $0000, $0000, $0000, $0000, $0000, $0000, $0000   ; 3: the face
           .word $0421, $03FF, $7FFF, $001F, $0000, $0000, $0000, $0000
palette_end:
; the wave: 112 lines, a word a line, twice
wavetab:   .byte $80 | 112
           .repeat 112, i
           .word (((i * 9) .mod 32) - 16) & $3FF
           .endrepeat
           .byte $80 | 112
           .repeat 112, i
           .word ((16 - ((i * 9) .mod 32))) & $3FF
           .endrepeat
           .byte 0
bgtiles:   .incbin "snes-bg.bin"
bgtiles_end:
objtiles:  .incbin "snes-obj.bin"
objtiles_end:

.segment "HEADER"
           .byte "MACH65 SNES TEST     "   ; 21 bytes
           .byte $20                       ; LoROM, slow
           .byte $02                       ; ROM, RAM and a battery
           .byte $05                       ; 32 KB
           .byte $01                       ; 2 KB of RAM
           .byte $01, $00, $00             ; region, maker, version
           .word $FFFF, $0000              ; checksum's complement, checksum: tools/snesck.py fills them

.segment "VECTORS"
           ; native: 4 unused, COP, BRK, ABORT, NMI, 2 unused, IRQ
           .word 0, 0, .loword(stop), .loword(stop), .loword(stop), .loword(nmi), 0, .loword(irq)
           ; emulation: 4 unused, COP, 2 unused, ABORT, NMI, RESET, IRQ/BRK
           .word 0, 0, .loword(stop), 0, .loword(stop), .loword(stop), .loword(reset), .loword(stop)

.segment "CODE"
stop:      stp
