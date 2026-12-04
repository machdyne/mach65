; mach65 -- our own NES test cartridge.
;
; What it shows, and what each part exercises:
;   - text and a frame counter that counts every frame (NMI, the
;     address and data ports)
;   - twelve colours in blocks (the four background palettes)
;   - sprites that move a dot a frame (sprite memory, sprite DMA)
;   - below a dividing line, a band that scrolls sideways a dot a
;     frame (sprite 0's hit, the scroll port in mid-frame, two name
;     tables). If the display shows every frame once, the band moves
;     evenly; a repeated or dropped frame is a visible jerk.
;   - both controllers' buttons
;   - a note a second on a pulse channel, four pitches in turn, and
;     between them the same note an octave lower on the triangle
;     (the frame counter's clocks, envelope, length and linear counters)
; It draws with the picture unit switched on in every frame, so every
; other frame is the short one.
;
; Written for mach65 from the published register descriptions
; (NESDEV-PPU, NESDEV-CPU). Lone Dynamics Open License.

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
OAMADDR   = $2003
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
OAMDMA    = $4014
JOY1      = $4016
JOY2      = $4017
OAM       = $0200

.segment "HEADER"
        .byte "NES", $1A
        .byte 1                 ; 16 KB program
        .byte 1                 ; 8 KB patterns
        .byte $01               ; no mapper; name tables side by side
        .res 9, 0

.segment "ZEROPAGE"
frame:  .res 3
scroll: .res 2
seen:   .res 1
pads:   .res 2
ptr:    .res 2
tmp:    .res 1
sprx:   .res 4
spry:   .res 4
sprdx:  .res 4
sprdy:  .res 4

.segment "CODE"
reset:  sei
        cld
        ldx #$40
        stx JOY2                ; no frame interrupt
        ldx #$FF
        txs
        inx
        stx PPUCTRL
        stx PPUMASK
        stx $4010
        bit PPUSTATUS
:       bit PPUSTATUS           ; two frames for the picture unit to settle
        bpl :-
        txa
:       sta $00,x
        sta $0200,x
        sta $0300,x
        inx
        bne :-
:       bit PPUSTATUS
        bpl :-

        ; palettes
        lda #$3F
        sta PPUADDR
        lda #$00
        sta PPUADDR
        ldx #0
:       lda palette,x
        sta PPUDATA
        inx
        cpx #32
        bne :-

        ; both name tables blank
        lda #$20
        sta PPUADDR
        lda #$00
        sta PPUADDR
        ldy #8
        ldx #0
        txa
:       sta PPUDATA
        inx
        bne :-
        dey
        bne :-

        ; the text
        ldx #0
text:   lda strings,x
        beq textend
        sta PPUADDR
        inx
        lda strings,x
        sta PPUADDR
        inx
:       lda strings,x
        inx
        cmp #0
        beq text
        sta PPUDATA
        bne :-
textend:

        ; the colour blocks: rows 8 to 11, three colours in each palette's quarter
        ldy #0                  ; row
blkrow: lda blkhi,y
        sta PPUADDR
        lda blklo,y
        sta PPUADDR
        ldx #0
:       lda blktiles,x
        sta PPUDATA
        inx
        cpx #32
        bne :-
        iny
        cpy #4
        bne blkrow

        ; the dividing line (row 18) and the band (rows 19 to 27), in both name tables
        lda #$20
        jsr band
        lda #$24
        jsr band

        ; attributes: the blocks' palettes, and the band's
        lda #$23
        jsr attrs
        lda #$27
        jsr attrs

        ; sprites: number 0 marks the dividing line, four more move about
        ldx #0
:       lda sprinit,x
        sta OAM,x
        inx
        cpx #20
        bne :-
        lda #$F0                ; the rest below the picture
:       sta OAM,x
        inx
        bne :-
        ldx #3
:       lda sprx0,x
        sta sprx,x
        lda spry0,x
        sta spry,x
        lda #1
        sta sprdx,x
        sta sprdy,x
        dex
        bpl :-

        lda #$0F                ; the four tone channels on
        sta $4015

        lda #0
        sta PPUSCROLL
        sta PPUSCROLL
        lda #$80                ; NMI at each frame's end
        sta PPUCTRL
        lda #$1E                ; background and sprites on
        sta PPUMASK

main:   lda seen                ; a frame's NMI has run
        beq main
        lda #0
        sta seen
:       bit PPUSTATUS           ; last frame's hit is cleared before the picture
        bvs :-
:       bit PPUSTATUS           ; this frame's: the dividing line is being drawn
        bvc :-
        lda scroll              ; from here down, the band's scroll
        sta PPUSCROLL
        lda #0
        sta PPUSCROLL
        lda scroll+1
        and #1
        ora #$80
        sta PPUCTRL

        inc scroll              ; a dot further each frame, through both name tables
        bne :+
        inc scroll+1
:
        ldx #3                  ; the sprites bounce in the upper part
move:   lda sprx,x
        clc
        adc sprdx,x
        sta sprx,x
        cmp #240
        bcs :+
        cmp #8
        bcs :++
:       lda sprdx,x
        eor #$FF
        clc
        adc #1
        sta sprdx,x
:       lda spry,x
        clc
        adc sprdy,x
        sta spry,x
        cmp #128
        bcs :+
        cmp #16
        bcs :++
:       lda sprdy,x
        eor #$FF
        clc
        adc #1
        sta sprdy,x
:       txa
        asl
        asl
        tay
        lda spry,x
        sta OAM+4,y
        lda sprx,x
        sta OAM+7,y
        dex
        bpl move

        lda #1                  ; the controllers
        sta JOY1
        lda #0
        sta JOY1
        ldx #8
:       lda JOY1
        lsr
        rol pads
        lda JOY2
        lsr
        rol pads+1
        dex
        bne :-

        lda frame               ; every 64 frames a note
        and #$3F
        bne :+
        lda frame
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        tax
        lda #$84                ; half duty, the envelope falling
        sta $4000
        lda #$08                ; no sweep
        sta $4001
        lda notes,x
        sta $4002
        lda #$08
        sta $4003
:       lda frame               ; and halfway between, the triangle
        and #$3F
        cmp #$20
        bne :+
        lda frame
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        tax
        lda #$20                ; for 32 quarter frames
        sta $4008
        lda notes,x
        sta $400A
        lda #$08
        sta $400B
:       jmp main

; a = high byte of the name table
band:   sta tmp
        ora #$02
        sta PPUADDR
        lda #$40                ; row 18
        sta PPUADDR
        ldx #32
        lda #$07
:       sta PPUDATA
        dex
        bne :-
        ldy #0                  ; rows 19 to 27: nine rows, each of one tile or of text
brow:   ldx #32
        lda bandrows,y
        bne bfill
        tya                     ; a row of text: this table's half of the line
        pha
        lda tmp
        cmp #$24
        beq :+
        ldy #0
        beq btxt
:       ldy #32
btxt:   lda bandtext,y
        sta PPUDATA
        iny
        dex
        bne btxt
        pla
        tay
        jmp bnext
bfill:  sta PPUDATA
        dex
        bne bfill
bnext:  iny
        cpy #9
        bne brow
        rts

; a = high byte of the attribute table
attrs:  pha
        sta PPUADDR
        lda #$D0                ; rows 8 to 15: a palette to each quarter of the width
        sta PPUADDR
        ldx #0
:       txa
        lsr
        tay
        lda quarter,y
        sta PPUDATA
        inx
        cpx #8
        bne :-
        pla
        sta PPUADDR
        lda #$E0                ; rows 16 down: the band, a palette a row of bytes
        sta PPUADDR
        ldx #0
:       lda bandattr,x
        sta PPUDATA
        inx
        cpx #24
        bne :-
        rts

hex:    pha
        lsr
        lsr
        lsr
        lsr
        jsr nib
        pla
nib:    and #$0F
        cmp #10
        bcc :+
        adc #6
:       adc #$30
        sta PPUDATA
        rts

nmi:    pha
        txa
        pha
        tya
        pha
        lda #0
        sta OAMADDR
        lda #>OAM
        sta OAMDMA              ; the sprites, by DMA
        lda #$20                ; the frame counter, row 4
        sta PPUADDR
        lda #$88
        sta PPUADDR
        lda frame+2
        jsr hex
        lda frame+1
        jsr hex
        lda frame
        jsr hex
        lda #$20                ; the buttons, row 5
        sta PPUADDR
        lda #$A8
        sta PPUADDR
        lda pads
        jsr buttons
        lda #$20
        sta PPUADDR
        lda #$B6
        sta PPUADDR
        lda pads+1
        jsr buttons
        lda #$80                ; the upper part does not scroll
        sta PPUCTRL
        lda #0
        sta PPUSCROLL
        sta PPUSCROLL
        inc frame
        bne :+
        inc frame+1
        bne :+
        inc frame+2
:       lda #1
        sta seen
        pla
        tay
        pla
        tax
        pla
irq:    rti

; a = eight buttons, the first read in bit 7: A B Select Start Up Down Left Right
buttons:
        sta tmp
        ldx #0
:       asl tmp
        lda #'.'
        bcc :+
        lda btnname,x
:       sta PPUDATA
        inx
        cpx #8
        bne :--
        rts

.segment "RODATA"
palette:
        .byte $0F,$30,$10,$00,  $0F,$16,$27,$28,  $0F,$1A,$2C,$12,  $0F,$14,$24,$36
        .byte $0F,$30,$16,$27,  $0F,$30,$2A,$1A,  $0F,$30,$21,$11,  $0F,$30,$24,$14
strings:
        .byte $20,$48, "MACH65 TEST     NES", 0
        .byte $20,$82, "FRAME", 0
        .byte $20,$A2, "PAD 1", 0
        .byte $20,$B1, "PAD2", 0
        .byte $20,$E2, "12 COLOURS, 4 PALETTES:", 0
        .byte $21,$A2, "SOUND: A NOTE A SECOND", 0
        .byte $21,$C2, "SPRITES MOVE A DOT A FRAME", 0
        .byte $22,$02, "BELOW: SCROLLS A DOT A FRAME", 0
        .byte 0
btnname:
        .byte "ABSTUDLR"
notes:  .byte 253, 213, 169, 126    ; A, C, E, A: 440 to 880 Hz on a pulse channel, an octave lower on the triangle
blkhi:  .byte $21,$21,$21,$21
blklo:  .byte $00,$20,$40,$60
blktiles:
        .byte 0,$01,$01,$02,$02,$03,$03,0,  0,$01,$01,$02,$02,$03,$03,0
        .byte 0,$01,$01,$02,$02,$03,$03,0,  0,$01,$01,$02,$02,$03,$03,0
quarter:
        .byte $00,$55,$AA,$FF
bandrows:
        .byte $04,$00,$05,$05,$06,$0A,$0B,$04,$04   ; 0: the text row
bandattr:
        .byte $00,$00,$00,$00,$00,$00,$00,$00       ; rows 16-19
        .byte $55,$55,$55,$55,$55,$55,$55,$55       ; rows 20-23
        .byte $AA,$AA,$AA,$AA,$AA,$AA,$AA,$AA       ; rows 24-27
bandtext:
        .byte "  EVERY FRAME SHOWN ONCE: THIS  "
        .byte "MOVES EVENLY, WITHOUT A JERK    "
sprinit:
        .byte 143, $09, $00, 4      ; number 0, on the dividing line
        .byte  40, $08, $00, 40
        .byte  60, $08, $01, 90
        .byte  80, $08, $02, 150
        .byte 100, $08, $03, 200
sprx0:  .byte 40, 90, 150, 200
spry0:  .byte 40, 60, 80, 100

.segment "VECTORS"
        .word nmi, reset, irq

.segment "CHR"
        .incbin "test.chr"
