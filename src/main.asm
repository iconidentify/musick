; =============================================================================
; MUSICK - SNES Electronic Beat Maker
; =============================================================================
; Uses the SPC700 DSP: 8 BRR sample channels, hardware echo/reverb,
; pitch modulation, noise generator, stereo panning.
;
; Channels:
;   0: Kick     1: Snare    2: Hi-Hat
;   3: Bass     4: Lead     5: Pad
;
; Controls:
;   D-Pad:   Navigate cursor
;   A:       Toggle step on/off (drums) / cycle note (melodic)
;   B:       Play / Stop
;   X:       Cycle note up
;   Y:       Cycle note down
;   L/R:     Change BPM
;   Start:   Toggle echo on/off
;   Select:  Change pattern
; =============================================================================

.p816
.smart

.include "snes.inc"

; =============================================================================
; Constants
; =============================================================================

NUM_CHANNELS    = 6
NUM_STEPS       = 16
NUM_PATTERNS    = 4

; Channel types
CHAN_DRUM        = 0
CHAN_MELODIC     = 1

; SPC command nibbles
SPC_CMD_KEYON    = $10
SPC_CMD_KEYOFF   = $20
SPC_CMD_PITCH    = $30
SPC_CMD_VOL      = $40
SPC_CMD_ECHO     = $50
SPC_CMD_MASTER   = $60

; Tile indices
TILE_EMPTY       = 0    ; space
TILE_FILLED      = 63   ; filled block
TILE_CURSOR      = 64   ; cursor block
TILE_DOT         = 65   ; dot (inactive)
TILE_PLAYHEAD    = 66   ; playhead arrow
TILE_HLINE       = 67   ; horizontal line
TILE_SMALLFILL   = 68   ; small filled square

; Default tempo
DEFAULT_BPM      = 110

; Note values for melodic channels (index into pitch table, 1-based, 0=off)
; Chromatic scale: C2=1 through B5=48
NOTE_OFF         = 0
; Octave 2
NOTE_C2          = 1
NOTE_Db2         = 2
NOTE_D2          = 3
NOTE_Eb2         = 4
NOTE_E2          = 5
NOTE_F2          = 6
NOTE_Gb2         = 7
NOTE_G2          = 8
NOTE_Ab2         = 9
NOTE_A2          = 10
NOTE_Bb2         = 11
NOTE_B2          = 12
; Octave 3
NOTE_C3          = 13
NOTE_Db3         = 14
NOTE_D3          = 15
NOTE_Eb3         = 16
NOTE_E3          = 17
NOTE_F3          = 18
NOTE_Gb3         = 19
NOTE_G3          = 20
NOTE_Ab3         = 21
NOTE_A3          = 22
NOTE_Bb3         = 23
NOTE_B3          = 24
; Octave 4
NOTE_C4          = 25
NOTE_Db4         = 26
NOTE_D4          = 27
NOTE_Eb4         = 28
NOTE_E4          = 29
NOTE_F4          = 30
NOTE_Gb4         = 31
NOTE_G4          = 32
NOTE_Ab4         = 33
NOTE_A4          = 34
NOTE_Bb4         = 35
NOTE_B4          = 36
; Octave 5
NOTE_C5          = 37
NOTE_Db5         = 38
NOTE_D5          = 39
NOTE_Eb5         = 40
NOTE_E5          = 41
NOTE_F5          = 42
NOTE_G5          = 44

; UI layout (tile row positions)
UI_ROW_TITLE     = 1
UI_ROW_STATUS    = 3
UI_ROW_HLINE1    = 5
UI_ROW_STEPNUMS  = 6
UI_ROW_CHAN0     = 7     ; Kick
UI_ROW_CHAN1     = 8     ; Snare
UI_ROW_CHAN2     = 9     ; Hi-hat
UI_ROW_CHAN3     = 10    ; Bass
UI_ROW_CHAN4     = 11    ; Lead
UI_ROW_CHAN5     = 12    ; Pad
UI_ROW_HLINE2   = 14
UI_ROW_HELP     = 16

UI_COL_STEPS     = 5     ; Column where step grid starts
UI_COL_LABEL     = 1     ; Column for channel labels

; =============================================================================
; Zero Page Variables
; =============================================================================
.segment "ZEROPAGE"

frame_counter:  .res 1   ; Incremented each NMI
tick_counter:   .res 1   ; Counts frames until next step
cur_step:       .res 1   ; Current playback step (0-15)
playing:        .res 1   ; 0=stopped, 1=playing
bpm:            .res 2   ; Current BPM (16-bit)
frames_per_tick:.res 1   ; Frames between sequencer steps
echo_on:        .res 1   ; Echo enabled flag
cur_pattern:    .res 1   ; Current pattern index

; Cursor
cursor_x:       .res 1   ; Cursor step position (0-15)
cursor_y:       .res 1   ; Cursor channel (0-5)

; Joypad
joy1_raw:       .res 2   ; Current joypad state
joy1_press:     .res 2   ; Newly pressed buttons

; SPC communication
spc_cmd_ctr:    .res 1   ; Command counter for SPC

; Temp
tmp0:           .res 2
tmp1:           .res 2
tmp2:           .res 2
tmp3:           .res 2
nmi_ready:      .res 1   ; Flag: NMI can update VRAM
vram_update:    .res 1   ; Flag: tilemap needs VRAM refresh

; Previous joypad state for edge detection
joy1_prev:      .res 2

; Playhead previous position for display update
prev_step:      .res 1

; Drawing temps
draw_chan:      .res 1   ; Current channel being drawn
draw_step:      .res 1   ; Current step being drawn

; Screensaver
ss_active:      .res 1   ; 0=normal, 1=screensaver
ss_idle_timer:  .res 2   ; Frames without input (16-bit)
ss_phase:       .res 1   ; Wave animation phase
ss_color_phase: .res 1   ; Palette cycle phase
ss_mosaic:      .res 1   ; Current mosaic level (0-4)
ss_mosaic_dir:  .res 1   ; 0=growing, $80=shrinking

; =============================================================================
; BSS (Low RAM)
; =============================================================================
.segment "BSS"

; Pattern data: NUM_PATTERNS * NUM_CHANNELS * NUM_STEPS bytes
; For drums: 0 = off, 1 = on
; For melodic: 0 = off, 1-48 = note index
pattern_data:   .res NUM_PATTERNS * NUM_CHANNELS * NUM_STEPS

; Tilemap buffer for BG1 (32x32 = 2048 bytes, we use 32x28)
; Each entry is 2 bytes: tile_index, attributes
tilemap_buf:    .res 32 * 32 * 2

; Screensaver HDMA tables (must be in bank 0 RAM)
hdma_scroll_tbl: .res 28 * 3 + 1   ; Wavy scroll: 28 groups of 8 scanlines + terminator
hdma_color_tbl:  .res 28 * 2 + 1   ; Color gradient: 28 groups + terminator

; Note name lookup (used for display)
; Not stored in BSS, in RODATA instead

; =============================================================================
; ROM Code
; =============================================================================
.segment "CODE"

; =============================================================================
; Reset Vector Entry Point
; =============================================================================
.proc Reset
    sei                     ; Disable interrupts
    clc
    xce                     ; Switch to native 65816 mode

    rep #$30                ; 16-bit A, X, Y
    .a16
    .i16
    lda #$0000
    tcd                     ; Direct page = $0000
    lda #$01FF
    tcs                     ; Stack at $01FF

    sep #$20                ; 8-bit A
    .a8

    ; Force blank (screen off)
    lda #$80
    sta INIDISP

    ; Initialize PPU registers
    jsr InitPPU

    ; Load graphics (tiles, palettes, tilemap)
    jsr LoadGraphics

    ; Initialize game state
    jsr InitSequencer

    ; Draw initial UI
    jsr DrawFullUI

    ; Copy tilemap buffer to VRAM
    jsr FlushTilemap

    ; Enable display (full brightness)
    lda #$0F
    sta INIDISP

    ; Enable NMI and auto joypad read
    lda #$81
    sta NMITIMEN

    ; Upload SPC700 driver and samples
    ; Done after display enable so UI is visible during upload
    jsr UploadSPC

    ; Main loop
    MainLoop:
        ; Wait for NMI
        lda #$01
        sta nmi_ready
    @wait_nmi:
        lda nmi_ready
        bne @wait_nmi

        ; Check screensaver state
        lda ss_active
        beq @normal_mode

        ; Screensaver active: update effects, keep sequencer running
        jsr UpdateSequencer
        jsr UpdateScreensaver
        bra MainLoop

    @normal_mode:
        ; Process input
        jsr ProcessInput

        ; Advance sequencer if playing
        jsr UpdateSequencer

        ; Update display
        jsr UpdateDisplay

        ; Check idle timer for screensaver activation
        jsr CheckIdleTimer

        bra MainLoop
.endproc

; =============================================================================
; NMI Handler (VBlank)
; =============================================================================
.proc NMI
    pha
    phx
    phy
    phb

    sep #$30
    .a8
    .i8

    ; Acknowledge NMI
    lda RDNMI

    ; Push data bank and set to $00
    lda #$00
    pha
    plb

    ; Update VRAM if flagged
    lda vram_update
    beq @skip_vram

    rep #$10
    .i16
    jsr FlushTilemap
    sep #$10
    .i8
    stz vram_update

@skip_vram:
    ; Re-enable HDMA each frame if screensaver is active
    lda ss_active
    beq @no_hdma
    lda #$06            ; HDMA channels 1 + 2
    sta HDMAEN
@no_hdma:
    ; Wait for auto-read to finish
@wait_joy:
    lda HVBJOY
    and #$01
    bne @wait_joy
    rep #$30
    .a16
    .i16

    ; Store previous state
    lda joy1_raw
    sta joy1_prev

    ; Read current state
    lda JOY1L
    sta joy1_raw

    ; Calculate newly pressed buttons
    eor joy1_prev       ; Changed buttons
    and joy1_raw        ; Only ones that are now pressed
    sta joy1_press

    sep #$30
    .a8
    .i8

    ; Increment frame counter
    inc frame_counter

    ; Clear NMI wait flag
    stz nmi_ready

    ; Restore registers - must match widths from entry
    ; Entry was from main loop: .a8 .i16
    ; Restore to 16-bit index before pulling X/Y
    rep #$10
    .i16

    plb
    ply
    plx

    sep #$20
    .a8
    pla
    rti
.endproc

; =============================================================================
; IRQ Handler (unused)
; =============================================================================
.proc IRQ
    rti
.endproc

; =============================================================================
; Initialize PPU
; =============================================================================
.proc InitPPU
    ; BG Mode 1 (BG1=4bpp, BG2=4bpp, BG3=2bpp)
    lda #$01
    sta BGMODE

    ; BG1 tilemap at VRAM $1000 (register value = $1000/$400 = 4, shifted left 2 = $10)
    ; 32x32 tilemap
    lda #$10
    sta BG1SC

    ; BG1 tile data at VRAM $0000 (register value = $0000/$1000 = $00)
    lda #$00
    sta BG12NBA

    ; Enable BG1 on main screen
    lda #$01
    sta TM

    ; Disable all other backgrounds and objects
    stz TS
    stz TMW
    stz TSW

    ; VRAM auto-increment mode: increment after writing high byte
    lda #$80
    sta VMAIN

    ; Zero scroll registers
    stz BG1HOFS
    stz BG1HOFS
    stz BG1VOFS
    stz BG1VOFS

    ; Disable mosaic
    stz MOSAIC

    ; Disable color math
    stz CGSWSEL
    stz CGADSUB

    ; Set fixed color to dark blue-black background
    lda #$80        ; Apply to blue
    ora #$03        ; Blue = 3
    sta COLDATA
    lda #$40        ; Apply to green
    ora #$01        ; Green = 1
    sta COLDATA
    lda #$20        ; Apply to red
    ora #$01        ; Red = 1
    sta COLDATA

    rts
.endproc

; =============================================================================
; Load Graphics (tiles and palettes to VRAM/CGRAM)
; =============================================================================
.proc LoadGraphics
    rep #$10
    .i16

    ; -- Upload tiles to VRAM --
    ; Set VRAM address to tile data start ($0000)
    lda #$80
    sta VMAIN           ; Increment on high byte write
    ldx #VRAM_BG1_TILES
    stx VMADDL          ; VRAM word address $0000

    ; DMA channel 0: transfer tile data to VRAM
    lda #$01            ; DMA mode: 2 bytes to $2118/$2119
    sta DMAP0
    lda #$18            ; Destination: VMDATAL
    sta BBAD0

    ldx #.loword(TileData)
    stx A1T0L           ; Source address low
    lda #^TileData
    sta A1B0            ; Source bank

    ldx #TileDataSize
    stx DAS0L           ; Transfer size

    lda #$01
    sta MDMAEN          ; Start DMA channel 0

    ; -- Upload palettes to CGRAM --
    stz CGADD           ; Palette address 0

    ; DMA channel 0: transfer palette data to CGRAM
    lda #$00            ; DMA mode: 1 byte to $2122
    sta DMAP0
    lda #$22            ; Destination: CGDATA
    sta BBAD0

    ldx #.loword(PaletteData)
    stx A1T0L
    lda #^PaletteData
    sta A1B0

    ldx #PaletteDataSize
    stx DAS0L

    lda #$01
    sta MDMAEN

    sep #$10
    .i8

    rts
.endproc

; =============================================================================
; Flush Tilemap Buffer to VRAM
; =============================================================================
.proc FlushTilemap
    rep #$10
    .i16
    sep #$20
    .a8

    ; Set VRAM address to tilemap start
    lda #$80
    sta VMAIN
    ldx #VRAM_BG1_MAP
    stx VMADDL

    ; DMA channel 0: transfer tilemap to VRAM
    lda #$01
    sta DMAP0
    lda #$18
    sta BBAD0

    ldx #.loword(tilemap_buf)
    stx A1T0L
    lda #$00            ; Source bank (low RAM = bank 0)
    sta A1B0

    ldx #$0800          ; 32*32*2 = 2048 = $0800
    stx DAS0L

    lda #$01
    sta MDMAEN

    rts
.endproc

; =============================================================================
; Write string directly to tilemap buffer (simpler version)
; Writes characters starting at tilemap_buf + offset
; tmp0 = string address, tmp1 = buffer offset, tmp2 = palette<<2
; =============================================================================
.proc WriteString
    .a8
    .i16
    ldy #$0000
@loop:
    lda (tmp0),y        ; Read character from string
    beq @done           ; Null terminator
    sec
    sbc #$1F            ; Convert ASCII to tile index (tile 0=empty, 1=space, 2='!', etc)
    ldx tmp1
    sta tilemap_buf,x   ; Write tile
    inx
    lda tmp2            ; Attribute byte (palette<<2)
    sta tilemap_buf,x   ; Write attribute
    inx
    stx tmp1            ; Update buffer offset
    iny
    bra @loop
@done:
    rts
.endproc

; =============================================================================
; Calculate tilemap buffer offset from column and row
; Input: X = col, Y = row
; Output: tmp1 = buffer offset
; =============================================================================
.proc CalcBufOffset
    .a8
    .i16
    rep #$20
    .a16
    tya
    and #$00FF
    asl
    asl
    asl
    asl
    asl
    asl
    sta tmp1
    txa
    and #$00FF
    asl
    clc
    adc tmp1
    sta tmp1
    sep #$20
    .a8
    rts
.endproc

; =============================================================================
; Initialize Sequencer State
; =============================================================================
.proc InitSequencer
    rep #$10
    .i16
    sep #$20
    .a8

    stz playing
    stz cur_step
    stz prev_step
    stz frame_counter
    stz tick_counter
    stz cursor_x
    stz cursor_y
    stz spc_cmd_ctr
    stz cur_pattern
    lda #$01
    sta echo_on
    stz ss_active
    stz ss_idle_timer
    stz ss_idle_timer+1
    stz ss_phase
    stz ss_color_phase
    stz ss_mosaic
    stz ss_mosaic_dir

    ; Set default BPM
    lda #<DEFAULT_BPM
    sta bpm
    lda #>DEFAULT_BPM
    sta bpm+1

    ; Calculate frames per tick for 120 BPM
    ; BPM / 4 = 16th notes per minute
    ; 16ths per second = BPM * 4 / 60
    ; Frames per tick = 60 / (BPM * 4 / 60) = 3600 / BPM
    ; At 120 BPM: 3600/120 = 30... wait that's quarter notes
    ; For 16th notes at 120 BPM:
    ;   16ths per minute = BPM * 4 = 480
    ;   16ths per second = 8
    ;   frames per 16th = 60/8 = 7.5 -> use 8
    lda #$08
    sta frames_per_tick

    ; Clear all pattern data
    rep #$20
    .a16
    lda #$0000
    ldx #$0000
@clear_patterns:
    sta pattern_data,x
    inx
    inx
    cpx #(NUM_PATTERNS * NUM_CHANNELS * NUM_STEPS)
    bcc @clear_patterns
    sep #$20
    .a8

    ; Load default beat into pattern 0
    jsr LoadDefaultBeat

    ; Clear tilemap buffer
    rep #$20
    .a16
    lda #$0000
    ldx #$0000
@clear_tilemap:
    sta tilemap_buf,x
    inx
    inx
    cpx #(32 * 32 * 2)
    bcc @clear_tilemap
    sep #$20
    .a8

    rts
.endproc

; =============================================================================
; Load Default Beat Pattern
; =============================================================================
.proc LoadDefaultBeat
    .a8
    .i16

    ; ==== 4-pattern song in C minor ====
    ; Pattern offsets: P0=0, P1=96, P2=192, P3=288
    ; Channel offsets within pattern: KIK=0, SNR=16, HHT=32, BAS=48, LED=64, PAD=80
    P0 = 0
    P1 = NUM_CHANNELS * NUM_STEPS       ; 96
    P2 = NUM_CHANNELS * NUM_STEPS * 2   ; 192
    P3 = NUM_CHANNELS * NUM_STEPS * 3   ; 288
    KIK = 0
    SNR = NUM_STEPS
    HHT = NUM_STEPS * 2
    BAS = NUM_STEPS * 3
    LED = NUM_STEPS * 4
    PAD = NUM_STEPS * 5

    ; ================================================================
    ; PATTERN 0 - Verse groove (Cm, smooth)
    ; ================================================================
    ; Kick: four-on-floor with ghost on 11
    lda #$01
    sta pattern_data + P0+KIK + 0
    sta pattern_data + P0+KIK + 4
    sta pattern_data + P0+KIK + 8
    sta pattern_data + P0+KIK + 11
    sta pattern_data + P0+KIK + 12

    ; Snare: backbeat 4,12
    sta pattern_data + P0+SNR + 4
    sta pattern_data + P0+SNR + 12

    ; Hi-hat: 8ths
    sta pattern_data + P0+HHT + 0
    sta pattern_data + P0+HHT + 2
    sta pattern_data + P0+HHT + 4
    sta pattern_data + P0+HHT + 6
    sta pattern_data + P0+HHT + 8
    sta pattern_data + P0+HHT + 10
    sta pattern_data + P0+HHT + 12
    sta pattern_data + P0+HHT + 14

    ; Bass: C minor groove - C3, Eb3, G2, Bb2
    lda #NOTE_C3
    sta pattern_data + P0+BAS + 0
    sta pattern_data + P0+BAS + 3
    lda #NOTE_Eb3
    sta pattern_data + P0+BAS + 6
    lda #NOTE_G2
    sta pattern_data + P0+BAS + 8
    sta pattern_data + P0+BAS + 10
    lda #NOTE_Bb2
    sta pattern_data + P0+BAS + 13
    lda #NOTE_C3
    sta pattern_data + P0+BAS + 15

    ; Lead: Eb4, G4, C5, Bb4 melody
    lda #NOTE_Eb4
    sta pattern_data + P0+LED + 2
    lda #NOTE_G4
    sta pattern_data + P0+LED + 6
    lda #NOTE_C5
    sta pattern_data + P0+LED + 10
    lda #NOTE_Bb4
    sta pattern_data + P0+LED + 14

    ; Pad: Cm chord - sustained
    lda #NOTE_C4
    sta pattern_data + P0+PAD + 0
    lda #NOTE_Eb4
    sta pattern_data + P0+PAD + 8

    ; ================================================================
    ; PATTERN 1 - Chorus (Ab -> Bb -> Cm, energy up)
    ; ================================================================
    ; Kick: driving, double hits
    lda #$01
    sta pattern_data + P1+KIK + 0
    sta pattern_data + P1+KIK + 3
    sta pattern_data + P1+KIK + 4
    sta pattern_data + P1+KIK + 8
    sta pattern_data + P1+KIK + 10
    sta pattern_data + P1+KIK + 12

    ; Snare: backbeat + ghost on 7
    sta pattern_data + P1+SNR + 4
    sta pattern_data + P1+SNR + 7
    sta pattern_data + P1+SNR + 12

    ; Hi-hat: 16ths for energy
    sta pattern_data + P1+HHT + 0
    sta pattern_data + P1+HHT + 1
    sta pattern_data + P1+HHT + 2
    sta pattern_data + P1+HHT + 3
    sta pattern_data + P1+HHT + 4
    sta pattern_data + P1+HHT + 5
    sta pattern_data + P1+HHT + 6
    sta pattern_data + P1+HHT + 7
    sta pattern_data + P1+HHT + 8
    sta pattern_data + P1+HHT + 9
    sta pattern_data + P1+HHT + 10
    sta pattern_data + P1+HHT + 11
    sta pattern_data + P1+HHT + 12
    sta pattern_data + P1+HHT + 13
    sta pattern_data + P1+HHT + 14
    sta pattern_data + P1+HHT + 15

    ; Bass: Ab -> Bb -> C ascending line
    lda #NOTE_Ab2
    sta pattern_data + P1+BAS + 0
    sta pattern_data + P1+BAS + 2
    lda #NOTE_Bb2
    sta pattern_data + P1+BAS + 4
    sta pattern_data + P1+BAS + 6
    lda #NOTE_C3
    sta pattern_data + P1+BAS + 8
    sta pattern_data + P1+BAS + 10
    lda #NOTE_G2
    sta pattern_data + P1+BAS + 12
    sta pattern_data + P1+BAS + 14

    ; Lead: soaring Cm melody
    lda #NOTE_C5
    sta pattern_data + P1+LED + 0
    lda #NOTE_Eb5
    sta pattern_data + P1+LED + 2
    lda #NOTE_C5
    sta pattern_data + P1+LED + 4
    lda #NOTE_Bb4
    sta pattern_data + P1+LED + 6
    lda #NOTE_G4
    sta pattern_data + P1+LED + 8
    lda #NOTE_Bb4
    sta pattern_data + P1+LED + 10
    lda #NOTE_C5
    sta pattern_data + P1+LED + 12
    lda #NOTE_Eb5
    sta pattern_data + P1+LED + 14

    ; Pad: Ab -> Bb -> C chords
    lda #NOTE_Ab3
    sta pattern_data + P1+PAD + 0
    lda #NOTE_Bb3
    sta pattern_data + P1+PAD + 4
    lda #NOTE_C4
    sta pattern_data + P1+PAD + 8
    lda #NOTE_G3
    sta pattern_data + P1+PAD + 12

    ; ================================================================
    ; PATTERN 2 - Bridge (Fm -> G, atmospheric)
    ; ================================================================
    ; Kick: sparse, half-time feel
    lda #$01
    sta pattern_data + P2+KIK + 0
    sta pattern_data + P2+KIK + 8

    ; Snare: just the 12 for half-time
    sta pattern_data + P2+SNR + 12

    ; Hi-hat: sparse offbeats
    sta pattern_data + P2+HHT + 2
    sta pattern_data + P2+HHT + 6
    sta pattern_data + P2+HHT + 10
    sta pattern_data + P2+HHT + 14

    ; Bass: Fm -> G movement
    lda #NOTE_F3
    sta pattern_data + P2+BAS + 0
    lda #NOTE_Ab2
    sta pattern_data + P2+BAS + 4
    lda #NOTE_G2
    sta pattern_data + P2+BAS + 8
    lda #NOTE_B2
    sta pattern_data + P2+BAS + 12

    ; Lead: F minor to G major melodic turn
    lda #NOTE_C5
    sta pattern_data + P2+LED + 0
    lda #NOTE_Ab4
    sta pattern_data + P2+LED + 3
    lda #NOTE_F4
    sta pattern_data + P2+LED + 6
    lda #NOTE_G4
    sta pattern_data + P2+LED + 8
    lda #NOTE_B4
    sta pattern_data + P2+LED + 11
    lda #NOTE_D5
    sta pattern_data + P2+LED + 14

    ; Pad: Fm -> G held chords
    lda #NOTE_F4
    sta pattern_data + P2+PAD + 0
    lda #NOTE_G3
    sta pattern_data + P2+PAD + 8

    ; ================================================================
    ; PATTERN 3 - Drop (Cm -> Eb -> Bb, full energy)
    ; ================================================================
    ; Kick: heavy, syncopated
    lda #$01
    sta pattern_data + P3+KIK + 0
    sta pattern_data + P3+KIK + 2
    sta pattern_data + P3+KIK + 4
    sta pattern_data + P3+KIK + 7
    sta pattern_data + P3+KIK + 8
    sta pattern_data + P3+KIK + 10
    sta pattern_data + P3+KIK + 12
    sta pattern_data + P3+KIK + 15

    ; Snare: backbeat + pickup hits
    sta pattern_data + P3+SNR + 4
    sta pattern_data + P3+SNR + 12
    sta pattern_data + P3+SNR + 14

    ; Hi-hat: 16ths, all on
    sta pattern_data + P3+HHT + 0
    sta pattern_data + P3+HHT + 1
    sta pattern_data + P3+HHT + 2
    sta pattern_data + P3+HHT + 3
    sta pattern_data + P3+HHT + 4
    sta pattern_data + P3+HHT + 5
    sta pattern_data + P3+HHT + 6
    sta pattern_data + P3+HHT + 7
    sta pattern_data + P3+HHT + 8
    sta pattern_data + P3+HHT + 9
    sta pattern_data + P3+HHT + 10
    sta pattern_data + P3+HHT + 11
    sta pattern_data + P3+HHT + 12
    sta pattern_data + P3+HHT + 13
    sta pattern_data + P3+HHT + 14
    sta pattern_data + P3+HHT + 15

    ; Bass: heavy pumping Cm -> Eb -> Bb -> Fm
    lda #NOTE_C3
    sta pattern_data + P3+BAS + 0
    sta pattern_data + P3+BAS + 2
    lda #NOTE_Eb3
    sta pattern_data + P3+BAS + 4
    sta pattern_data + P3+BAS + 6
    lda #NOTE_Bb2
    sta pattern_data + P3+BAS + 8
    sta pattern_data + P3+BAS + 10
    lda #NOTE_Ab2
    sta pattern_data + P3+BAS + 12
    lda #NOTE_G2
    sta pattern_data + P3+BAS + 14

    ; Lead: cascading arpeggiated run
    lda #NOTE_G4
    sta pattern_data + P3+LED + 0
    lda #NOTE_Eb5
    sta pattern_data + P3+LED + 2
    lda #NOTE_C5
    sta pattern_data + P3+LED + 4
    lda #NOTE_Bb4
    sta pattern_data + P3+LED + 6
    lda #NOTE_Bb4
    sta pattern_data + P3+LED + 8
    lda #NOTE_G4
    sta pattern_data + P3+LED + 10
    lda #NOTE_Eb5
    sta pattern_data + P3+LED + 12
    lda #NOTE_D5
    sta pattern_data + P3+LED + 13
    lda #NOTE_C5
    sta pattern_data + P3+LED + 14

    ; Pad: power chord stabs
    lda #NOTE_C4
    sta pattern_data + P3+PAD + 0
    lda #NOTE_Eb4
    sta pattern_data + P3+PAD + 4
    lda #NOTE_Bb3
    sta pattern_data + P3+PAD + 8
    lda #NOTE_Ab3
    sta pattern_data + P3+PAD + 12

    rts
.endproc

; =============================================================================
; Draw Full UI (initial draw)
; =============================================================================
.proc DrawFullUI
    .a8
    rep #$10
    .i16

    ; Title: "MUSICK" at row 1, centered
    lda #<str_title
    sta tmp0
    lda #>str_title
    sta tmp0+1

    ldx #$000A          ; Column 10
    ldy #UI_ROW_TITLE
    jsr CalcBufOffset
    lda #(1 << 2)       ; Palette 1 (pink)
    sta tmp2
    jsr WriteString

    ; Status line
    jsr DrawStatusLine

    ; Horizontal line at row 5
    ldx #$0000
    ldy #UI_ROW_HLINE1
    jsr CalcBufOffset
    lda #TILE_HLINE
    ldx #$0000
@hline1:
    ldy tmp1
    sta tilemap_buf,y
    iny
    iny
    sty tmp1
    inx
    cpx #$0020          ; 32 columns
    bcc @hline1

    ; Step numbers row
    jsr DrawStepNumbers

    ; Channel labels and step data
    jsr DrawAllChannels

    ; Horizontal line at row 14
    ldx #$0000
    ldy #UI_ROW_HLINE2
    jsr CalcBufOffset
    lda #TILE_HLINE
    ldx #$0000
@hline2:
    ldy tmp1
    sta tilemap_buf,y
    iny
    iny
    sty tmp1
    inx
    cpx #$0020
    bcc @hline2

    ; Help text
    lda #<str_help1
    sta tmp0
    lda #>str_help1
    sta tmp0+1
    ldx #$0001
    ldy #UI_ROW_HELP
    jsr CalcBufOffset
    lda #(0 << 2)       ; Palette 0 (cyan)
    sta tmp2
    jsr WriteString

    lda #<str_help2
    sta tmp0
    lda #>str_help2
    sta tmp0+1
    ldx #$0001
    ldy #(UI_ROW_HELP + 1)
    jsr CalcBufOffset
    lda #(0 << 2)
    sta tmp2
    jsr WriteString

    rts
.endproc

; =============================================================================
; Draw Status Line (BPM, Pattern, Echo)
; =============================================================================
.proc DrawStatusLine
    .a8
    .i16

    lda #<str_status
    sta tmp0
    lda #>str_status
    sta tmp0+1
    ldx #$0001
    ldy #UI_ROW_STATUS
    jsr CalcBufOffset
    lda #(0 << 2)       ; Palette 0
    sta tmp2
    jsr WriteString

    ; Write BPM value at column 5
    ldx #$0005
    ldy #UI_ROW_STATUS
    jsr CalcBufOffset
    lda bpm
    jsr WriteBPMValue

    ; Write pattern number at column 14
    ldx #$000E
    ldy #UI_ROW_STATUS
    jsr CalcBufOffset
    lda cur_pattern
    clc
    adc #$01            ; 1-based display
    clc
    adc #('0' - $1F)    ; ASCII to tile
    ldy tmp1
    sta tilemap_buf,y

    ; Write echo status at column 22
    ldx #$0016
    ldy #UI_ROW_STATUS
    jsr CalcBufOffset
    lda echo_on
    beq @echo_off
    lda #<str_on
    sta tmp0
    lda #>str_on
    sta tmp0+1
    bra @echo_write
@echo_off:
    lda #<str_off
    sta tmp0
    lda #>str_off
    sta tmp0+1
@echo_write:
    lda #(0 << 2)
    sta tmp2
    jsr WriteString

    rts
.endproc

; =============================================================================
; Write BPM as 3-digit number at current tmp1 offset
; Input: bpm (16-bit)
; =============================================================================
.proc WriteBPMValue
    .a8
    .i16

    ; Display BPM as 3 digits. BPM stored in bpm (8-bit, 60-200)
    lda bpm
    sta tmp3

    ; Hundreds digit
    ldx #$0000
@count_hundreds:
    lda tmp3
    cmp #100
    bcc @write_hundreds
    sec
    sbc #100
    sta tmp3
    inx
    bra @count_hundreds
@write_hundreds:
    txa
    clc
    adc #('0' - $1F)
    ldy tmp1
    sta tilemap_buf,y
    iny
    iny
    sty tmp1

    ; Tens digit
    ldx #$0000
@count_tens:
    lda tmp3
    cmp #10
    bcc @write_tens
    sec
    sbc #10
    sta tmp3
    inx
    bra @count_tens
@write_tens:
    txa
    clc
    adc #('0' - $1F)
    ldy tmp1
    sta tilemap_buf,y
    iny
    iny
    sty tmp1

    ; Ones digit
    lda tmp3
    clc
    adc #('0' - $1F)
    ldy tmp1
    sta tilemap_buf,y
    iny
    iny
    sty tmp1

    rts
.endproc

; =============================================================================
; Draw Step Numbers (1-9, A-G for 10-16)
; =============================================================================
.proc DrawStepNumbers
    .a8
    .i16

    ldx #$0000          ; Step counter
@loop:
    phx
    txa
    clc
    adc #UI_COL_STEPS
    tax                 ; Column = step + UI_COL_STEPS
    ldy #UI_ROW_STEPNUMS
    jsr CalcBufOffset

    plx
    txa
    cmp #$09
    bcs @hex
    ; 1-9
    clc
    adc #$01            ; 1-based
    adc #('0' - $1F)    ; ASCII tile
    bra @write
@hex:
    ; A-G for 10-16
    sec
    sbc #$09
    clc
    adc #('A' - $1F)
@write:
    ldy tmp1
    sta tilemap_buf,y
    iny
    lda #(7 << 2)       ; Palette 7 (white)
    sta tilemap_buf,y

    inx
    cpx #NUM_STEPS
    bcc @loop

    rts
.endproc

; =============================================================================
; Draw All Channel Labels and Steps
; =============================================================================
.proc DrawAllChannels
    .a8
    .i16

    stz draw_chan
@loop:
    ; Draw label for this channel
    lda draw_chan
    asl                 ; *2 for word-size pointers
    ; Zero-extend to 16-bit for proper TAX (B byte may be dirty)
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda ChannelLabelPtrs,x
    sta tmp0
    lda ChannelLabelPtrs+1,x
    sta tmp0+1

    ; Palette = channel + 2
    lda draw_chan
    clc
    adc #$02
    asl
    asl
    sta tmp2

    ; Row = channel + UI_ROW_CHAN0
    lda draw_chan
    clc
    adc #UI_ROW_CHAN0
    tay
    ldx #UI_COL_LABEL
    jsr CalcBufOffset
    jsr WriteString

    ; Draw all 16 steps for this channel
    stz draw_step
@step_loop:
    ; Calculate pattern data index:
    ; offset = cur_pattern * 96 + draw_chan * 16 + draw_step
    lda cur_pattern
    ; *96 = *64 + *32
    asl
    asl
    asl
    asl
    asl                 ; *32
    sta tmp3
    asl                 ; *64
    clc
    adc tmp3            ; *96
    sta tmp3

    lda draw_chan
    asl
    asl
    asl
    asl                 ; *16
    clc
    adc tmp3
    clc
    adc draw_step
    ; Zero-extend to 16-bit for proper TAX (B byte may be dirty)
    rep #$20
    and #$00FF
    tax
    sep #$20
    lda pattern_data,x  ; Get note value (0=off, >0=active)

    ; Choose tile
    beq @dot
    lda #TILE_FILLED
    bra @write
@dot:
    lda #TILE_DOT
@write:
    pha                 ; Save tile

    ; Calculate screen position
    lda draw_step
    clc
    adc #UI_COL_STEPS
    tax                 ; column
    lda draw_chan
    clc
    adc #UI_ROW_CHAN0
    tay                 ; row
    jsr CalcBufOffset

    ; Write tile and attribute
    pla                 ; tile
    ldy tmp1
    sta tilemap_buf,y   ; tile byte
    iny
    lda draw_chan
    clc
    adc #$02            ; palette = chan + 2
    asl
    asl
    sta tilemap_buf,y   ; attribute byte

    ; Next step
    inc draw_step
    lda draw_step
    cmp #NUM_STEPS
    bcc @step_loop

    ; Next channel
    inc draw_chan
    lda draw_chan
    cmp #NUM_CHANNELS
    bcs @done
    jmp @loop
@done:
    rts
.endproc

; =============================================================================
; Process Joypad Input
; =============================================================================
.proc ProcessInput
    .a8
    rep #$10
    .i16

    ; Check newly pressed buttons
    ; D-pad navigation
    lda joy1_press+1    ; High byte: B,Y,Sel,Start,Up,Down,Left,Right
    bit #(JOY_RIGHT >> 8)
    beq @no_right
    lda cursor_x
    cmp #(NUM_STEPS-1)
    bcs @no_right
    inc cursor_x
    lda #$01
    sta vram_update
@no_right:

    lda joy1_press+1
    bit #(JOY_LEFT >> 8)
    beq @no_left
    lda cursor_x
    beq @no_left
    dec cursor_x
    lda #$01
    sta vram_update
@no_left:

    lda joy1_press+1
    bit #(JOY_DOWN >> 8)
    beq @no_down
    lda cursor_y
    cmp #(NUM_CHANNELS-1)
    bcs @no_down
    inc cursor_y
    lda #$01
    sta vram_update
@no_down:

    lda joy1_press+1
    bit #(JOY_UP >> 8)
    beq @no_up
    lda cursor_y
    beq @no_up
    dec cursor_y
    lda #$01
    sta vram_update
@no_up:

    ; A button: toggle step
    lda joy1_press
    bit #(JOY_A & $FF)
    beq @no_a
    jsr ToggleStep
    lda #$01
    sta vram_update
@no_a:

    ; B button: play/stop
    lda joy1_press+1
    bit #(JOY_B >> 8)
    beq @no_b
    lda playing
    eor #$01
    sta playing
    beq @stopped
    ; Starting playback: reset step counter
    stz cur_step
    stz tick_counter
    bra @b_done
@stopped:
    ; Stop all notes
    jsr AllNotesOff
@b_done:
    lda #$01
    sta vram_update
@no_b:

    ; X button: cycle note up (melodic channels)
    lda joy1_press
    bit #(JOY_X & $FF)
    beq @no_x
    jsr CycleNoteUp
    lda #$01
    sta vram_update
@no_x:

    ; Y button: cycle note down
    lda joy1_press+1
    bit #(JOY_Y >> 8)
    beq @no_y
    jsr CycleNoteDown
    lda #$01
    sta vram_update
@no_y:

    ; L: decrease BPM
    lda joy1_press
    bit #(JOY_L & $FF)
    beq @no_l
    lda bpm
    cmp #60
    bcc @no_l
    sec
    sbc #5
    sta bpm
    jsr RecalcTempo
    lda #$01
    sta vram_update
@no_l:

    ; R: increase BPM
    lda joy1_press
    bit #(JOY_R & $FF)
    beq @no_r
    lda bpm
    cmp #200
    bcs @no_r
    clc
    adc #5
    sta bpm
    jsr RecalcTempo
    lda #$01
    sta vram_update
@no_r:

    ; Start: toggle echo
    lda joy1_press+1
    bit #(JOY_START >> 8)
    beq @no_start
    lda echo_on
    eor #$01
    sta echo_on
    jsr UpdateEchoState
    lda #$01
    sta vram_update
@no_start:

    ; Select: next pattern
    lda joy1_press+1
    bit #(JOY_SELECT >> 8)
    beq @no_select
    lda cur_pattern
    inc
    cmp #NUM_PATTERNS
    bcc @pat_ok
    lda #$00
@pat_ok:
    sta cur_pattern
    lda #$01
    sta vram_update
@no_select:

    rts
.endproc

; =============================================================================
; Toggle Step at Cursor Position
; =============================================================================
.proc ToggleStep
    .a8
    .i16

    ; Calculate pattern data offset
    jsr GetCursorPatternOffset ; Returns X = offset into pattern_data

    ; Check if drum channel (0-2) or melodic (3-5)
    lda cursor_y
    cmp #$03
    bcs @melodic

    ; Drum: toggle 0/1
    lda pattern_data,x
    eor #$01
    sta pattern_data,x
    rts

@melodic:
    ; Melodic: toggle between off and C3
    lda pattern_data,x
    bne @turn_off
    lda #NOTE_C3
    sta pattern_data,x
    rts
@turn_off:
    lda #NOTE_OFF
    sta pattern_data,x
    rts
.endproc

; =============================================================================
; Get pattern data offset for cursor position
; Output: X = offset into pattern_data
; =============================================================================
.proc GetCursorPatternOffset
    .a8
    .i16

    ; offset = cur_pattern * 96 + cursor_y * 16 + cursor_x
    lda cur_pattern
    ; *96: 96 = 64 + 32
    sta tmp3
    asl                 ; *2
    asl                 ; *4
    asl                 ; *8
    asl                 ; *16
    asl                 ; *32
    sta tmp3+1          ; *32
    asl                 ; *64
    clc
    adc tmp3+1          ; *96
    sta tmp3

    lda cursor_y
    asl
    asl
    asl
    asl                 ; *16
    clc
    adc tmp3
    clc
    adc cursor_x

    ; Zero-extend to 16-bit for proper TAX (B byte may be dirty)
    rep #$20
    and #$00FF
    tax
    sep #$20
    rts
.endproc

; =============================================================================
; Cycle Note Up at Cursor (for melodic channels)
; =============================================================================
.proc CycleNoteUp
    .a8
    .i16

    lda cursor_y
    cmp #$03
    bcc @done           ; Not a melodic channel

    jsr GetCursorPatternOffset
    lda pattern_data,x
    cmp #48             ; Max note
    bcs @wrap
    inc
    sta pattern_data,x
    rts
@wrap:
    lda #$01            ; Wrap to first note
    sta pattern_data,x
@done:
    rts
.endproc

; =============================================================================
; Cycle Note Down at Cursor
; =============================================================================
.proc CycleNoteDown
    .a8
    .i16

    lda cursor_y
    cmp #$03
    bcc @done

    jsr GetCursorPatternOffset
    lda pattern_data,x
    beq @done           ; Already off
    cmp #$01
    beq @to_off
    dec
    sta pattern_data,x
    rts
@to_off:
    lda #NOTE_OFF
    sta pattern_data,x
@done:
    rts
.endproc

; =============================================================================
; Recalculate Tempo (frames per tick)
; =============================================================================
.proc RecalcTempo
    .a8
    .i16

    ; Lookup table: map BPM range to frames per tick
    ; 16th notes at N BPM = N*4/60 per second
    ; frames per tick = 60 / (N*4/60) = 900/N
    lda bpm
    cmp #70
    bcc @bpm60
    cmp #90
    bcc @bpm80
    cmp #110
    bcc @bpm100
    cmp #130
    bcc @bpm120
    cmp #150
    bcc @bpm140
    cmp #170
    bcc @bpm160
    cmp #190
    bcc @bpm180
    lda #5
    bra @set
@bpm60:  lda #15
         bra @set
@bpm80:  lda #11
         bra @set
@bpm100: lda #9
         bra @set
@bpm120: lda #8
         bra @set
@bpm140: lda #6
         bra @set
@bpm160: lda #6
         bra @set
@bpm180: lda #5
@set:
    sta frames_per_tick
    rts
.endproc

; =============================================================================
; Update Sequencer (called every frame when playing)
; =============================================================================
.proc UpdateSequencer
    .a8
    rep #$10
    .i16

    lda playing
    beq @done

    ; Increment tick counter
    inc tick_counter
    lda tick_counter
    cmp frames_per_tick
    bcc @done           ; Not time for next step yet

    ; Reset tick counter
    stz tick_counter

    ; Save previous step for display update
    lda cur_step
    sta prev_step

    ; Trigger notes for current step
    jsr TriggerStep

    ; Advance to next step
    lda cur_step
    inc
    cmp #NUM_STEPS
    bcc @no_wrap
    lda #$00
@no_wrap:
    sta cur_step

    ; Flag display update
    lda #$01
    sta vram_update

@done:
    rts
.endproc

; =============================================================================
; Trigger all active notes on current step
; =============================================================================
.proc TriggerStep
    .a8
    .i16

    ; For each channel, check if step is active
    ldx #$0000          ; Channel counter

@chan_loop:
    phx

    ; Calculate pattern offset
    lda cur_pattern
    sta tmp3
    asl
    asl
    asl
    asl
    asl                 ; *32
    sta tmp3+1
    asl                 ; *64
    clc
    adc tmp3+1          ; *96
    sta tmp3

    txa                 ; Channel
    asl
    asl
    asl
    asl                 ; *16
    clc
    adc tmp3
    clc
    adc cur_step
    ; Zero-extend to 16-bit for proper TAY (B byte may be dirty)
    rep #$20
    and #$00FF
    tay
    sep #$20

    lda pattern_data,y  ; Get note value
    beq @next_chan       ; Skip if off

    ; Send key-on command to SPC700
    ; A = note value (1 = trigger for drums, note index for melodic)
    sta tmp3+1          ; Save note value

    plx                 ; Channel
    phx

    ; Command byte: $1x where x = channel
    txa
    ora #SPC_CMD_KEYON
    sta tmp3            ; Command byte

    ; Data1 = sample number (= channel number for our setup)
    ; Data2 = note index (0 = use default pitch, >0 = pitch table index)
    txa
    pha                 ; Sample number = channel number

    ; Determine if drum or melodic
    cpx #$0003
    bcs @melodic_cmd
    ; Drum: data2 = 0 (use default pitch)
    pla                 ; Sample number
    ldy #$0000          ; Note index 0 = default pitch
    bra @send_keyon
@melodic_cmd:
    pla                 ; Sample number
    ldy #$0000
    ; Note value is in tmp3+1
    phy
    lda tmp3+1
    ; Zero-extend to 16-bit for proper TAY
    rep #$20
    and #$00FF
    tay
    sep #$20
    bra @send_keyon2

@send_keyon:
    phy                 ; push note index
@send_keyon2:
    ; A = sample number, Y = note index on stack or in Y
    ; Send SPC command
    pha                 ; Save sample number

    ; Wait for SPC to be ready (port 0 should match our last counter)
    ; Actually for this simple protocol, just send:
    ; Port 1 = command byte (high nibble=cmd, low nibble=channel)
    ; Port 2 = sample number
    ; Port 3 = note index
    ; Port 0 = new counter (incremented)

    ply                 ; Note index
    pla                 ; Sample number

    ; Write ports 1-3 first
    lda tmp3            ; Command byte
    sta APUIO1

    plx                 ; Channel from outer stack
    phx
    txa                 ; Sample number = channel
    sta APUIO2

    tya                 ; Note index
    sta APUIO3

    ; Increment and write command counter to port 0
    inc spc_cmd_ctr
    lda spc_cmd_ctr
    sta APUIO0

    ; Wait for SPC to acknowledge (echo counter on port 0)
@wait_ack:
    cmp APUIO0
    bne @wait_ack

@next_chan:
    plx
    inx
    cpx #NUM_CHANNELS
    bcc @chan_loop

    rts
.endproc

; =============================================================================
; All Notes Off - key off all channels
; =============================================================================
.proc AllNotesOff
    .a8
    .i16

    ldx #$0000
@loop:
    ; Key off command: $2x
    txa
    ora #SPC_CMD_KEYOFF
    sta APUIO1
    stx APUIO2
    stz APUIO3

    inc spc_cmd_ctr
    lda spc_cmd_ctr
    sta APUIO0

    ; Wait for SPC to acknowledge
@wait_ack:
    cmp APUIO0
    bne @wait_ack

    inx
    cpx #NUM_CHANNELS
    bcc @loop

    rts
.endproc

; =============================================================================
; Update Echo State
; =============================================================================
.proc UpdateEchoState
    .a8
    .i16

    lda echo_on
    beq @disable
    ; Enable echo: delay=4, feedback=$40
    lda #SPC_CMD_ECHO
    sta APUIO1
    lda #$04
    sta APUIO2
    lda #$40
    sta APUIO3
    inc spc_cmd_ctr
    lda spc_cmd_ctr
    sta APUIO0
@wait_on:
    cmp APUIO0
    bne @wait_on
    rts

@disable:
    ; Disable echo: delay=0, feedback=0
    lda #SPC_CMD_ECHO
    sta APUIO1
    stz APUIO2
    stz APUIO3
    inc spc_cmd_ctr
    lda spc_cmd_ctr
    sta APUIO0
@wait_off:
    cmp APUIO0
    bne @wait_off
    rts
.endproc

; =============================================================================
; Update Display
; =============================================================================
.proc UpdateDisplay
    .a8
    rep #$10
    .i16

    ; Redraw status line
    jsr DrawStatusLine

    ; Redraw all channel steps (simple but complete)
    jsr DrawAllChannels

    ; Draw cursor
    ; Highlight the cursor position
    lda cursor_x
    clc
    adc #UI_COL_STEPS
    tax
    lda cursor_y
    clc
    adc #UI_ROW_CHAN0
    tay
    jsr CalcBufOffset

    ; Set cursor tile attribute to palette 7 (white highlight)
    ldy tmp1
    iny                 ; Attribute byte
    lda #(7 << 2)       ; Palette 7, no flip, no priority
    sta tilemap_buf,y

    ; Draw playhead indicator
    lda playing
    beq @no_playhead

    ; Clear previous playhead
    lda prev_step
    clc
    adc #UI_COL_STEPS
    tax
    ldy #UI_ROW_STEPNUMS
    jsr CalcBufOffset
    ldy tmp1
    ; Restore step number tile
    lda prev_step
    cmp #$09
    bcs @prev_hex
    clc
    adc #$01
    adc #('0' - $1F)
    bra @write_prev
@prev_hex:
    sec
    sbc #$09
    clc
    adc #('A' - $1F)
@write_prev:
    sta tilemap_buf,y
    iny
    lda #(0 << 2)       ; Default palette
    sta tilemap_buf,y

    ; Draw current playhead
    lda cur_step
    clc
    adc #UI_COL_STEPS
    tax
    ldy #UI_ROW_STEPNUMS
    jsr CalcBufOffset
    ldy tmp1
    lda #TILE_PLAYHEAD
    sta tilemap_buf,y
    iny
    lda #(1 << 2)       ; Pink palette for playhead
    sta tilemap_buf,y

@no_playhead:
    ; Flag VRAM update
    lda #$01
    sta vram_update

    rts
.endproc

; =============================================================================
; Screensaver - Check Idle Timer
; =============================================================================
.proc CheckIdleTimer
    .a8
    .i16

    ; If any button is pressed, reset timer
    lda joy1_press
    ora joy1_press+1
    beq @no_input
    ; Input detected: reset idle timer
    stz ss_idle_timer
    stz ss_idle_timer+1
    rts
@no_input:
    ; Increment 16-bit idle timer
    rep #$20
    .a16
    lda ss_idle_timer
    inc
    sta ss_idle_timer
    cmp #360            ; ~6 seconds at 60fps
    sep #$20
    .a8
    bcc @not_yet

    ; Activate screensaver
    jsr EnterScreensaver
@not_yet:
    rts
.endproc

; =============================================================================
; Screensaver - Enter
; =============================================================================
.proc EnterScreensaver
    .a8
    .i16

    lda #$01
    sta ss_active
    stz ss_phase
    stz ss_color_phase
    stz ss_mosaic
    stz ss_mosaic_dir

    ; Enable color math: add fixed color to BG1 and backdrop
    lda #$00
    sta CGSWSEL         ; Use fixed color (not subscreen)
    lda #$21            ; Add mode, apply to BG1 + backdrop
    sta CGADSUB

    ; Set up HDMA channel 1: BG1HOFS wavy scroll
    ; Mode 2 = write same register twice (for write-twice registers)
    lda #$02
    sta DMAP1
    lda #$0D            ; BG1HOFS ($210D)
    sta BBAD1
    ldx #.loword(hdma_scroll_tbl)
    stx A1T1L
    lda #$00
    sta A1B1

    ; Set up HDMA channel 2: COLDATA vertical gradient
    ; Mode 0 = 1 byte per transfer
    lda #$00
    sta DMAP2
    lda #$32            ; COLDATA ($2132)
    sta BBAD2
    ldx #.loword(hdma_color_tbl)
    stx A1T2L
    lda #$00
    sta A1B2

    ; Build initial HDMA tables
    jsr BuildScrollTable
    jsr BuildColorTable

    rts
.endproc

; =============================================================================
; Screensaver - Update (called every frame while active)
; =============================================================================
.proc UpdateScreensaver
    .a8
    .i16

    ; Check for any input to exit screensaver
    lda joy1_press
    ora joy1_press+1
    beq @no_exit
    jsr ExitScreensaver
    rts
@no_exit:

    ; Advance animation phase
    inc ss_phase

    ; Advance color phase every 4 frames
    lda frame_counter
    and #$03
    bne @skip_color
    inc ss_color_phase
@skip_color:

    ; Update mosaic every 6 frames
    lda frame_counter
    and #$07
    bne @skip_mosaic
    lda ss_mosaic_dir
    bmi @mos_down
    ; Growing
    lda ss_mosaic
    cmp #$04
    bcs @mos_reverse_up
    inc ss_mosaic
    bra @set_mosaic
@mos_reverse_up:
    lda #$80
    sta ss_mosaic_dir
    bra @set_mosaic
@mos_down:
    lda ss_mosaic
    beq @mos_reverse_dn
    dec ss_mosaic
    bra @set_mosaic
@mos_reverse_dn:
    stz ss_mosaic_dir
@set_mosaic:
    lda ss_mosaic
    asl
    asl
    asl
    asl                 ; size in upper nibble
    ora #$01            ; apply to BG1
    sta MOSAIC
@skip_mosaic:

    ; Rebuild HDMA tables with new phase
    jsr BuildScrollTable
    jsr BuildColorTable

    ; Animate palettes (write rainbow colors to CGRAM color 1 of each palette)
    jsr AnimatePalettes

    ; Flag VRAM update (for HDMA re-init in NMI)
    lda #$01
    sta vram_update

    rts
.endproc

; =============================================================================
; Screensaver - Exit
; =============================================================================
.proc ExitScreensaver
    .a8
    .i16

    stz ss_active
    stz ss_idle_timer
    stz ss_idle_timer+1

    ; Disable HDMA
    stz HDMAEN

    ; Disable color math
    stz CGSWSEL
    stz CGADSUB

    ; Reset mosaic
    stz MOSAIC

    ; Reset scroll
    stz BG1HOFS
    stz BG1HOFS

    ; Restore original palettes via DMA
    stz CGADD
    lda #$00
    sta DMAP0
    lda #$22
    sta BBAD0
    ldx #.loword(PaletteData)
    stx A1T0L
    lda #^PaletteData
    sta A1B0
    ldx #PaletteDataSize
    stx DAS0L
    lda #$01
    sta MDMAEN

    ; Redraw UI
    jsr DrawFullUI

    rts
.endproc

; =============================================================================
; Build HDMA scroll table (wavy sine effect)
; =============================================================================
.proc BuildScrollTable
    .a8
    .i16

    ldx #$0000          ; table byte index
    ldy #$0000          ; group counter (0-27)

@loop:
    ; Entry: [8] [scroll_lo] [scroll_hi]
    lda #$08
    sta hdma_scroll_tbl,x
    inx

    ; Sine index = (ss_phase + group * 2) & $1F
    tya
    asl
    clc
    adc ss_phase
    and #$1F

    ; Zero-extend for index
    phx
    rep #$20
    .a16
    and #$001F
    tax
    sep #$20
    .a8
    lda SineTable,x
    plx

    sta hdma_scroll_tbl,x   ; scroll low byte
    inx
    ; High byte: sign extend (if bit 7 set, high = $FF, else $00)
    bpl @pos
    lda #$FF
    bra @write_hi
@pos:
    lda #$00
@write_hi:
    sta hdma_scroll_tbl,x
    inx

    iny
    cpy #$001C          ; 28 groups
    bcc @loop

    ; Terminator
    lda #$00
    sta hdma_scroll_tbl,x

    rts
.endproc

; =============================================================================
; Build HDMA color gradient table (vertical color wash)
; =============================================================================
.proc BuildColorTable
    .a8
    .i16

    ; Writes to COLDATA ($2132): bits 7-5 select R/G/B, bits 4-0 = intensity
    ; We'll do a blue+green gradient that scrolls vertically
    ldx #$0000          ; table index
    ldy #$0000          ; group counter

@loop:
    ; 8 scanlines per entry
    lda #$08
    sta hdma_color_tbl,x
    inx

    ; Color intensity = triangle wave based on (group + phase/4) mod 28
    tya
    clc
    adc ss_phase
    ; Shift right 2 for slower scroll
    lsr
    lsr
    clc
    adc ss_color_phase
    and #$1F            ; mod 32

    ; Triangle wave: 0-15 up, 16-31 down
    cmp #$10
    bcc @ascending
    ; Descending: intensity = 31 - val
    eor #$1F
@ascending:
    ; Now A = 0-15, double it for 0-30 range
    asl
    and #$1F            ; clamp to 5-bit

    ; Set blue channel (bit 7) + green channel (bit 6) for cyan wash
    ora #$C0            ; bits 7+6 = blue + green
    sta hdma_color_tbl,x
    inx

    iny
    cpy #$001C
    bcc @loop

    ; Terminator
    lda #$00
    sta hdma_color_tbl,x

    rts
.endproc

; =============================================================================
; Animate palette colors (rainbow cycle)
; =============================================================================
.proc AnimatePalettes
    .a8
    .i16

    ; Write a cycling rainbow color to color entry 1 of each palette
    ; Also write a dimmer version to color entry 2
    ldx #$0000          ; palette index

@loop:
    ; CGRAM address = palette * 16 + 1
    txa
    asl
    asl
    asl
    asl                 ; * 16
    inc                 ; + 1 = color entry 1
    sta CGADD

    ; Rainbow index = (ss_color_phase + palette * 2) & $07
    txa
    asl
    clc
    adc ss_color_phase
    and #$07
    asl                 ; * 2 for word entries

    phx
    rep #$20
    .a16
    and #$00FF
    tay
    sep #$20
    .a8

    ; Write color 1 (bright)
    lda RainbowColors,y
    sta CGDATA          ; low byte
    lda RainbowColors+1,y
    sta CGDATA          ; high byte

    plx
    inx
    cpx #$0008
    bcc @loop

    rts
.endproc

; =============================================================================
; SPC700 Upload Routine
; =============================================================================
; Uploads driver code, samples, and data tables to SPC700 RAM
; using the IPL boot ROM protocol.
; =============================================================================
.proc UploadSPC
    .a8
    rep #$10
    .i16

    ; === SPC700 IPL Boot ROM Upload Protocol ===
    ; Payload format: dest_addr(2), size(2), data..., exec_addr(2), 0x0000

    ; Step 1: Wait for SPC700 IPL ready signal
@wait_ready:
    lda APUIO0
    cmp #$AA
    bne @wait_ready
    lda APUIO1
    cmp #$BB
    bne @wait_ready

    ldx #$0000          ; Payload read index

    ; Read destination address from payload
    lda SPCPayload,x
    sta APUIO2          ; Dest addr low -> port 2
    inx
    lda SPCPayload,x
    sta APUIO3          ; Dest addr high -> port 3
    inx

    ; Read block size
    lda SPCPayload,x
    sta tmp1            ; size lo
    inx
    lda SPCPayload,x
    sta tmp1+1          ; size hi
    inx

    ; Step 2: Begin first block transfer
    ; Port 1 = non-zero (signals "start transfer, don't execute")
    ; Port 0 = $CC (triggers IPL handshake)
    lda #$01
    sta APUIO1
    lda #$CC
    sta APUIO0

    ; Wait for IPL to echo $CC on port 0
@wait_cc:
    lda APUIO0
    cmp #$CC
    bne @wait_cc

    ; Step 3: Send data bytes one at a time
    stx tmp2            ; Save payload offset (points to first data byte)
    ldy #$0000          ; Byte counter within block

@byte_loop:
    ; Calculate source index = tmp2 + Y
    rep #$20
    .a16
    tya
    clc
    adc tmp2
    tax
    sep #$20
    .a8

    lda SPCPayload,x    ; Read data byte from ROM
    sta APUIO1           ; Write data to port 1

    tya                  ; A = byte counter (low byte)
    sta APUIO0           ; Write counter to port 0

    ; Wait for IPL to echo the counter
@wait_echo:
    cmp APUIO0
    bne @wait_echo

    iny                  ; Next byte

    ; Check if block done (Y == size)
    rep #$20
    .a16
    tya
    cmp tmp1
    sep #$20
    .a8
    bcc @byte_loop

    ; Step 4: Block done. Update payload position past the data.
    rep #$20
    .a16
    tya
    clc
    adc tmp2
    tax                  ; X = next position in payload
    sep #$20
    .a8

    ; Read terminator: exec_addr(2), size=0
    lda SPCPayload,x
    sta APUIO2           ; Exec addr low -> port 2
    inx
    lda SPCPayload,x
    sta APUIO3           ; Exec addr high -> port 3
    inx
    ; Skip the size field (should be $0000)
    inx
    inx

    ; Step 5: Signal execution
    ; Port 1 = 0 means "execute" (not "new block")
    ; Port 0 = value different from last counter (use counter+2)
    stz APUIO1
    tya                  ; Y = last counter + 1 (from the iny after last byte)
    inc                  ; +1 more = last_counter + 2
    sta APUIO0           ; Trigger execution

    ; Step 6: Wait for driver to signal ready ($AA/$BB)
@wait_driver:
    lda APUIO0
    cmp #$AA
    bne @wait_driver
    lda APUIO1
    cmp #$BB
    bne @wait_driver

    ; SPC700 driver is running - sync command counter
    ; Write 0 to port 0 so SPC driver exits its wait loop
    stz spc_cmd_ctr
    stz APUIO0

    ; Wait for SPC to echo 0 back on port 0 (confirms sync)
@wait_sync:
    lda APUIO0
    bne @wait_sync

    rts
.endproc

; =============================================================================
; ROM Data
; =============================================================================
.segment "RODATA"

; Channel label strings (null-terminated)
str_kick:   .byte "KIK", 0
str_snare:  .byte "SNR", 0
str_hihat:  .byte "HHT", 0
str_bass:   .byte "BAS", 0
str_lead:   .byte "LED", 0
str_pad:    .byte "PAD", 0

; Channel label pointer table
ChannelLabelPtrs:
    .word str_kick
    .word str_snare
    .word str_hihat
    .word str_bass
    .word str_lead
    .word str_pad

; Channel type table (0=drum, 1=melodic)
ChannelTypes:
    .byte CHAN_DRUM, CHAN_DRUM, CHAN_DRUM
    .byte CHAN_MELODIC, CHAN_MELODIC, CHAN_MELODIC

; UI strings
str_title:  .byte "MUSICK", 0
str_status: .byte "BPM:    PAT:  ECHO:", 0
str_on:     .byte "ON ", 0
str_off:    .byte "OFF", 0
str_help1:  .byte "A:EDIT B:PLAY X/Y:NOTE", 0
str_help2:  .byte "L/R:BPM START:ECHO", 0

; Note name table (for display, 3 chars each)
; Index 0 = off, 1-48 = C2-B5
NoteNames:
    .byte "..."        ; 0: off
    .byte "C2 "        ; 1
    .byte "C#2"        ; 2
    .byte "D2 "        ; 3
    .byte "D#2"        ; 4
    .byte "E2 "        ; 5
    .byte "F2 "        ; 6
    .byte "F#2"        ; 7
    .byte "G2 "        ; 8
    .byte "G#2"        ; 9
    .byte "A2 "        ; 10
    .byte "A#2"        ; 11
    .byte "B2 "        ; 12
    .byte "C3 "        ; 13
    .byte "C#3"        ; 14
    .byte "D3 "        ; 15
    .byte "D#3"        ; 16
    .byte "E3 "        ; 17
    .byte "F3 "        ; 18
    .byte "F#3"        ; 19
    .byte "G3 "        ; 20
    .byte "G#3"        ; 21
    .byte "A3 "        ; 22
    .byte "A#3"        ; 23
    .byte "B3 "        ; 24
    .byte "C4 "        ; 25
    .byte "C#4"        ; 26
    .byte "D4 "        ; 27
    .byte "D#4"        ; 28
    .byte "E4 "        ; 29
    .byte "F4 "        ; 30
    .byte "F#4"        ; 31
    .byte "G4 "        ; 32
    .byte "G#4"        ; 33
    .byte "A4 "        ; 34
    .byte "A#4"        ; 35
    .byte "B4 "        ; 36
    .byte "C5 "        ; 37
    .byte "C#5"        ; 38
    .byte "D5 "        ; 39
    .byte "D#5"        ; 40
    .byte "E5 "        ; 41
    .byte "F5 "        ; 42
    .byte "F#5"        ; 43
    .byte "G5 "        ; 44
    .byte "G#5"        ; 45
    .byte "A5 "        ; 46
    .byte "A#5"        ; 47
    .byte "B5 "        ; 48

; Screensaver sine table (32 entries, signed 8-bit, amplitude ~6 pixels)
SineTable:
    .byte   0,   1,   3,   4,   5,   6,   6,   6
    .byte   6,   6,   6,   5,   4,   3,   1,   0
    .byte   0,  <-1, <-3, <-4, <-5, <-6, <-6, <-6
    .byte  <-6, <-6, <-6, <-5, <-4, <-3, <-1,   0

; Rainbow colors for palette cycling (8 SNES 15-bit BGR colors)
; Format: %0bbbbbgggggrrrrr
RainbowColors:
    .word $001F   ; red
    .word $021F   ; orange
    .word $03FF   ; yellow
    .word $03E0   ; green
    .word $7FE0   ; cyan
    .word $7C00   ; blue
    .word $7C1F   ; magenta
    .word $2C1F   ; pink

; SPC700 upload payload (generated by tools/gendata.py)
SPCPayload:
    .incbin "../data/spc_payload.bin"

; Tile data (4bpp, generated by tools/gendata.py)
TileData:
    .incbin "../data/tiles.bin"
TileDataEnd:
TileDataSize = TileDataEnd - TileData

; Palette data (generated by tools/gendata.py)
PaletteData:
    .incbin "../data/palettes.bin"
PaletteDataEnd:
PaletteDataSize = PaletteDataEnd - PaletteData

; Pitch table (for reference by main CPU, also uploaded to SPC)
PitchTable:
    .incbin "../data/pitchtable.bin"

; =============================================================================
; ROM Header
; =============================================================================
.segment "HEADER"

    ; Internal ROM name (21 bytes, padded with spaces)
    .byte "MUSICK               "
    ; ROM layout (LoROM)
    .byte $20
    ; Cartridge type (ROM only)
    .byte $00
    ; ROM size (32KB = 2^15, value = 15 - 10 = 5)
    .byte $05
    ; RAM size (none)
    .byte $00
    ; Country (North America)
    .byte $01
    ; Developer ID
    .byte $00
    ; Version
    .byte $00
    ; Checksum complement (placeholder, will be fixed by tool)
    .word $FFFF
    ; Checksum (placeholder)
    .word $0000

; =============================================================================
; Interrupt Vectors
; =============================================================================
.segment "VECTORS"

    ; Native mode vectors (65816)
    .word $0000         ; Reserved
    .word $0000         ; Reserved
    .word $0000         ; COP
    .word $0000         ; BRK
    .word $0000         ; ABORT
    .word NMI           ; NMI
    .word $0000         ; Reserved
    .word IRQ           ; IRQ

    ; Emulation mode vectors (6502 compat)
    .word $0000         ; Reserved
    .word $0000         ; Reserved
    .word $0000         ; COP
    .word $0000         ; Reserved
    .word $0000         ; ABORT
    .word NMI           ; NMI
    .word Reset         ; RESET
    .word IRQ           ; IRQ
