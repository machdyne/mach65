; Maus Run for the NES -- a map column's patterns, fast.
;
; When the camera moves on by 16 pixels, world.c sends the PPU a new
; map column: 14 cells, four patterns each. In C this loop took about
; 4000 cycles -- an eighth of a frame -- because cc65 works out the
; address of vbuf[l] afresh for every store. Here it is about 900. The
; C it replaces:
;
;     for (k = 0; k < 14; ++k) {
;         t = look[col_src[k]];           // the theme's tile for the cell
;         vbuf[l] = mt_tl[t];  vbuf[l + 1] = mt_bl[t];  l += 2;
;         vbuf[r] = mt_tr[t];  vbuf[r + 1] = mt_br[t];  r += 2;
;     }
;
; Sources: NESDEV-PPU (nametables).

.export _column_bytes
.exportzp _col_src, _col_look, _col_l, _col_r
.import _vbuf, _mt_tl, _mt_tr, _mt_bl, _mt_br

.segment "ZEROPAGE"
_col_src:  .res 2       ; the map column's row 1, in the cartridge RAM
_col_look: .res 2       ; the theme's tile for each tile id
_col_l:    .res 1       ; where in vbuf the left patterns go
_col_r:    .res 1       ; and the right
k:         .res 1

.segment "CODE"

_column_bytes:
    ldy #0
@cell:
    sty k
    lda (_col_src),y    ; the cell's tile id...
    tay
    lda (_col_look),y   ; ... as this theme draws it
    tay
    ldx _col_l
    lda _mt_tl,y
    sta _vbuf,x
    lda _mt_bl,y
    sta _vbuf+1,x
    inx
    inx
    stx _col_l
    ldx _col_r
    lda _mt_tr,y
    sta _vbuf,x
    lda _mt_br,y
    sta _vbuf+1,x
    inx
    inx
    stx _col_r
    ldy k
    iny
    cpy #14
    bne @cell
    rts
