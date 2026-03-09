; =============================================================================
; SNES Register Definitions
; =============================================================================

; PPU Registers
INIDISP     = $2100   ; Display control (force blank, brightness)
OBSEL       = $2101   ; Object size and base
OAMADDL     = $2102   ; OAM address low
OAMADDH     = $2103   ; OAM address high
OAMDATA     = $2104   ; OAM data write
BGMODE      = $2105   ; BG mode and character size
MOSAIC      = $2106   ; Mosaic
BG1SC       = $2107   ; BG1 tilemap address and size
BG2SC       = $2108   ; BG2 tilemap address and size
BG3SC       = $2109   ; BG3 tilemap address and size
BG4SC       = $210A   ; BG4 tilemap address and size
BG12NBA     = $210B   ; BG1/2 tile data base address
BG34NBA     = $210C   ; BG3/4 tile data base address
BG1HOFS     = $210D   ; BG1 horizontal scroll
BG1VOFS     = $210E   ; BG1 vertical scroll
BG2HOFS     = $210F   ; BG2 horizontal scroll
BG2VOFS     = $2110   ; BG2 vertical scroll
BG3HOFS     = $2111   ; BG3 horizontal scroll
BG3VOFS     = $2112   ; BG3 vertical scroll
BG4HOFS     = $2113   ; BG4 horizontal scroll
BG4VOFS     = $2114   ; BG4 vertical scroll
VMAIN       = $2115   ; VRAM address increment
VMADDL      = $2116   ; VRAM address low
VMADDH      = $2117   ; VRAM address high
VMDATAL     = $2118   ; VRAM data write low
VMDATAH     = $2119   ; VRAM data write high
M7SEL       = $211A   ; Mode 7 settings
CGADD       = $2121   ; CGRAM (palette) address
CGDATA      = $2122   ; CGRAM data write
TM          = $212C   ; Main screen designation
TS          = $212D   ; Sub screen designation
TMW         = $212E   ; Window mask main screen
TSW         = $212F   ; Window mask sub screen
CGSWSEL     = $2130   ; Color math control A
CGADSUB     = $2131   ; Color math control B
COLDATA     = $2132   ; Fixed color data
SETINI      = $2133   ; Screen mode select

; DMA Registers
DMAP0       = $4300   ; DMA control channel 0
BBAD0       = $4301   ; DMA destination channel 0
A1T0L       = $4302   ; DMA source address low channel 0
A1T0H       = $4303   ; DMA source address high channel 0
A1B0        = $4304   ; DMA source bank channel 0
DAS0L       = $4305   ; DMA size low channel 0
DAS0H       = $4306   ; DMA size high channel 0

DMAP1       = $4310
BBAD1       = $4311
A1T1L       = $4312
A1T1H       = $4313
A1B1        = $4314
DAS1L       = $4315
DAS1H       = $4316

DMAP2       = $4320
BBAD2       = $4321
A1T2L       = $4322
A1T2H       = $4323
A1B2        = $4324
DAS2L       = $4325
DAS2H       = $4326

; CPU I/O Registers
NMITIMEN    = $4200   ; Interrupt enable
HTIMEL      = $4207   ; H-counter timer low
HTIMEH      = $4208   ; H-counter timer high
VTIMEL      = $4209   ; V-counter timer low
VTIMEH      = $420A   ; V-counter timer high
MDMAEN      = $420B   ; DMA enable
HDMAEN      = $420C   ; HDMA enable
MEMSEL      = $420D   ; ROM speed

; Controller Registers
JOYOUT      = $4016   ; Joypad output
JOYSER0     = $4016   ; Joypad serial data 0
JOYSER1     = $4017   ; Joypad serial data 1
RDNMI       = $4210   ; NMI flag and version
TIMEUP      = $4211   ; IRQ flag
HVBJOY      = $4212   ; PPU status (H/V blank, joypad busy)
JOY1L       = $4218   ; Joypad 1 data low
JOY1H       = $4219   ; Joypad 1 data high
JOY2L       = $421A   ; Joypad 2 data low
JOY2H       = $421B   ; Joypad 2 data high

; SPC700 Communication Ports
APUIO0      = $2140   ; APU I/O port 0
APUIO1      = $2141   ; APU I/O port 1
APUIO2      = $2142   ; APU I/O port 2
APUIO3      = $2143   ; APU I/O port 3

; Multiply/Divide
WRMPYA      = $4202   ; Multiplicand A
WRMPYB      = $4203   ; Multiplicand B
RDMPYL      = $4216   ; Multiply result low
RDMPYH      = $4217   ; Multiply result high

; Joypad Button Masks (for JOY1H:JOY1L as 16-bit)
JOY_B       = $8000
JOY_Y       = $4000
JOY_SELECT  = $2000
JOY_START   = $1000
JOY_UP      = $0800
JOY_DOWN    = $0400
JOY_LEFT    = $0200
JOY_RIGHT   = $0100
JOY_A       = $0080
JOY_X       = $0040
JOY_L       = $0020
JOY_R       = $0010

; VRAM layout (word addresses)
; BG1 tiles at VRAM $0000 (char base 0)
; BG1 tilemap at VRAM $1000 (SC address $08, meaning $1000 words)
VRAM_BG1_TILES  = $0000
VRAM_BG1_MAP    = $1000
