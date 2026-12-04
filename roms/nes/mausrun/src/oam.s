; Maus Run for the NES -- putting sprites into the sprite table, fast.
;
; spr16() and spr8() run for everything on the screen, every frame,
; and in C they took about 600 cycles a call -- a fifth of the game's
; time. Here they take about 150. What they do is in sprites.c's
; comments; the C they replace was:
;
;     void spr8(u8 pattern) {
;         u16 sx = spr_x - cam_x;
;         if (sx >= 256 || spr_y < 0 || spr_y > 231) return;
;         put(sx, spr_y - 1, pattern);        // OAM's y is the line above
;     }
;     void spr16(u8 sprite) {
;         u8 p = spr_base[sprite], l = p, r = p + 1;
;         if (spr_attr & SPR_FLIP) { l = p + 1; r = p; }
;         // each of the four 8 x 8s, if it is on the screen
;         put(sx, y, l); put(sx + 8, y, r); put(sx, y + 8, l + 2); put(sx + 8, y + 8, r + 2);
;     }
;
; Both are __fastcall__: C passes the argument in A.
;
; Sources: NESDEV-PPU (the sprite table).

.export _spr16, _spr8
.exportzp _oam_i
.import _spr_x, _spr_y, _spr_attr, _cam_x, _spr_base

OAM = $0200

.segment "ZEROPAGE"
_oam_i: .res 1          ; where the next sprite goes: 4, 8 .. 252
sx:     .res 1          ; the screen x
yt:     .res 1          ; OAM y of the top row
pl:     .res 1          ; the left column's pattern
pr:     .res 1          ; the right column's
cols:   .res 1          ; bit 0: the left column shows, bit 1: the right
rows:   .res 1          ; bit 0: the top row shows, bit 1: the bottom

.segment "CODE"

.segment "ZEROPAGE"
tx: .res 1
.segment "CODE"

; put one sprite in the table: at screen x X, OAM y A, pattern Y
put:
    stx tx
    ldx _oam_i
    sta OAM,x
    tya
    sta OAM+1,x
    lda _spr_attr
    sta OAM+2,x
    lda tx
    sta OAM+3,x
    txa
    clc
    adc #4
    bne :+
    lda #4              ; (slot 0 is sprite 0's)
:   sta _oam_i
    rts

_spr8:
    tay                 ; the pattern
    lda _spr_x
    sec
    sbc _cam_x
    tax                 ; the screen x...
    lda _spr_x+1
    sbc _cam_x+1
    bne @off            ; ... if it is 0-255
    lda _spr_y+1
    bne @off            ; y 0-255...
    lda _spr_y
    cmp #232
    bcs @off            ; ... and 231 at most
    sbc #0              ; (carry clear: minus one) OAM's y is the line above
    jmp put
@off:
    rts

_spr16:
    tax
    lda _spr_base,x     ; its first pattern
    sta pl
    sta pr
    lda _spr_attr
    and #$40            ; mirrored?
    bne @flip
    inc pr              ; no: left p, right p + 1
    bne @x              ; (always)
@flip:
    inc pl              ; yes: left p + 1, right p
@x:
    ; the screen x: -8 .. 255 shows at least one column
    lda _spr_x
    sec
    sbc _cam_x
    sta sx
    lda _spr_x+1
    sbc _cam_x+1
    beq @x_on
    cmp #$FF
    bne @out
    lda sx
    cmp #$F8
    bcc @out            ; left of -8: nothing shows
    lda #2              ; -8 .. -1: the right column only
    bne @x_done
@out:
    rts
@x_on:
    lda sx
    cmp #$F8
    lda #3              ; both columns...
    bcc @x_done
    lda #1              ; ... or, from 248, the left one only
@x_done:
    sta cols

    ; the y: -8 .. 231 shows at least one row
    lda _spr_y+1
    beq @y_on
    cmp #$FF
    bne @out
    lda _spr_y
    cmp #$F8
    bcc @out
    lda #2              ; -8 .. -1: the bottom row only
    bne @y_done
@y_on:
    lda _spr_y
    cmp #232
    bcs @out
    cmp #224
    lda #3              ; both rows...
    bcc @y_done
    lda #1              ; ... or, from 224, the top one only
@y_done:
    sta rows
    lda _spr_y
    sec
    sbc #1
    sta yt

    lsr rows            ; the top row?
    bcc @bottom
    lsr cols
    php
    bcc @tr
    ldx sx
    ldy pl
    lda yt
    jsr put
@tr:
    plp
    rol cols            ; (put the bit back for the bottom row)
    lda cols
    and #2
    beq @bottom
    lda sx
    clc
    adc #8
    tax
    ldy pr
    lda yt
    jsr put
@bottom:
    lsr rows
    bcc @off
    lda yt
    clc
    adc #8
    sta yt
    lsr cols
    bcc @br
    ldx sx
    lda pl
    clc
    adc #2
    tay
    lda yt
    jsr put
@br:
    lda cols
    and #1              ; (shifted down: was bit 1)
    beq @off
    lda sx
    clc
    adc #8
    tax
    lda pr
    clc
    adc #2
    tay
    lda yt
    jmp put
@off:
    rts
