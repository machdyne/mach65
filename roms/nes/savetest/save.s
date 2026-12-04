; mach65 -- a cartridge that tests the memory at 6000h being kept: a
; "battery" cartridge without a mapper. At each start it reads the
; byte at 6000h, adds one, writes it back with its complement at 6001h,
; and shows the count: "STARTS 01" the first time, 02 the next if the
; memory was kept. Then it does nothing, so the memory is quiet.
; If 6001h is not the complement of 6000h when it starts (a memory
; never written, or half written), it starts again from 01.
;
; Written for mach65 from the published register descriptions
; (NESDEV-PPU, NESDEV-CPU, NESDEV-INES). Lone Dynamics Open License.

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007

.segment "HEADER"
        .byte "NES", $1A
        .byte 1                 ; 16 KB program
        .byte 1                 ; 8 KB patterns
        .byte $03               ; no mapper; name tables side by side; memory at 6000h with a battery
        .res 9, 0

.segment "ZEROPAGE"
count:  .res 1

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
        ; the count
        lda $6000
        eor #$FF
        cmp $6001
        beq kept
        lda #0
        sta $6000
kept:   lda $6000
        clc
        adc #1
        sta $6000
        sta count
        eor #$FF
        sta $6001
        ; two frames for the picture unit to wake
        bit PPUSTATUS
w1:     bit PPUSTATUS
        bpl w1
w2:     bit PPUSTATUS
        bpl w2
        ; colours: black, white
        lda #$3F
        sta PPUADDR
        lda #$00
        sta PPUADDR
        lda #$0F
        sta PPUDATA
        lda #$30
        sta PPUDATA
        ; an empty name table
        lda #$20
        sta PPUADDR
        lda #$00
        sta PPUADDR
        ldy #4
        ldx #0
        lda #$20
clr:    sta PPUDATA
        inx
        bne clr
        dey
        bne clr
        ; the text, row 12
        lda #$21
        sta PPUADDR
        lda #$8A
        sta PPUADDR
        ldx #0
txt:    lda text,x
        beq num
        sta PPUDATA
        inx
        bne txt
num:    lda count
        lsr
        lsr
        lsr
        lsr
        tax
        lda hex,x
        sta PPUDATA
        lda count
        and #$0F
        tax
        lda hex,x
        sta PPUDATA
        ; show it
        lda #0
        sta PPUADDR
        sta PPUADDR
        sta PPUSCROLL
        sta PPUSCROLL
        lda #$0A
        sta PPUMASK
forever:
        jmp forever

nmi:
irq:    rti

.segment "RODATA"
text:   .byte "STARTS ", 0
hex:    .byte "0123456789ABCDEF"

.segment "VECTORS"
        .word nmi, reset, irq

.segment "CHR"
        .incbin "test.chr"
