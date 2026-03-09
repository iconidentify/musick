; Minimal SNES test ROM - just get ANYTHING on screen
.p816
.smart

.include "snes.inc"

.segment "ZEROPAGE"
tmp: .res 2

.segment "BSS"

.segment "CODE"

.proc Reset
    sei
    clc
    xce                     ; Native mode

    rep #$30
    .a16
    .i16
    lda #$0000
    tcd                     ; Direct page = $0000
    lda #$01FF
    tcs                     ; Stack

    sep #$20
    .a8

    ; Force blank
    lda #$80
    sta INIDISP

    ; --- PPU Init ---
    lda #$01                ; BG Mode 1
    sta BGMODE

    ; BG1 tilemap at VRAM $0400 (value = $0400/$0400 << 2 = $04)
    lda #$04
    sta BG1SC

    ; BG1 tile data at VRAM $1000 (value = $1000/$1000 = $01, in low nibble)
    lda #$01
    sta BG12NBA

    ; Enable BG1 on main screen
    lda #$01
    sta TM

    ; VRAM increment on high byte write
    lda #$80
    sta VMAIN

    ; Zero scrolls
    stz BG1HOFS
    stz BG1HOFS
    stz BG1VOFS
    stz BG1VOFS

    ; --- Upload a single solid tile to VRAM $1000 ---
    ; Tile 1 = solid block (all pixels = color 1)
    ; 4bpp tile = 32 bytes
    ; Set VRAM address to word $1000 + 16 words (tile 1 starts at word $1010)
    ; Wait, tile N starts at word address base + N*16
    ; Tile 0 at $1000, tile 1 at $1010
    ; But tile 0 should be empty, tile 1 solid

    ; First write tile 0 (empty) at VRAM $1000
    ldx #$1000
    stx VMADDL

    ; 32 bytes of zero for tile 0 (16 word writes)
    ldx #16
@clear_tile0:
    stz VMDATAL
    stz VMDATAH
    dex
    bne @clear_tile0

    ; Now write tile 1 (solid) at VRAM $1010
    ; Already at correct address since auto-increment
    ; 4bpp tile: BP0 and BP1 rows first (16 bytes), then BP2 and BP3 (16 bytes)
    ; For all-color-1 pixels: BP0 = $FF, BP1 = $00, BP2 = $00, BP3 = $00
    ldx #8
@tile1_bp01:
    lda #$FF                ; BP0 = all pixels on
    sta VMDATAL
    stz VMDATAH             ; BP1 = all off
    dex
    bne @tile1_bp01

    ldx #8
@tile1_bp23:
    stz VMDATAL             ; BP2 = all off
    stz VMDATAH             ; BP3 = all off
    dex
    bne @tile1_bp23

    ; --- Write palette ---
    stz CGADD               ; Start at color 0

    ; Color 0: dark blue background (R=2, G=2, B=8)
    ; SNES: (B5<<10)|(G5<<5)|R5 = (8<<10)|(2<<5)|2 = $2042
    lda #$42
    sta CGDATA
    lda #$20
    sta CGDATA

    ; Color 1: bright white (R=31, G=31, B=31) = $7FFF
    lda #$FF
    sta CGDATA
    lda #$7F
    sta CGDATA

    ; Fill rest of palette 0 with black
    ldx #14
@fill_pal:
    stz CGDATA
    stz CGDATA
    dex
    bne @fill_pal

    ; --- Fill tilemap at VRAM $0400 with tile 1 ---
    ldx #$0400
    stx VMADDL

    ; Write 1024 entries (32x32 tilemap)
    ; Each entry: tile number (low), attributes (high)
    ldx #1024
@fill_map:
    lda #$01                ; Tile 1
    sta VMDATAL
    stz VMDATAH             ; No flip, palette 0, no priority
    dex
    bne @fill_map

    ; --- Screen on ---
    lda #$0F
    sta INIDISP

    ; Enable NMI
    lda #$80
    sta NMITIMEN

    ; Infinite loop
@loop:
    wai
    bra @loop
.endproc

.proc NMI
    pha
    lda RDNMI
    pla
    rti
.endproc

.proc IRQ
    rti
.endproc

; =============================================================================
.segment "HEADER"
    .byte "MUSICK TEST          "
    .byte $20               ; LoROM
    .byte $00               ; ROM only
    .byte $05               ; 32KB
    .byte $00               ; No RAM
    .byte $01               ; NTSC
    .byte $00
    .byte $00
    .word $FFFF
    .word $0000

.segment "VECTORS"
    .word $0000, $0000, $0000, $0000
    .word $0000, NMI, $0000, IRQ
    .word $0000, $0000, $0000, $0000
    .word $0000, NMI, Reset, IRQ
