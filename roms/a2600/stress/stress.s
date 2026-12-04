; mach65 -- a 2600 program for the lockstep test only: it does random
; things to every part of the machine at random moments, so that the
; gateware and the model are compared on far more than a game does.
; What it shows is noise.
;
; Each line, after WSYNC, a random wait, then random writes to the
; TIA's registers (WSYNC, RSYNC and HMOVE among them; VSYNC only at
; the frame's start), random reads of its registers, of the RIOT's
; and of the cartridge's hotspots and memory ports ($1000-$11FF and
; $1FF0-$1FFF), the timer written and read, the ports' directions
; changed, read-modify-writes on strobes. The frame is 250 lines and
; its VSYNC.
;
; The same code works in every bank of a banked image: tools/a26stress.py
; makes the images of each board from this one, with a different byte
; at $1E00 in each bank, which the program shows.
;
; Written for mach65 (A26-FACTS). Lone Dynamics Open License.
;
; Sources: A26-FACTS, SPG (the registers), HORTON (the hotspots).

.segment "ZEROPAGE"
seed:   .res 2
lines:  .res 1
tmp:    .res 1
ptr:    .res 2

.segment "CODE"
reset:  sei
        cld
        ldx #0
        txa
clr:    sta $00,x
        inx
        bne clr
        dex
        txs
        lda #$a5
        sta seed
        lda #$3c
        sta seed+1
frame:  lda #2
        sta $00         ; VSYNC
        sta $02
        sta $02
        sta $02
        lda #0
        sta $00
        lda $1E00       ; this bank's byte
        sta $09         ; COLUBK
        lda #250
        sta lines
line:   sta $02         ; WSYNC
        jsr rnd
        and #7
        tax
wait:   dex
        bpl wait
        ; two random TIA writes (not VSYNC)
        jsr twr
        jsr twr
        ; a random TIA read
        jsr rnd
        and #$0f
        tax
        lda $30,x
        sta tmp
        ; one of eight other things
        jsr rnd
        and #7
        asl
        tax
        lda jt+1,x
        pha
        lda jt,x
        pha
        rts
next:   dec lines
        bne line
        jmp frame

twr:    jsr rnd
        and #$3f
        beq twr1
        cmp #$2d
        bcs twr1
        tax
        jsr rnd
        sta $00,x
twr1:   rts

; the eight
jt:     .word timer-1, timrd-1, ports-1, hot-1, cram-1, crd-1, rmw-1, ram-1
timer:  jsr rnd
        and #$1f
        ora #$80
        tax
        jsr rnd
        and #$3f
        sta $0294,x     ; $0294 to $0297 (and with A3, $029C to $029F; A5, A6 free)
        jmp next
timrd:  jsr rnd
        and #$0f
        tax
        lda $0284,x
        sta $81,x
        jmp next
ports:  jsr rnd
        sta $0281       ; SWACNT
        jsr rnd
        sta $0280       ; SWCHA
        lda $0280
        sta tmp
        jsr rnd
        sta $0283       ; SWBCNT
        jsr rnd
        sta $0282
        lda $0282
        lda $0285       ; TIMINT
        jsr rnd
        and #3
        tax
        sta $0284,x     ; PA7's edge
        jmp next
hot:    jsr rnd
        and #$1f
        tax
        jsr rnd
        bmi hot1
        lda $1FE0,x     ; $1FE0-$1FFF: every board's hotspots (but the vectors', which are no hotspot)
        jmp next
hot1:   and #1
        sta $1FE0,x     ; D0 random: FA's gate
        jmp next
cram:   jsr cptr
        jsr rnd
        ldy #0
        sta (ptr),y     ; $1000-$19FF: every board's memory ports
        jmp next
crd:    jsr cptr
        ldy #0
        lda (ptr),y
        sta tmp
        jmp next
cptr:   jsr rnd         ; a random address in $1000-$19FF
        sta ptr
        jsr rnd
        lsr
        lsr
        lsr
        lsr
        cmp #10
        bcc cptr1
        sbc #6
cptr1:  ora #$10
        sta ptr+1
        rts
rmw:    jsr rnd
        and #$2f
        tax
        inc $00,x       ; a read-modify-write: two writes to a TIA register, a strobe perhaps twice
        jmp next
ram:    jsr rnd
        and #$3f
        tax
        lda $C0,x
        eor tmp
        sta $C0,x
        jmp next

; xorshift (7, 9, 8) on 16 bits, period 65535 (the LFSR it replaces gave runs
; of values whose low bits followed the last one's, so the stress program
; reached only one hotspot in four)
rnd:    lda seed+1
        lsr
        lda seed
        ror
        eor seed+1
        sta seed+1      ; the high byte of x ^= x << 7
        ror
        eor seed
        sta seed        ; x ^= x >> 9, and the low byte of x ^= x << 7
        eor seed+1
        sta seed+1      ; x ^= x << 8
        rts

.segment "VECTORS"
        .word reset, reset, reset
