#!/usr/bin/env python3
"""
Validate MUSICK ROM structure and trace the boot sequence.
Checks for common SNES initialization bugs.
"""

import struct
import sys

def read16(rom, offset):
    return struct.unpack_from('<H', rom, offset)[0]

def validate_rom(filename):
    with open(filename, 'rb') as f:
        rom = f.read()

    print(f"ROM size: {len(rom)} bytes ({len(rom)//1024} KB)")
    errors = []
    warnings = []

    # --- Header at $7FC0 ---
    header_offset = 0x7FC0
    title = rom[header_offset:header_offset+21].decode('ascii', errors='replace').strip()
    layout = rom[header_offset+21]
    cart_type = rom[header_offset+22]
    rom_size = rom[header_offset+23]
    ram_size = rom[header_offset+24]
    country = rom[header_offset+25]
    checksum_comp = read16(rom, header_offset + 28)
    checksum = read16(rom, header_offset + 30)

    print(f"\n--- ROM Header ---")
    print(f"Title: '{title}'")
    print(f"Layout: ${layout:02X} ({'LoROM' if layout == 0x20 else 'HiROM' if layout == 0x21 else 'UNKNOWN'})")
    print(f"ROM size byte: ${rom_size:02X} (claims {1 << rom_size} KB)")
    print(f"RAM size: ${ram_size:02X}")
    print(f"Checksum: ${checksum:04X}, Complement: ${checksum_comp:04X}")

    actual_size_kb = len(rom) // 1024
    claimed_size_kb = 1 << rom_size
    if claimed_size_kb != actual_size_kb:
        warnings.append(f"ROM size mismatch: header claims {claimed_size_kb}KB, actual is {actual_size_kb}KB")

    if (checksum ^ checksum_comp) != 0xFFFF:
        errors.append(f"Checksum/complement don't XOR to $FFFF: ${checksum:04X} ^ ${checksum_comp:04X} = ${checksum ^ checksum_comp:04X}")

    # --- Vectors ---
    # Native mode vectors at $FFE0
    # Emulation mode vectors at $FFF0
    native_nmi = read16(rom, 0x7FEA)
    emu_reset = read16(rom, 0x7FFC)
    emu_nmi = read16(rom, 0x7FFA)
    emu_irq = read16(rom, 0x7FFE)

    print(f"\n--- Vectors ---")
    print(f"Emulation RESET: ${emu_reset:04X}")
    print(f"Native NMI:      ${native_nmi:04X}")
    print(f"Emulation NMI:   ${emu_nmi:04X}")
    print(f"Emulation IRQ:   ${emu_irq:04X}")

    if emu_reset < 0x8000 or emu_reset > 0xFFFF:
        errors.append(f"RESET vector ${emu_reset:04X} outside ROM range")

    # --- Trace boot sequence ---
    print(f"\n--- Boot Trace ---")
    # Convert CPU address to ROM offset for LoROM
    def cpu_to_rom(addr):
        return addr - 0x8000

    reset_rom = cpu_to_rom(emu_reset)
    print(f"Reset handler at ROM offset ${reset_rom:04X}")

    # Check first few bytes of reset handler
    # Expected: SEI ($78), CLC ($18), XCE ($FB)
    b0 = rom[reset_rom]
    b1 = rom[reset_rom+1]
    b2 = rom[reset_rom+2]
    print(f"First bytes: ${b0:02X} ${b1:02X} ${b2:02X}")
    if b0 == 0x78 and b1 == 0x18 and b2 == 0xFB:
        print("  SEI, CLC, XCE - correct native mode switch")
    else:
        errors.append(f"Unexpected bytes at reset: ${b0:02X} ${b1:02X} ${b2:02X} (expected 78 18 FB)")

    # Scan for key register writes
    print(f"\n--- Key Register Writes (scanning ROM) ---")

    # Look for STA $2100 (INIDISP) - should find force blank ($80) then enable ($0F)
    inidisp_writes = []
    bg1sc_writes = []
    bgmode_writes = []
    vmain_writes = []
    tm_writes = []
    nmitimen_writes = []

    for i in range(len(rom) - 3):
        # STA abs (8D ll hh) with .a8
        if rom[i] == 0x8D:
            addr = read16(rom, i+1)
            # Look for what was loaded before this STA
            # Check previous instruction for LDA #imm (A9 xx)
            if i >= 2 and rom[i-2] == 0xA9:
                val = rom[i-1]
            elif i >= 3 and rom[i-3] == 0xA9:
                val = rom[i-2]
            else:
                val = None

            if addr == 0x2100 and val is not None:
                inidisp_writes.append((i, val))
            elif addr == 0x2107 and val is not None:
                bg1sc_writes.append((i, val))
            elif addr == 0x2105 and val is not None:
                bgmode_writes.append((i, val))
            elif addr == 0x2115 and val is not None:
                vmain_writes.append((i, val))
            elif addr == 0x212C and val is not None:
                tm_writes.append((i, val))
            elif addr == 0x4200 and val is not None:
                nmitimen_writes.append((i, val))

    print(f"INIDISP ($2100) writes: {['${:02X}'.format(v) for _, v in inidisp_writes]}")
    print(f"BGMODE  ($2105) writes: {['${:02X}'.format(v) for _, v in bgmode_writes]}")
    print(f"BG1SC   ($2107) writes: {['${:02X}'.format(v) for _, v in bg1sc_writes]}")
    print(f"TM      ($212C) writes: {['${:02X}'.format(v) for _, v in tm_writes]}")
    print(f"VMAIN   ($2115) writes: {['${:02X}'.format(v) for _, v in vmain_writes]}")
    print(f"NMITIMEN($4200) writes: {['${:02X}'.format(v) for _, v in nmitimen_writes]}")

    # Validate BG1SC
    for _, val in bg1sc_writes:
        tilemap_addr = ((val >> 2) & 0x3F) * 0x0400
        size_bits = val & 0x03
        print(f"\n  BG1SC=${val:02X}: tilemap at VRAM ${tilemap_addr:04X}, size={'32x32' if size_bits==0 else '64x32' if size_bits==1 else '32x64' if size_bits==2 else '64x64'}")

    # Check for INIDISP sequence: first $80 (blank), later $0F (on)
    if inidisp_writes:
        first_val = inidisp_writes[0][1]
        if first_val != 0x80:
            warnings.append(f"First INIDISP write is ${first_val:02X}, expected $80 (force blank)")
        if len(inidisp_writes) >= 2:
            last_val = inidisp_writes[-1][1]
            if last_val == 0x0F:
                print(f"\n  Screen enable sequence: blank(${first_val:02X}) -> on(${last_val:02X}) - OK")
            else:
                errors.append(f"Last INIDISP write is ${last_val:02X}, expected $0F (screen on)")
        else:
            errors.append("Only one INIDISP write found - screen may never be enabled")

    # Check BGMODE
    for _, val in bgmode_writes:
        mode = val & 0x07
        print(f"\n  BG Mode {mode}")

    # Check TM (main screen designation)
    for _, val in tm_writes:
        bgs = []
        if val & 0x01: bgs.append("BG1")
        if val & 0x02: bgs.append("BG2")
        if val & 0x04: bgs.append("BG3")
        if val & 0x08: bgs.append("BG4")
        if val & 0x10: bgs.append("OBJ")
        print(f"\n  Main screen layers: {', '.join(bgs) if bgs else 'NONE'}")
        if not bgs:
            errors.append("TM=$00: No layers enabled on main screen!")

    # --- Check for SPC700 upload hang risk ---
    print(f"\n--- SPC Upload Analysis ---")
    # Look for reads of $2140 in tight loops (CMP #$AA pattern)
    spc_wait_count = 0
    for i in range(len(rom) - 4):
        # LDA $2140 (AD 40 21) followed by CMP #$AA (C9 AA) or CMP #$CC (C9 CC)
        if rom[i] == 0xAD and rom[i+1] == 0x40 and rom[i+2] == 0x21:
            if i + 5 < len(rom) and rom[i+3] == 0xC9:
                cmp_val = rom[i+4]
                print(f"  Found SPC port 0 poll at ROM ${i:04X}, comparing with ${cmp_val:02X}")
                spc_wait_count += 1

    if spc_wait_count > 0:
        print(f"  {spc_wait_count} SPC polling loops found")
        warnings.append("SPC upload uses polling - if SPC protocol is wrong, boot will hang forever")

    # --- Check BG12NBA (tile data base) ---
    print(f"\n--- Tile Data Base ---")
    for i in range(len(rom) - 3):
        if rom[i] == 0x8D:
            addr = read16(rom, i+1)
            if addr == 0x210B:  # BG12NBA
                # Find preceding LDA
                if i >= 2 and rom[i-2] == 0xA9:
                    val = rom[i-1]
                    bg1_base = (val & 0x0F) * 0x1000
                    bg2_base = ((val >> 4) & 0x0F) * 0x1000
                    print(f"  BG12NBA=${val:02X}: BG1 tiles at VRAM ${bg1_base:04X}, BG2 tiles at VRAM ${bg2_base:04X}")

    # --- Check DMA transfers ---
    print(f"\n--- DMA Analysis ---")
    # Look for writes to VMADDL ($2116) to find VRAM DMA destinations
    for i in range(len(rom) - 5):
        # STX $2116 (8E 16 21) - 16-bit store to VMADDL
        if rom[i] == 0x8E and rom[i+1] == 0x16 and rom[i+2] == 0x21:
            # The value in X was likely loaded just before
            # Look for LDX #imm16 (A2 ll hh) before this
            for j in range(max(0, i-10), i):
                if rom[j] == 0xA2 and j+2 < i:
                    vram_addr = read16(rom, j+1)
                    print(f"  DMA to VRAM ${vram_addr:04X} (at ROM ${i:04X})")

    # --- Summary ---
    print(f"\n{'='*50}")
    if errors:
        print(f"ERRORS ({len(errors)}):")
        for e in errors:
            print(f"  [X] {e}")
    if warnings:
        print(f"WARNINGS ({len(warnings)}):")
        for w in warnings:
            print(f"  [!] {w}")
    if not errors and not warnings:
        print("All checks passed!")

    return len(errors) == 0


if __name__ == "__main__":
    fn = sys.argv[1] if len(sys.argv) > 1 else "musick.sfc"
    validate_rom(fn)
