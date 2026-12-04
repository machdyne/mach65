; mach65 -- the 2600's test cartridge: what every part of the machine
; does, on one screen, for a first look on a board and as the first
; program the simulation runs.
;
;   the top       sixteen bands, one hue each two lines, eight
;                 luminances along each: the palette
;   the middle    a playfield frame, 128 lines; player 0 (a ring, controller 1)
;                 and player 1 (a cross, controller 2), moved by the
;                 joysticks with HMOVE; the ball, which bounces about
;                 by itself; the background turns red while player 0
;                 touches the frame (a collision latch)
;   the bottom    eight blocks, lit for the console switches' bits
;                 (SWCHB, bit 7 left), and two for the fire buttons
;   the sound     controller 1's fire button: a tone, its distortion
;                 (AUDC) stepping through all sixteen once a second;
;                 controller 2's: a low buzz
;
; The frame is Atari's: 3 lines of VSYNC, 37 of blank, 192 of picture,
; 30 more, timed by the RIOT's timer.
;
; Written for mach65 from the published register descriptions
; (A26-FACTS, SPG). Lone Dynamics Open License.
;
; Sources: A26-FACTS, SPG (the registers, the frame, the standard
; positioning routine).

VSYNC  = $00
VBLANK = $01
WSYNC  = $02
NUSIZ0 = $04
NUSIZ1 = $05
COLUP0 = $06
COLUP1 = $07
COLUPF = $08
COLUBK = $09
CTRLPF = $0A
PF0    = $0D
PF1    = $0E
PF2    = $0F
RESP0  = $10
RESP1  = $11
RESBL  = $14
AUDC0  = $15
AUDC1  = $16
AUDF0  = $17
AUDF1  = $18
AUDV0  = $19
AUDV1  = $1A
GRP0   = $1B
GRP1   = $1C
ENABL  = $1F
HMP0   = $20
HMP1   = $21
HMBL   = $24
HMOVE  = $2A
HMCLR  = $2B
CXCLR  = $2C
CXP0FB = $02
INPT4  = $0C
INPT5  = $0D
SWCHA  = $0280
SWCHB  = $0282
INTIM  = $0284
TIM64T = $0296

.segment "ZEROPAGE"
x0:     .res 1          ; player 0's column
y0:     .res 1          ; and step in the middle band, 0 to 63
x1:     .res 1
y1:     .res 1
bx:     .res 1          ; the ball
by:     .res 1
bdx:    .res 1          ; +1 or -1
bdy:    .res 1
frame:  .res 1
hit:    .res 1
tone:   .res 1
tmp:    .res 1
line:   .res 1
sw:     .res 1

.segment "CODE"
reset:  sei
        cld
        ldx #0
        txa
clear:  dex
        txs
        pha
        bne clear       ; every byte of $00 to $FF, the TIA's registers too
        lda #40
        sta x0
        lda #110
        sta x1
        lda #28
        sta y0
        sta y1
        lda #80
        sta bx
        lda #30
        sta by
        lda #1
        sta bdx
        sta bdy

frame_top:
        ; ---- VSYNC, 3 lines ----
        lda #2
        sta VBLANK
        sta VSYNC
        sta WSYNC
        sta WSYNC
        sta WSYNC
        lda #0
        sta VSYNC
        lda #45         ; 37 lines of 76 cycles, in 64-cycle steps (with the WSYNC after)
        sta TIM64T

        ; ---- the game's work, in the blank ----
        inc frame
        jsr joystick
        jsr ball
        jsr sound
        lda SWCHB
        sta sw

        ; place the three objects
        ldx #0
        lda x0
        jsr place
        ldx #1
        lda x1
        jsr place
        ldx #4
        lda bx
        jsr place
        sta WSYNC
        sta HMOVE

wait1:  lda INTIM
        bne wait1
        sta WSYNC
        lda #0
        sta VBLANK

        ; ---- the bars: 16 hues, two lines each; along each line the eight luminances: 32 lines ----
        ldy #0
bars:   sta WSYNC
        tya
        asl
        asl
        asl
        and #$f0        ; the hue, from the line pair
        clc
        nop
        nop
        nop
        nop             ; the first write on cycle 23: pixel 1; then one every 5 cycles, 15 pixels
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        adc #2
        sta COLUBK
        iny
        cpy #32
        bne bars
        sta WSYNC
        lda #0
        sta COLUBK

        ; ---- the middle: 64 steps of two lines ----
        lda #$31        ; reflect, ball 8 wide
        sta CTRLPF
        lda #$1E
        sta COLUPF
        lda #$44
        sta COLUP0
        lda #$C8
        sta COLUP1
        lda #0
        sta line
mid:    sta WSYNC
        ; the frame: full lines at top and bottom, sides elsewhere
        lda line
        beq full
        cmp #63
        beq full
        lda #$10
        sta PF0
        lda #0
        sta PF1
        sta PF2
        beq objs
full:   lda #$FF
        sta PF0
        sta PF1
        sta PF2
objs:   ; player 0: 8 steps of the ring from y0
        lda line
        sec
        sbc y0
        cmp #8
        bcs no0
        tax
        lda ring,x
        bne set0
no0:    lda #0
set0:   sta GRP0
        sta WSYNC
        lda line
        sec
        sbc y1
        cmp #8
        bcs no1
        tax
        lda cross,x
        bne set1
no1:    lda #0
set1:   sta GRP1
        lda line
        sec
        sbc by
        cmp #3
        lda #0
        bcs noball
        lda #2
noball: sta ENABL
        lda hit
        beq nohit
        lda #$42
        sta COLUBK
nohit:  inc line
        lda line
        cmp #64
        bne mid

        sta WSYNC
        lda #0
        sta PF0
        sta PF1
        sta PF2
        sta GRP0
        sta GRP1
        sta ENABL
        sta COLUBK
        ; collision for the next frame
        lda CXP0FB
        and #$80
        sta hit
        sta CXCLR

        ; ---- the bottom: the switches as blocks of playfield, 24 lines ----
        lda #0
        sta CTRLPF
        lda #$0E
        sta COLUPF
        ldy #24
sws:    sta WSYNC
        lda sw
        sta PF1         ; bit 7 at the left, PF1's order
        lda INPT4
        and #$80
        sta tmp
        lda INPT5
        and #$80
        lsr
        ora tmp
        sta PF2         ; ... PF2's D7 and D6 at the right of the left half
        dey
        bne sws
        sta WSYNC
        lda #0
        sta PF1
        sta PF2
        ldy #5
pad:    sta WSYNC
        dey
        bne pad

        ; ---- 30 lines more ----
        lda #2
        sta VBLANK
        lda #35
        sta TIM64T
wait2:  lda INTIM
        bne wait2
        sta WSYNC
        jmp frame_top

; ---- joysticks: SWCHA, 0 pressed; right 7, left 6, down 5, up 4 (and 3 to 0 for controller 2)
joystick:
        lda SWCHA
        sta tmp
        lda frame
        and #1
        bne jdone       ; every other frame
        ldx #0
        jsr move
        asl tmp
        asl tmp
        asl tmp
        asl tmp
        ldx #2
        jsr move
jdone:  rts
move:   lda tmp
        bmi nr
        inc x0,x
nr:     lda tmp
        and #$40
        bne nl
        dec x0,x
nl:     lda tmp
        and #$20
        bne nd
        lda y0,x
        cmp #55
        bcs nd
        inc y0,x
nd:     lda tmp
        and #$10
        bne nu
        lda y0,x
        cmp #2
        bcc nu
        dec y0,x
nu:     ; keep the column in 8 to 150
        lda x0,x
        cmp #8
        bcs n1
        lda #8
n1:     cmp #151
        bcc n2
        lda #150
n2:     sta x0,x
        rts

; ---- the ball bounces inside the frame ----
ball:   lda bx
        clc
        adc bdx
        sta bx
        cmp #10
        beq bflipx
        cmp #145
        bne bxok
bflipx: lda #0
        sec
        sbc bdx
        sta bdx
bxok:   lda by
        clc
        adc bdy
        sta by
        cmp #2
        beq bflipy
        cmp #60
        bne byok
bflipy: lda #0
        sec
        sbc bdy
        sta bdy
byok:   rts

; ---- sound ----
sound:  lda INPT4
        bmi s0off
        lda frame
        and #$3c
        lsr
        lsr
        sta AUDC0       ; through all sixteen, four frames each
        lda #8
        sta AUDF0
        lda #12
        sta AUDV0
        bne s1
s0off:  lda #0
        sta AUDV0
s1:     lda INPT5
        bmi s1off
        lda #6
        sta AUDC1
        lda #20
        sta AUDF1
        lda #10
        sta AUDV1
        rts
s1off:  lda #0
        sta AUDV1
        rts

; ---- put object X (0 player 0, 1 player 1, 4 the ball) at column A ----
; the usual way: a loop of 15 colour clocks a pass, then the rest by HMOVE
place:  sec
        sta WSYNC
div:    sbc #15
        bcs div
        eor #7
        asl
        asl
        asl
        asl
        sta HMP0,x
        sta RESP0,x
        rts

.segment "RODATA"
ring:   .byte %00111100, %01100110, %11000011, %10000001, %10000001, %11000011, %01100110, %00111100
cross:  .byte %00011000, %00011000, %00011000, %11111111, %11111111, %00011000, %00011000, %00011000

.segment "VECTORS"
        .word reset, reset, reset
