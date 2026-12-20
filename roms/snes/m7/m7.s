; mach65 -- our own SNES mode 7 test cartridge.
;
; A plane of 128 x 128 tiles (four tiles of our own: a framed square, a
; check, a diamond, a cross; the map a check of 8 x 8 tiles of the
; second and fourth, with the plane's edge in diamonds), turning a step a frame about a point near
; its corner, so that the screen also shows what lies outside the
; plane. Every 64 frames the picture flips sideways or back (M7SEL bit
; 0); every 128 the outside changes (M7SEL bits 7-6: the plane repeats,
; repeats, nothing, tile 0). For the model and the gateware against it,
; and as a picture to look at on a board.
;
; Written for mach65 from the published register descriptions
; (SNESDEV). Lone Dynamics Open License.

.p816
.smart

INIDISP  = $2100
BGMODE   = $2105
BG1HOFS  = $210D
BG1VOFS  = $210E
VMAIN    = $2115
VMADDL   = $2116
VMDATAL  = $2118
VMDATAH  = $2119
M7SEL    = $211A
M7A      = $211B
M7B      = $211C
M7C      = $211D
M7D      = $211E
M7X      = $211F
M7Y      = $2120
CGADD    = $2121
CGDATA   = $2122
TM       = $212C
NMITIMEN = $4200
HDMAEN   = $420C
RDNMI    = $4210

.segment "ZEROPAGE"
frame:   .res 2
tmp:     .res 2
tx:      .res 2
ty:      .res 2

.segment "CODE"
reset:  sei
        clc
        xce
        rep #$38
        .a16
        .i16
        ldx #$1FFF
        txs
        lda #$0000
        tcd
        sep #$20
        .a8
        pha
        plb
        lda #$80
        sta INIDISP
        stz NMITIMEN
        stz HDMAEN
        stz frame
        stz frame + 1

        ; the map, in VRAM's low bytes
        stz VMAIN               ; on after the low byte
        ldx #0
        stx VMADDL
        rep #$20
        .a16
:       txa
        and #$007F
        sta tx
        txa
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta ty
        lda tx
        beq @edge
        cmp #127
        beq @edge
        lda ty
        beq @edge
        cmp #127
        beq @edge
        lda tx
        lsr a
        lsr a
        lsr a
        sta tmp
        lda ty
        lsr a
        lsr a
        lsr a
        eor tmp
        and #$0001
        beq @t3
        lda #1
        bra @put
@t3:    lda #3
        bra @put
@edge:  lda #2
@put:   sep #$20
        .a8
        sta VMDATAL
        rep #$20
        .a16
        inx
        cpx #16384
        bne :-
        sep #$20
        .a8

        ; the four tiles' dots, in the high bytes
        lda #$80                ; on after the high byte
        sta VMAIN
        ldx #0
        stx VMADDL
:       lda tiles,x
        sta VMDATAH
        inx
        cpx #256
        bne :-

        ; the colours
        stz CGADD
        ldx #0
:       lda palette,x
        sta CGDATA
        inx
        cpx #18
        bne :-

        ; mode 7: the centre at (64, 64), the screen's middle on it
        lda #7
        sta BGMODE
        lda #64
        sta M7X
        stz M7X
        sta M7Y
        stz M7Y
        lda #$C0                ; -64: 1FC0h
        sta BG1HOFS
        lda #$1F
        sta BG1HOFS
        lda #$D0                ; -48: 1FD0h
        sta BG1VOFS
        lda #$1F
        sta BG1VOFS
        lda #$01
        sta TM
        jsr matrix
        lda #$80                ; NMI
        sta NMITIMEN
        lda #$0F
        sta INIDISP
main:   wai
        bra main

nmi:    rep #$30
        .a16
        .i16
        pha
        phx
        phy
        sep #$20
        .a8
        lda RDNMI
        rep #$20
        .a16
        inc frame
        sep #$20
        .a8
        jsr matrix
        rep #$30
        .a16
        .i16
        ply
        plx
        pla
        rti

; the matrix for this frame's angle (frame's low byte): A = D = cos,
; B = sin, C = -sin; and M7SEL from the frame count
        .a8
        .i16
matrix: rep #$20
        .a16
        lda frame
        and #$00FF
        asl a
        tax
        lda costab,x
        sep #$20
        .a8
        sta M7A
        xba
        sta M7A
        xba
        sta M7D
        xba
        sta M7D
        rep #$20
        .a16
        lda frame
        sec
        sbc #64
        and #$00FF
        asl a
        tax
        lda costab,x
        sep #$20
        .a8
        sta M7B
        xba
        sta M7B
        xba
        rep #$20
        .a16
        eor #$FFFF
        inc a
        sep #$20
        .a8
        sta M7C
        xba
        sta M7C
        ; M7SEL: bits 7-6 from frame bits 8-7, bit 0 from frame bit 6
        rep #$20
        .a16
        lda frame
        lsr a
        and #$00C0
        sta tmp
        lda frame
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        and #$0001
        ora tmp
        sep #$20
        .a8
        sta M7SEL
        rts

stop:   stp

.segment "RODATA"
costab:
           .word $0100, $0100, $0100, $00FF, $00FF, $00FE, $00FD, $00FC
           .word $00FB, $00FA, $00F8, $00F7, $00F5, $00F3, $00F1, $00EF
           .word $00ED, $00EA, $00E7, $00E5, $00E2, $00DF, $00DC, $00D8
           .word $00D5, $00D1, $00CE, $00CA, $00C6, $00C2, $00BE, $00B9
           .word $00B5, $00B1, $00AC, $00A7, $00A2, $009D, $0098, $0093
           .word $008E, $0089, $0084, $007E, $0079, $0073, $006D, $0068
           .word $0062, $005C, $0056, $0050, $004A, $0044, $003E, $0038
           .word $0032, $002C, $0026, $001F, $0019, $0013, $000D, $0006
           .word $0000, $FFFA, $FFF3, $FFED, $FFE7, $FFE1, $FFDA, $FFD4
           .word $FFCE, $FFC8, $FFC2, $FFBC, $FFB6, $FFB0, $FFAA, $FFA4
           .word $FF9E, $FF98, $FF93, $FF8D, $FF87, $FF82, $FF7C, $FF77
           .word $FF72, $FF6D, $FF68, $FF63, $FF5E, $FF59, $FF54, $FF4F
           .word $FF4B, $FF47, $FF42, $FF3E, $FF3A, $FF36, $FF32, $FF2F
           .word $FF2B, $FF28, $FF24, $FF21, $FF1E, $FF1B, $FF19, $FF16
           .word $FF13, $FF11, $FF0F, $FF0D, $FF0B, $FF09, $FF08, $FF06
           .word $FF05, $FF04, $FF03, $FF02, $FF01, $FF01, $FF00, $FF00
           .word $FF00, $FF00, $FF00, $FF01, $FF01, $FF02, $FF03, $FF04
           .word $FF05, $FF06, $FF08, $FF09, $FF0B, $FF0D, $FF0F, $FF11
           .word $FF13, $FF16, $FF19, $FF1B, $FF1E, $FF21, $FF24, $FF28
           .word $FF2B, $FF2F, $FF32, $FF36, $FF3A, $FF3E, $FF42, $FF47
           .word $FF4B, $FF4F, $FF54, $FF59, $FF5E, $FF63, $FF68, $FF6D
           .word $FF72, $FF77, $FF7C, $FF82, $FF87, $FF8D, $FF93, $FF98
           .word $FF9E, $FFA4, $FFAA, $FFB0, $FFB6, $FFBC, $FFC2, $FFC8
           .word $FFCE, $FFD4, $FFDA, $FFE1, $FFE7, $FFED, $FFF3, $FFFA
           .word $0000, $0006, $000D, $0013, $0019, $001F, $0026, $002C
           .word $0032, $0038, $003E, $0044, $004A, $0050, $0056, $005C
           .word $0062, $0068, $006D, $0073, $0079, $007E, $0084, $0089
           .word $008E, $0093, $0098, $009D, $00A2, $00A7, $00AC, $00B1
           .word $00B5, $00B9, $00BE, $00C2, $00C6, $00CA, $00CE, $00D1
           .word $00D5, $00D8, $00DC, $00DF, $00E2, $00E5, $00E7, $00EA
           .word $00ED, $00EF, $00F1, $00F3, $00F5, $00F7, $00F8, $00FA
           .word $00FB, $00FC, $00FD, $00FE, $00FF, $00FF, $0100, $0100
tiles:
           .byte 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 1
           .byte 1, 2, 2, 2, 2, 2, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1
           .byte 1, 2, 2, 2, 2, 2, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1
           .byte 1, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1
           .byte 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3
           .byte 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4
           .byte 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3
           .byte 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4, 3, 3, 4, 4
           .byte 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6
           .byte 6, 6, 6, 5, 5, 6, 6, 6, 6, 6, 5, 5, 5, 5, 6, 6
           .byte 6, 6, 5, 5, 5, 5, 6, 6, 6, 6, 6, 5, 5, 6, 6, 6
           .byte 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6
           .byte 7, 8, 8, 8, 8, 8, 8, 7, 8, 7, 8, 8, 8, 8, 7, 8
           .byte 8, 8, 7, 8, 8, 7, 8, 8, 8, 8, 8, 7, 7, 8, 8, 8
           .byte 8, 8, 8, 7, 7, 8, 8, 8, 8, 8, 7, 8, 8, 7, 8, 8
           .byte 8, 7, 8, 8, 8, 8, 7, 8, 7, 8, 8, 8, 8, 8, 8, 7
palette:
           .byte $00, $00, $FF, $7F, $08, $21, $1F, $00, $10, $00, $E0, $03, $00, $02, $00, $7C, $00, $40

.segment "HEADER"
           .byte "MACH65 SNES MODE 7   "   ; 21 bytes
           .byte $20                       ; LoROM, slow
           .byte $00                       ; ROM only
           .byte $05                       ; 32 KB
           .byte $00                       ; no RAM
           .byte $01, $00, $00             ; region, maker, version
           .word $FFFF, $0000              ; checksum's complement, checksum: tools/snesck.py fills them

.segment "VECTORS"
           ; native: 4 unused, COP, BRK, ABORT, NMI, 2 unused, IRQ
           .word 0, 0, .loword(stop), .loword(stop), .loword(stop), .loword(nmi), 0, .loword(stop)
           ; emulation: 4 unused, COP, 2 unused, ABORT, NMI, RESET, IRQ/BRK
           .word 0, 0, .loword(stop), 0, .loword(stop), .loword(stop), .loword(reset), .loword(stop)
