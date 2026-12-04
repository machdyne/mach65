; mach65 -- a cartridge that works the main memory the way a game
; does, and checks it: for a new kind of main memory on a board.
;
; The program: 8 KB of the cartridge is a table of numbers. The
; processor adds all 8192 up, hopping through the table in steps of
; 1573 bytes, so that every instruction it fetches and every number it
; reads are in different places of the memory; a pass takes a quarter
; of a second. The sum is known. The screen shows
;
;       PASSES 0123  ERRORS 0000
;
; in hexadecimal, counted up after every pass. ERRORS must stay 0000.
;
; The picture: all of the screen under the two lines of text is
; filled with letters, every one different from the one before it, and
; 64 sprites stand in eight rows of eight; every few seconds the
; picture is moved a dot to the left, eight times, and jumps back.
; Wrong letters, flickering letters or broken letters are pattern
; bytes read wrong.
;
; Written for mach65 from the published register descriptions
; (NESDEV-PPU, NESDEV-CPU, NESDEV-INES). Lone Dynamics Open License.

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
OAMADDR   = $2003
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
OAMDMA    = $4014

STEP = 1573                     ; odd: all 8192 places are visited

.segment "HEADER"
        .byte "NES", $1A
        .byte 1                 ; 16 KB program
        .byte 1                 ; 8 KB patterns
        .byte $00               ; no mapper
        .res 9, 0

.segment "ZEROPAGE"
ptr:    .res 2
sum:    .res 2
cnt:    .res 2
passes: .res 2
errors: .res 2
frames: .res 2
cur:    .res 1
rowv:   .res 1
rows:   .res 1

; the table, and its sum worked out here
.segment "TABLE"
        seed  .set 12345
        total .set 0
        .repeat 8192
        seed  .set (seed * 25173 + 13849) & $FFFF
        .byte seed >> 8
        total .set (total + (seed >> 8)) & $FFFF
        .endrepeat

.segment "CODE"
reset:  sei
        cld
        ldx #$40
        stx $4017               ; no frame interrupt
        ldx #$FF
        txs
        inx
        stx PPUCTRL
        stx PPUMASK
        txa
zp:     sta $00,x
        inx
        bne zp
        bit PPUSTATUS
w1:     bit PPUSTATUS
        bpl w1
w2:     bit PPUSTATUS
        bpl w2
        ; colours: black and white for the letters, black and yellow for the sprites
        lda #$3F
        sta PPUADDR
        lda #$00
        sta PPUADDR
        ldx #0
pal:    lda colours,x
        sta PPUDATA
        inx
        cpx #32
        bne pal
        ; the letters: 30 rows of 32, each five further on than the one before, each row three
        lda #$20
        sta PPUADDR
        lda #$00
        sta PPUADDR
        lda #30
        sta rows
row:    lda rowv
        sta cur
        ldx #32
let:    lda cur
        and #$3F
        clc
        adc #$20
        sta PPUDATA
        lda cur
        clc
        adc #5
        sta cur
        dex
        bne let
        lda rowv
        clc
        adc #3
        sta rowv
        dec rows
        bne row
        ldx #64                 ; attributes
        lda #0
att:    sta PPUDATA
        dex
        bne att
        ; two rows cleared for the text, and the text
        lda #$20
        sta PPUADDR
        lda #$20
        sta PPUADDR
        ldx #96
        lda #$20
blk:    sta PPUDATA
        dex
        bne blk
        lda #$20
        sta PPUADDR
        lda #$43
        sta PPUADDR
        ldx #0
txt:    lda text,x
        beq spr
        sta PPUDATA
        inx
        bne txt
        ; 64 sprites in $0200: eight rows of eight
spr:    ldx #0
        ldy #0                  ; the sprite's number
sp1:    tya
        and #$38                ; row * 8
        asl
        clc
        adc #56
        sta $0200,x             ; y: 56, 72, ...
        tya
        clc
        adc #$41
        and #$5F
        ora #$40
        sta $0201,x             ; its letter
        lda #0
        sta $0202,x
        tya
        and #$07
        asl
        asl
        asl
        asl
        asl
        clc
        adc #12
        sta $0203,x             ; x: 12, 44, ...
        inx
        inx
        inx
        inx
        iny
        cpy #64
        bne sp1
        lda #$80
        sta PPUCTRL             ; the interrupt at every frame's end

        ; the passes
pass:   lda #0
        sta sum
        sta sum+1
        sta cnt
        sta cnt+1
        sta ptr
        lda #$C0
        sta ptr+1
        ldy #0
add:    lda (ptr),y
        clc
        adc sum
        sta sum
        bcc nc
        inc sum+1
nc:     clc
        lda ptr
        adc #<STEP
        sta ptr
        lda ptr+1
        adc #>STEP
        and #$1F
        ora #$C0
        sta ptr+1
        inc cnt
        bne add
        inc cnt+1
        lda cnt+1
        cmp #$20
        bne add
        lda sum
        cmp #<total
        bne wrong
        lda sum+1
        cmp #>total
        bne wrong
        inc passes
        bne pass
        inc passes+1
        jmp pass
wrong:  inc errors
        bne pass
        inc errors+1
        jmp pass

; every frame: the sprites, the two counts, the picture's place
nmi:    pha
        txa
        pha
        tya
        pha
        lda #0
        sta OAMADDR
        lda #$02
        sta OAMDMA
        lda #$20
        sta PPUADDR
        lda #$4A
        sta PPUADDR
        lda passes+1
        jsr hex2
        lda passes
        jsr hex2
        lda #$20
        sta PPUADDR
        lda #$57
        sta PPUADDR
        lda errors+1
        jsr hex2
        lda errors
        jsr hex2
        inc frames
        bne n1
        inc frames+1
n1:     lda #$80
        sta PPUCTRL
        lda frames              ; a dot further every 32 frames, eight times
        lsr
        lsr
        lsr
        lsr
        lsr
        sta PPUSCROLL
        lda #0
        sta PPUSCROLL
        lda #$1E
        sta PPUMASK
        pla
        tay
        pla
        tax
        pla
irq:    rti

hex2:   pha
        lsr
        lsr
        lsr
        lsr
        tax
        lda hexd,x
        sta PPUDATA
        pla
        and #$0F
        tax
        lda hexd,x
        sta PPUDATA
        rts

.segment "RODATA"
text:   .byte "PASSES 0000  ERRORS 0000", 0
hexd:   .byte "0123456789ABCDEF"
colours:
        .byte $0F,$30,$30,$30, $0F,$30,$30,$30, $0F,$30,$30,$30, $0F,$30,$30,$30
        .byte $0F,$28,$28,$28, $0F,$28,$28,$28, $0F,$28,$28,$28, $0F,$28,$28,$28

.segment "VECTORS"
        .word nmi, reset, irq

.segment "CHR"
        .incbin "test.chr"
