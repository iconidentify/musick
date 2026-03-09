#!/usr/bin/env python3
"""Fix SNES ROM checksum in the header."""

import sys

def fix_checksum(filename):
    with open(filename, "rb") as f:
        rom = bytearray(f.read())

    # LoROM header checksum location: offset $7FDC-$7FDF
    # $7FDC-$7FDD = checksum complement
    # $7FDE-$7FDF = checksum

    # Clear existing checksum fields
    rom[0x7FDC] = 0xFF
    rom[0x7FDD] = 0xFF
    rom[0x7FDE] = 0x00
    rom[0x7FDF] = 0x00

    # Calculate checksum (sum of all bytes, 16-bit)
    checksum = sum(rom) & 0xFFFF
    complement = checksum ^ 0xFFFF

    rom[0x7FDC] = complement & 0xFF
    rom[0x7FDD] = (complement >> 8) & 0xFF
    rom[0x7FDE] = checksum & 0xFF
    rom[0x7FDF] = (checksum >> 8) & 0xFF

    with open(filename, "wb") as f:
        f.write(rom)

    print(f"Checksum: ${checksum:04X}, Complement: ${complement:04X}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <rom.sfc>")
        sys.exit(1)
    fix_checksum(sys.argv[1])
