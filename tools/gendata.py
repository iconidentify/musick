#!/usr/bin/env python3
"""
MUSICK - SNES Electronic Music Maker
Data Generator

Generates all binary data needed by the ROM:
- SPC700 sound driver machine code
- BRR-encoded instrument samples (kick, snare, hihat, bass, lead, pad)
- 4bpp font tiles for the UI
- SNES color palettes
- Pitch lookup table
- Sample directory for SPC700 DSP
"""

import math
import struct
import os
import sys

DATA_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data")

# =============================================================================
# SPC700 Mini-Assembler
# =============================================================================

class SPC700Asm:
    """Minimal SPC700 assembler for generating driver code."""

    def __init__(self, base=0x0200):
        self.code = bytearray()
        self.base = base
        self.labels = {}
        self.fixups = []  # (byte_offset, label_name, is_word)

    def here(self):
        return self.base + len(self.code)

    def label(self, name):
        self.labels[name] = self.here()

    def emit(self, *bs):
        for b in bs:
            self.code.append(b & 0xFF)

    # -- MOV instructions --
    def mov_dp_imm(self, dp, imm):
        self.emit(0x8F, imm, dp)

    def mov_a_imm(self, imm):
        self.emit(0xE8, imm)

    def mov_a_dp(self, dp):
        self.emit(0xE4, dp)

    def mov_dp_a(self, dp):
        self.emit(0xC4, dp)

    def mov_a_abs(self, addr):
        self.emit(0xE5, addr & 0xFF, (addr >> 8) & 0xFF)

    def mov_abs_a(self, addr):
        self.emit(0xC5, addr & 0xFF, (addr >> 8) & 0xFF)

    def mov_a_absx(self, addr):
        self.emit(0xF5, addr & 0xFF, (addr >> 8) & 0xFF)

    def mov_x_imm(self, imm):
        self.emit(0xCD, imm)

    def mov_y_imm(self, imm):
        self.emit(0xAD, imm)

    def mov_sp_x(self):
        self.emit(0xBD)

    def mov_a_x(self):
        self.emit(0x7D)

    def mov_x_a(self):
        self.emit(0x5D)

    def mov_y_a(self):
        self.emit(0xFD)

    def mov_a_y(self):
        self.emit(0xDD)

    def mov_a_dpx(self, dp):
        self.emit(0xF4, dp)

    def mov_dpx_a(self, dp):
        self.emit(0xD4, dp)

    def mov_a_xind(self):
        """MOV A, (X) - indirect through X"""
        self.emit(0xE6)

    # -- Arithmetic --
    def adc_a_imm(self, imm):
        self.emit(0x88, imm)

    def sbc_a_imm(self, imm):
        self.emit(0xA8, imm)

    def and_a_imm(self, imm):
        self.emit(0x28, imm)

    def or_a_imm(self, imm):
        self.emit(0x08, imm)

    def eor_a_imm(self, imm):
        self.emit(0x48, imm)

    def cmp_a_imm(self, imm):
        self.emit(0x68, imm)

    def cmp_a_dp(self, dp):
        self.emit(0x64, dp)

    def cmp_x_imm(self, imm):
        self.emit(0xC8, imm)

    def asl_a(self):
        self.emit(0x1C)

    def lsr_a(self):
        self.emit(0x5C)

    def rol_a(self):
        self.emit(0x3C)

    def inc_a(self):
        self.emit(0xBC)

    def dec_a(self):
        self.emit(0x9C)

    def inc_x(self):
        self.emit(0x3D)

    def dec_x(self):
        self.emit(0x1D)

    def inc_y(self):
        self.emit(0xFC)

    def dec_y(self):
        self.emit(0xDC)

    def clrc(self):
        self.emit(0x60)

    def setc(self):
        self.emit(0x80)

    # -- Branches --
    def _branch(self, opcode, label):
        self.emit(opcode, 0x00)
        self.fixups.append((len(self.code) - 1, label, False))

    def bra(self, label):
        self._branch(0x2F, label)

    def beq(self, label):
        self._branch(0xF0, label)

    def bne(self, label):
        self._branch(0xD0, label)

    def bcs(self, label):
        self._branch(0xB0, label)

    def bcc(self, label):
        self._branch(0x90, label)

    def bmi(self, label):
        self._branch(0x30, label)

    def bpl(self, label):
        self._branch(0x10, label)

    # -- Control --
    def nop(self):
        self.emit(0x00)

    def call(self, label):
        self.emit(0x3F, 0x00, 0x00)
        self.fixups.append((len(self.code) - 2, label, True))

    def ret(self):
        self.emit(0x6F)

    def jmp(self, label):
        self.emit(0x5F, 0x00, 0x00)
        self.fixups.append((len(self.code) - 2, label, True))

    # -- Stack --
    # -- Memory indirect --
    def mov_ind_y_a(self, dp):
        """MOV (dp)+Y, A - store A at address (dp+1:dp)+Y"""
        self.emit(0xD7, dp)

    def inc_dp(self, dp):
        """INC dp - increment direct page byte"""
        self.emit(0xAB, dp)

    def push_a(self):
        self.emit(0x2D)

    def pop_a(self):
        self.emit(0xAE)

    def push_x(self):
        self.emit(0x4D)

    def pop_x(self):
        self.emit(0xCE)

    def push_y(self):
        self.emit(0x6D)

    def pop_y(self):
        self.emit(0xEE)

    # -- 16-bit --
    def movw_ya_dp(self, dp):
        self.emit(0xBA, dp)

    def movw_dp_ya(self, dp):
        self.emit(0xDA, dp)

    # -- Resolve and output --
    def resolve(self):
        for offset, label, is_word in self.fixups:
            if label not in self.labels:
                raise ValueError(f"Undefined label: {label}")
            target = self.labels[label]
            if is_word:
                self.code[offset] = target & 0xFF
                self.code[offset + 1] = (target >> 8) & 0xFF
            else:
                current = self.base + offset + 1
                rel = target - current
                if rel < -128 or rel > 127:
                    raise ValueError(f"Branch to '{label}' out of range: {rel}")
                self.code[offset] = rel & 0xFF

    def get_code(self):
        self.resolve()
        return bytes(self.code)


# =============================================================================
# SPC700 Driver
# =============================================================================

# SPC700 memory map:
#   $0000-$00FF  Direct page (driver variables)
#   $0100-$01FF  Stack
#   $0200-$03FF  Driver code
#   $0400-$045F  Pitch table (48 entries * 2 bytes)
#   $0460-$048F  ADSR preset table (8 instruments * 6 bytes)
#   $0490-$04FF  Reserved
#   $0500-$053F  Sample directory (8 entries * 4 bytes, padded)
#   $0540-$1FFF  Sample data
#   $6000-$7FFF  Echo buffer (EDL=4, 8KB)

# Direct page variables
DP_CMD_CTR    = 0x00  # Last processed command counter
DP_TEMP       = 0x01  # Temp
DP_REGBASE    = 0x02  # DSP register base for current channel
DP_KON_BITS   = 0x03  # KON bit mask
DP_KOFF_BITS  = 0x04  # KOFF bit mask
DP_PITCH_LO   = 0x05  # Temp pitch lo
DP_PITCH_HI   = 0x06  # Temp pitch hi

# SPC700 I/O registers
SPC_CTRL    = 0xF1
SPC_DSPADDR = 0xF2
SPC_DSPDATA = 0xF3
SPC_PORT0   = 0xF4
SPC_PORT1   = 0xF5
SPC_PORT2   = 0xF6
SPC_PORT3   = 0xF7

# DSP registers
DSP_VOL_L   = 0x00
DSP_VOL_R   = 0x01
DSP_PITCH_L = 0x02
DSP_PITCH_H = 0x03
DSP_SRCN    = 0x04
DSP_ADSR1   = 0x05
DSP_ADSR2   = 0x06
DSP_GAIN    = 0x07
DSP_MVOL_L  = 0x0C
DSP_MVOL_R  = 0x1C
DSP_EVOL_L  = 0x2C
DSP_EVOL_R  = 0x3C
DSP_KON     = 0x4C
DSP_KOFF    = 0x5C
DSP_FLG     = 0x6C
DSP_ENDX    = 0x7C
DSP_EFB     = 0x0D
DSP_PMON    = 0x2D
DSP_NON     = 0x3D
DSP_EON     = 0x4D
DSP_DIR     = 0x5D
DSP_ESA     = 0x6D
DSP_EDL     = 0x7D
DSP_FIR0    = 0x0F
DSP_FIR1    = 0x1F
DSP_FIR2    = 0x2F
DSP_FIR3    = 0x3F
DSP_FIR4    = 0x4F
DSP_FIR5    = 0x5F
DSP_FIR6    = 0x6F
DSP_FIR7    = 0x7F

# Addresses of data tables in SPC RAM
# NOTE: These must NOT overlap with driver code (~590 bytes at $0200-$044D)
# Driver includes echo buffer clear and sync handshake, so tables start at $0460
PITCH_TABLE_ADDR = 0x0460  # 48 notes * 2 bytes = 96 bytes ($0460-$04BF)
ADSR_TABLE_ADDR  = 0x04C0  # 8 instruments * 8 bytes = 64 bytes ($04C0-$04FF)
SAMPLE_DIR_ADDR  = 0x0500  # 8 entries * 4 bytes = 32 bytes ($0500-$051F)
SAMPLE_DATA_ADDR = 0x0600  # BRR samples start here (page-aligned for DIR)


def build_spc_driver():
    """Assemble the SPC700 sound driver."""
    # Additional DP variables for ADSR lookup
    DP_ADSR1_VAL = 0x08
    DP_ADSR2_VAL = 0x09
    DP_VOL_L_VAL = 0x0A
    DP_VOL_R_VAL = 0x0B

    a = SPC700Asm(base=0x0200)

    # ---- Initialization ----
    a.label("init")
    a.mov_x_imm(0xFF)
    a.mov_sp_x()
    a.mov_dp_imm(SPC_CTRL, 0x80)  # Disable IPL ROM
    a.mov_dp_imm(DP_CMD_CTR, 0x00)

    # DSP init: table-driven. Register/value pairs in init_table.
    # Use a loop to write all DSP registers.
    a.mov_x_imm(0x00)
    a.label("init_dsp_loop")
    a.mov_a_absx(0x0000)  # placeholder, will be fixed below
    a.cmp_a_imm(0xFF)     # end marker
    a.beq("init_dsp_done")
    a.mov_dp_a(SPC_DSPADDR)
    a.inc_x()
    a.mov_a_absx(0x0000)  # placeholder
    a.mov_dp_a(SPC_DSPDATA)
    a.inc_x()
    a.bra("init_dsp_loop")
    a.label("init_dsp_done")

    # Key off all channels
    a.mov_dp_imm(SPC_DSPADDR, DSP_KOFF)
    a.mov_dp_imm(SPC_DSPDATA, 0xFF)

    # Clear echo buffer ($6000-$7FFF) to prevent startup noise burst
    # Uses DP $10/$11 as a 16-bit pointer
    a.mov_dp_imm(0x10, 0x00)       # ptr lo
    a.mov_dp_imm(0x11, 0x60)       # ptr hi = $60 (echo buffer start)
    a.mov_a_imm(0x00)              # value to write
    a.mov_y_imm(0x00)              # offset
    a.label("echo_clear")
    a.mov_ind_y_a(0x10)            # MOV (ptr)+Y, A = write 0
    a.inc_y()                      # next byte
    a.bne("echo_clear")            # inner loop: 256 bytes per page
    a.inc_dp(0x11)                 # next page
    a.push_a()                     # save A=0
    a.mov_a_dp(0x11)               # check page number
    a.cmp_a_imm(0x80)              # reached $80 = end of echo buffer?
    a.pop_a()                      # restore A=0 (doesn't affect carry)
    a.bcc("echo_clear")            # outer loop until page >= $80

    # Clear FLG - unmute, enable echo writes (buffer is now zeroed)
    a.mov_dp_imm(SPC_DSPADDR, DSP_FLG)
    a.mov_dp_imm(SPC_DSPDATA, 0x00)

    # Signal ready to main CPU
    a.mov_dp_imm(SPC_PORT0, 0xAA)
    a.mov_dp_imm(SPC_PORT1, 0xBB)

    # Wait for CPU to sync (write 0 to port 0), then echo it back
    a.label("wait_cpu_sync")
    a.mov_a_dp(SPC_PORT0)          # read what CPU wrote to port 0
    a.bne("wait_cpu_sync")         # loop until CPU writes 0
    a.mov_dp_a(DP_CMD_CTR)         # DP_CMD_CTR = 0
    a.mov_dp_a(SPC_PORT0)          # echo 0 back so CPU knows we're synced

    # ---- Main Command Loop ----
    a.label("main_loop")
    a.mov_a_dp(SPC_PORT0)
    a.cmp_a_dp(DP_CMD_CTR)
    a.beq("main_loop")

    a.mov_dp_a(DP_CMD_CTR)
    a.mov_a_dp(SPC_PORT1)
    a.mov_dp_a(DP_TEMP)
    a.and_a_imm(0xF0)

    # Dispatch using BNE + JMP trampolines (avoids branch range issues)
    a.cmp_a_imm(0x10)
    a.bne("not_keyon")
    a.jmp("cmd_key_on")
    a.label("not_keyon")

    a.cmp_a_imm(0x20)
    a.bne("not_keyoff")
    a.jmp("cmd_key_off")
    a.label("not_keyoff")

    a.cmp_a_imm(0x30)
    a.bne("not_pitch")
    a.jmp("cmd_set_pitch")
    a.label("not_pitch")

    a.cmp_a_imm(0x40)
    a.bne("not_vol")
    a.jmp("cmd_set_vol")
    a.label("not_vol")

    a.cmp_a_imm(0x50)
    a.bne("not_echo")
    a.jmp("cmd_set_echo")
    a.label("not_echo")

    a.cmp_a_imm(0x60)
    a.bne("not_master")
    a.jmp("cmd_set_master")
    a.label("not_master")

    # Unknown command, acknowledge and loop
    a.label("ack_and_loop")
    a.mov_a_dp(DP_CMD_CTR)
    a.mov_dp_a(SPC_PORT0)
    a.bra("main_loop")

    # ---- SUBROUTINE: calc_regbase ----
    a.label("calc_regbase")
    a.mov_a_dp(DP_TEMP)
    a.and_a_imm(0x07)
    a.mov_x_a()
    a.asl_a()
    a.asl_a()
    a.asl_a()
    a.asl_a()
    a.mov_dp_a(DP_REGBASE)
    a.mov_a_imm(0x01)
    a.label("shift_loop")
    a.cmp_x_imm(0x00)
    a.beq("shift_done")
    a.asl_a()
    a.dec_x()
    a.bra("shift_loop")
    a.label("shift_done")
    a.mov_dp_a(DP_KON_BITS)
    a.ret()

    # ---- Helper: write DSP reg ----
    # Writes A to DSP register (DP_REGBASE + X offset)
    # Input: A=value, X should be set to DSP offset before calling
    # Actually let me just inline it for clarity.

    # ---- KEY ON ----
    a.label("cmd_key_on")
    a.call("calc_regbase")

    # Set SRCN
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_SRCN)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(SPC_PORT2)
    a.mov_dp_a(SPC_DSPDATA)

    # Look up ADSR preset: sample * 8, read into DP vars
    a.mov_a_dp(SPC_PORT2)
    a.asl_a()
    a.asl_a()
    a.asl_a()
    a.mov_x_a()

    a.mov_a_absx(ADSR_TABLE_ADDR)      # ADSR1
    a.mov_dp_a(DP_ADSR1_VAL)
    a.inc_x()
    a.mov_a_absx(ADSR_TABLE_ADDR)      # ADSR2
    a.mov_dp_a(DP_ADSR2_VAL)
    a.inc_x()
    a.mov_a_absx(ADSR_TABLE_ADDR)      # VOL_L
    a.mov_dp_a(DP_VOL_L_VAL)
    a.inc_x()
    a.mov_a_absx(ADSR_TABLE_ADDR)      # VOL_R
    a.mov_dp_a(DP_VOL_R_VAL)
    a.inc_x()
    a.mov_a_absx(ADSR_TABLE_ADDR)      # default PITCH_L
    a.mov_dp_a(DP_PITCH_LO)
    a.inc_x()
    a.mov_a_absx(ADSR_TABLE_ADDR)      # default PITCH_H
    a.mov_dp_a(DP_PITCH_HI)

    # Override pitch if port 3 is non-zero (note index)
    a.mov_a_dp(SPC_PORT3)
    a.beq("use_default_pitch")
    a.dec_a()                    # 1-based to 0-based
    a.asl_a()                    # *2 for 16-bit entries
    a.mov_x_a()
    a.mov_a_absx(PITCH_TABLE_ADDR)
    a.mov_dp_a(DP_PITCH_LO)
    a.inc_x()
    a.mov_a_absx(PITCH_TABLE_ADDR)
    a.mov_dp_a(DP_PITCH_HI)
    a.label("use_default_pitch")

    # Write ADSR1
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_ADSR1)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_ADSR1_VAL)
    a.mov_dp_a(SPC_DSPDATA)

    # Write ADSR2
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_ADSR2)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_ADSR2_VAL)
    a.mov_dp_a(SPC_DSPDATA)

    # Write VOL_L
    a.mov_a_dp(DP_REGBASE)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_VOL_L_VAL)
    a.mov_dp_a(SPC_DSPDATA)

    # Write VOL_R
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_VOL_R)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_VOL_R_VAL)
    a.mov_dp_a(SPC_DSPDATA)

    # Write pitch
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_PITCH_L)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_PITCH_LO)
    a.mov_dp_a(SPC_DSPDATA)

    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_PITCH_H)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(DP_PITCH_HI)
    a.mov_dp_a(SPC_DSPDATA)

    # Trigger KON
    a.mov_dp_imm(SPC_DSPADDR, DSP_KON)
    a.mov_a_dp(DP_KON_BITS)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    # ---- KEY OFF ----
    a.label("cmd_key_off")
    a.call("calc_regbase")
    a.mov_dp_imm(SPC_DSPADDR, DSP_KOFF)
    a.mov_a_dp(DP_KON_BITS)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    # ---- SET PITCH ----
    a.label("cmd_set_pitch")
    a.call("calc_regbase")
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_PITCH_L)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(SPC_PORT2)
    a.mov_dp_a(SPC_DSPDATA)
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(DSP_PITCH_H)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(SPC_PORT3)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    # ---- SET VOLUME ----
    a.label("cmd_set_vol")
    a.call("calc_regbase")
    a.mov_a_dp(DP_REGBASE)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(SPC_PORT2)
    a.mov_dp_a(SPC_DSPDATA)
    a.mov_a_dp(DP_REGBASE)
    a.clrc()
    a.adc_a_imm(0x01)
    a.mov_dp_a(SPC_DSPADDR)
    a.mov_a_dp(SPC_PORT3)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    # ---- SET ECHO ----
    a.label("cmd_set_echo")
    a.mov_dp_imm(SPC_DSPADDR, DSP_EDL)
    a.mov_a_dp(SPC_PORT2)
    a.mov_dp_a(SPC_DSPDATA)
    a.mov_dp_imm(SPC_DSPADDR, DSP_EFB)
    a.mov_a_dp(SPC_PORT3)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    # ---- SET MASTER VOL ----
    a.label("cmd_set_master")
    a.mov_dp_imm(SPC_DSPADDR, DSP_MVOL_L)
    a.mov_a_dp(SPC_PORT2)
    a.mov_dp_a(SPC_DSPDATA)
    a.mov_dp_imm(SPC_DSPADDR, DSP_MVOL_R)
    a.mov_a_dp(SPC_PORT3)
    a.mov_dp_a(SPC_DSPDATA)
    a.jmp("ack_and_loop")

    driver_code = a.get_code()

    # Now build the DSP init table (appended after driver code, referenced by init loop).
    # The init loop reads from absolute addresses. We need to patch the addresses
    # in the init_dsp_loop to point to the init_table location.
    init_table = bytearray()
    dsp_init_regs = [
        (DSP_FLG,    0xE0),  # Soft reset, mute, echo write disable
        (DSP_DIR,    SAMPLE_DIR_ADDR >> 8),
        (DSP_MVOL_L, 0x70),  # Slightly below max to avoid clipping
        (DSP_MVOL_R, 0x70),
        (DSP_EVOL_L, 0x20),  # Echo level (reduced to prevent clipping)
        (DSP_EVOL_R, 0x20),
        (DSP_EFB,    0x40),  # Echo feedback (moderate, avoids buildup)
        (DSP_EDL,    0x04),  # Echo delay = 4 (8KB buffer at $6000-$7FFF)
        (DSP_ESA,    0x60),  # Echo buffer start
        (DSP_EON,    0x38),  # Echo on bass, lead, pad (channels 3,4,5)
        (DSP_NON,    0x00),
        (DSP_PMON,   0x00),
        # FIR filter - warm lowpass (sum = 127, must be <= 128)
        (DSP_FIR0,   0x0A),
        (DSP_FIR1,   0x1A),
        (DSP_FIR2,   0x22),
        (DSP_FIR3,   0x22),
        (DSP_FIR4,   0x0F),
        (DSP_FIR5,   0x05),
        (DSP_FIR6,   0x02),
        (DSP_FIR7,   0x01),
    ]
    # Add voice init registers (all 8 voices)
    for voice in range(8):
        base = voice * 0x10
        dsp_init_regs.extend([
            (base + DSP_VOL_L,   0x00),
            (base + DSP_VOL_R,   0x00),
            (base + DSP_PITCH_L, 0x00),
            (base + DSP_PITCH_H, 0x00),
            (base + DSP_SRCN,    0x00),
            (base + DSP_ADSR1,   0x8F),
            (base + DSP_ADSR2,   0xE0),
            (base + DSP_GAIN,    0x00),
        ])

    for reg, val in dsp_init_regs:
        init_table.append(reg)
        init_table.append(val)
    init_table.append(0xFF)  # End marker

    # The init table goes right after the driver code
    init_table_addr = 0x0200 + len(driver_code)

    # Patch the two MOV A, !addr+X instructions in the init loop
    # to point to init_table_addr.
    # Find the placeholder bytes (0x00, 0x00 after opcode 0xF5)
    patched = bytearray(driver_code)
    patch_count = 0
    for i in range(len(patched)):
        if patched[i] == 0xF5 and i + 2 < len(patched):
            if patched[i+1] == 0x00 and patched[i+2] == 0x00:
                patched[i+1] = init_table_addr & 0xFF
                patched[i+2] = (init_table_addr >> 8) & 0xFF
                patch_count += 1
                if patch_count >= 2:
                    break

    # Combine driver + init table
    full_driver = bytes(patched) + bytes(init_table)
    return full_driver


# =============================================================================
# BRR Sample Encoder
# =============================================================================

def encode_brr(samples, loop_start=None):
    """
    Encode PCM samples (16-bit signed) to BRR format.
    Returns bytes of BRR data.
    """
    # Pad to multiple of 16
    while len(samples) % 16 != 0:
        samples.append(0)

    num_blocks = len(samples) // 16
    brr_data = bytearray()

    prev1 = 0  # s(n-1)
    prev2 = 0  # s(n-2)

    for block_idx in range(num_blocks):
        block_samples = samples[block_idx * 16 : (block_idx + 1) * 16]
        is_end = (block_idx == num_blocks - 1)
        is_loop = is_end and (loop_start is not None)

        # For the loop target block, only use filter 0 to avoid
        # discontinuity when DSP loops back (filter state from end
        # of sample won't match start, causing clicks every loop cycle)
        is_loop_target = (loop_start is not None) and (block_idx == loop_start // 16)

        best_error = float('inf')
        best_encoded = None
        best_header = 0
        best_p1 = prev1
        best_p2 = prev2

        for filt in range(4):
            if is_loop_target and filt != 0:
                continue  # only filter 0 for loop target
            for shift in range(13):
                error, encoded, p1, p2 = try_encode_block(
                    block_samples, filt, shift, prev1, prev2
                )
                if error < best_error:
                    best_error = error
                    best_encoded = encoded
                    best_header = (shift << 4) | (filt << 2)
                    best_p1 = p1
                    best_p2 = p2

        header = best_header
        if is_end:
            header |= 0x01  # end flag
        if is_loop:
            header |= 0x02  # loop flag

        brr_data.append(header)
        brr_data.extend(best_encoded)
        prev1 = best_p1
        prev2 = best_p2

    return bytes(brr_data)


def try_encode_block(samples, filt, shift, prev1, prev2):
    """Try encoding a block with given filter and shift. Returns (error, data, new_prev1, new_prev2)."""
    encoded = bytearray(8)
    total_error = 0
    p1 = prev1
    p2 = prev2

    nibbles = []
    for i in range(16):
        target = samples[i]

        # Calculate filter prediction
        if filt == 0:
            prediction = 0
        elif filt == 1:
            prediction = p1 + ((-p1) >> 4)  # p1 * 15/16
        elif filt == 2:
            prediction = 2 * p1 + ((-(3 * p1)) >> 5) - p2 + ((p2) >> 4)
        else:  # filt == 3
            prediction = 2 * p1 + ((-(13 * p1)) >> 6) - p2 + ((3 * p2) >> 4)

        # Quantize
        residual = target - prediction
        if shift > 0:
            nibble = residual >> shift
        else:
            nibble = residual >> 1

        # Clamp to 4-bit signed
        nibble = max(-8, min(7, nibble))
        nibbles.append(nibble)

        # Decode to get actual output (matches real BRR hardware)
        if shift > 12:
            decoded_residual = 0
        else:
            decoded_residual = (nibble << shift) >> 1

        sample_out = prediction + decoded_residual
        sample_out = max(-32768, min(32767, sample_out))

        total_error += abs(target - sample_out)
        p2 = p1
        p1 = sample_out

    # Pack nibbles into bytes
    for i in range(8):
        hi = nibbles[i * 2] & 0x0F
        lo = nibbles[i * 2 + 1] & 0x0F
        encoded[i] = (hi << 4) | lo

    return total_error, encoded, p1, p2


# =============================================================================
# Sample Generation
# =============================================================================

def generate_samples():
    """Generate electronic music instrument samples as PCM, then encode to BRR."""
    sample_rate = 32000
    samples = {}

    import random

    # -- KICK DRUM --
    # Deep sine sweep 160Hz->35Hz with sub-bass punch
    kick_len = 640
    kick = []
    phase_acc = 0.0
    for i in range(kick_len):
        t = i / sample_rate
        freq = 35 + 125 * math.exp(-t * 25)
        phase_acc += 2 * math.pi * freq / sample_rate
        # Add sub-bass body
        body = math.sin(phase_acc) * 0.85
        sub = math.sin(phase_acc * 0.5) * 0.15
        amplitude = math.exp(-t * 10) * 32000
        kick.append(int((body + sub) * amplitude))
    samples['kick'] = (kick, None)

    # -- SNARE DRUM --
    # Tone (180Hz) + filtered noise, tight and punchy
    snare_len = 512
    snare = []
    random.seed(42)
    prev_noise = 0.0
    for i in range(snare_len):
        t = i / sample_rate
        tone = math.sin(2 * math.pi * 180 * t) * 0.35
        # Band-passed noise for crispness
        raw = random.random() * 2 - 1
        filt = raw * 0.7 + prev_noise * 0.3
        prev_noise = filt
        amplitude = math.exp(-t * 14) * 30000
        snare.append(int((tone + filt * 0.65) * amplitude))
    samples['snare'] = (snare, None)

    # -- HI-HAT --
    # Metallic noise, bright and short
    hihat_len = 320
    hihat = []
    random.seed(99)
    p1 = p2 = 0.0
    for i in range(hihat_len):
        t = i / sample_rate
        raw = random.random() * 2 - 1
        # Two-pole high-pass filter for metallic tone
        hp = raw - 2.0 * p1 + p2
        p2 = p1
        p1 = raw
        amplitude = math.exp(-t * 22) * 26000
        hihat.append(int(hp * 0.5 * amplitude))
    samples['hihat'] = (hihat, None)

    # -- BASS --
    # Rich saw with sub harmonics, warm analog feel
    bass_len = 32
    bass = []
    for i in range(bass_len):
        t = i / bass_len
        # Sawtooth fundamental
        val = 1.0 - 2.0 * t
        # Add warmth harmonics
        val += 0.4 * math.sin(2 * math.pi * 2 * t)
        val += 0.2 * math.sin(2 * math.pi * 3 * t)
        val += 0.1 * math.sin(2 * math.pi * 4 * t)
        bass.append(int(val * 22000))
    samples['bass'] = (bass, 0)

    # -- LEAD SYNTH --
    # Bright pulse wave with detuned character
    lead_len = 32
    lead = []
    for i in range(lead_len):
        t = i / lead_len
        # Pulse wave (odd harmonics) + slight even harmonic for brightness
        val = 0
        for h in range(1, 14, 2):
            val += math.sin(2 * math.pi * h * t) / h
        # Add a touch of detuned second oscillator
        val += 0.15 * math.sin(2 * math.pi * 1.01 * t)
        lead.append(int(val * 16000))
    samples['lead'] = (lead, 0)

    # -- PAD --
    # Soft, choir-like with multiple harmonics for warmth
    pad_len = 32
    pad = []
    for i in range(pad_len):
        t = i / pad_len
        # Triangle base
        if t < 0.25:
            tri = 4 * t
        elif t < 0.75:
            tri = 2 - 4 * t
        else:
            tri = -4 + 4 * t
        # Add soft even harmonics for warmth
        val = tri * 0.7
        val += 0.2 * math.sin(2 * math.pi * 2 * t)
        val += 0.1 * math.sin(2 * math.pi * 3 * t)
        pad.append(int(val * 18000))
    samples['pad'] = (pad, 0)

    return samples


def build_sample_data():
    """Build BRR samples, directory, and pack them for SPC upload."""
    samples = generate_samples()
    sample_order = ['kick', 'snare', 'hihat', 'bass', 'lead', 'pad']

    # Encode all samples to BRR
    brr_data = {}
    for name in sample_order:
        pcm, loop_start = samples[name]
        brr_data[name] = encode_brr(pcm, loop_start)

    # Build sample directory and concatenated sample data
    # Directory entries: start_lo, start_hi, loop_lo, loop_hi
    current_addr = SAMPLE_DATA_ADDR
    directory = bytearray()
    all_samples = bytearray()

    for name in sample_order:
        brr = brr_data[name]
        start_addr = current_addr
        _, loop_start = samples[name]

        if loop_start is not None:
            # Loop point in BRR: each BRR block = 9 bytes, represents 16 samples
            loop_block = loop_start // 16
            loop_addr = start_addr + loop_block * 9
        else:
            loop_addr = start_addr  # doesn't matter if no loop

        directory.extend([
            start_addr & 0xFF, (start_addr >> 8) & 0xFF,
            loop_addr & 0xFF, (loop_addr >> 8) & 0xFF,
        ])
        all_samples.extend(brr)
        current_addr += len(brr)

    # Pad directory to 64 bytes (for 16 entries, even though we only use 6)
    while len(directory) < 64:
        directory.extend([0x00, 0x00, 0x00, 0x00])

    return directory, all_samples


# =============================================================================
# ADSR Preset Table
# =============================================================================

def build_adsr_table():
    """
    Build ADSR preset table for SPC RAM.
    8 bytes per instrument: ADSR1, ADSR2, VOL_L, VOL_R, PITCH_L, PITCH_H, pad, pad
    """
    # ADSR1 = EDDDAAAA (E=enable, D=decay rate, A=attack rate)
    # ADSR2 = SSSRRRRR (S=sustain level, R=sustain/release rate)

    presets = []

    # 0: Kick - instant attack, punchy decay, strong center
    presets.append({
        'adsr1': 0xFF,   # E=1, D=7, A=15
        'adsr2': 0x14,   # SL=0, SR=20 (tight release)
        'vol_l': 0x7F,
        'vol_r': 0x7F,
        'pitch_l': 0x00,
        'pitch_h': 0x10,
    })

    # 1: Snare - instant attack, snappy decay
    presets.append({
        'adsr1': 0xFF,   # E=1, D=7, A=15
        'adsr2': 0x18,   # SL=0, SR=24
        'vol_l': 0x6C,
        'vol_r': 0x6C,
        'pitch_l': 0x00,
        'pitch_h': 0x10,
    })

    # 2: Hi-hat - instant attack, crisp and short
    presets.append({
        'adsr1': 0xFF,   # E=1, D=7, A=15
        'adsr2': 0x1C,   # SL=0, SR=28
        'vol_l': 0x40,
        'vol_r': 0x40,
        'pitch_l': 0x00,
        'pitch_h': 0x10,
    })

    # 3: Bass - instant attack, full sustain, soothing low end
    presets.append({
        'adsr1': 0x9F,   # E=1, D=1, A=15
        'adsr2': 0xE2,   # SL=7, SR=2 (very slow release)
        'vol_l': 0x7F,
        'vol_r': 0x7F,
        'pitch_l': 0x00,
        'pitch_h': 0x04,
    })

    # 4: Lead - fast attack, gentle decay to mid sustain, singing quality
    presets.append({
        'adsr1': 0xAF,   # E=1, D=2, A=15
        'adsr2': 0xA2,   # SL=5, SR=2 (gentle release)
        'vol_l': 0x58,
        'vol_r': 0x58,
        'pitch_l': 0x00,
        'pitch_h': 0x04,
    })

    # 5: Pad - soft attack, full sustain, atmospheric
    presets.append({
        'adsr1': 0x87,   # E=1, D=0, A=7 (gentle attack)
        'adsr2': 0xE1,   # SL=7, SR=1 (slow release)
        'vol_l': 0x48,
        'vol_r': 0x48,
        'pitch_l': 0x00,
        'pitch_h': 0x04,
    })

    # 6-7: Unused
    for _ in range(2):
        presets.append({
            'adsr1': 0x8F, 'adsr2': 0xE0,
            'vol_l': 0x00, 'vol_r': 0x00,
            'pitch_l': 0x00, 'pitch_h': 0x00,
        })

    # Pack into bytes (8 bytes per entry)
    data = bytearray()
    for p in presets:
        data.extend([
            p['adsr1'], p['adsr2'], p['vol_l'], p['vol_r'],
            p['pitch_l'], p['pitch_h'], 0x00, 0x00
        ])

    return bytes(data)


# =============================================================================
# Pitch Table
# =============================================================================

def build_pitch_table():
    """
    Build pitch lookup table for MIDI notes 36-83 (C2-B5).
    48 entries, 2 bytes each (little-endian 14-bit pitch value).

    For a 32-sample looping waveform at 32kHz:
      base_frequency = 32000 / 32 = 1000 Hz
      pitch_register = (target_freq / 1000) * 0x1000
    """
    table = bytearray()
    for midi_note in range(36, 84):  # C2 to B5
        freq = 440.0 * (2.0 ** ((midi_note - 69) / 12.0))
        pitch = int((freq / 1000.0) * 0x1000)
        pitch = min(pitch, 0x3FFF)  # 14-bit max
        table.extend([pitch & 0xFF, (pitch >> 8) & 0xFF])
    return bytes(table)


# =============================================================================
# Font / Tile Generation
# =============================================================================

# Minimal 8x8 pixel font (1bpp, 8 bytes per character)
# Characters: ASCII 32-126
FONT_8X8 = {
    32: [0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00],  # space
    33: [0x18,0x18,0x18,0x18,0x18,0x00,0x18,0x00],  # !
    34: [0x6C,0x6C,0x24,0x00,0x00,0x00,0x00,0x00],  # "
    35: [0x24,0x7E,0x24,0x24,0x7E,0x24,0x00,0x00],  # #
    36: [0x18,0x3E,0x60,0x3C,0x06,0x7C,0x18,0x00],  # $
    37: [0x62,0x64,0x08,0x10,0x26,0x46,0x00,0x00],  # %
    38: [0x38,0x44,0x38,0x3A,0x44,0x3A,0x00,0x00],  # &
    39: [0x18,0x18,0x08,0x00,0x00,0x00,0x00,0x00],  # '
    40: [0x0C,0x18,0x30,0x30,0x30,0x18,0x0C,0x00],  # (
    41: [0x30,0x18,0x0C,0x0C,0x0C,0x18,0x30,0x00],  # )
    42: [0x00,0x24,0x18,0x7E,0x18,0x24,0x00,0x00],  # *
    43: [0x00,0x18,0x18,0x7E,0x18,0x18,0x00,0x00],  # +
    44: [0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x08],  # ,
    45: [0x00,0x00,0x00,0x7E,0x00,0x00,0x00,0x00],  # -
    46: [0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x00],  # .
    47: [0x02,0x04,0x08,0x10,0x20,0x40,0x00,0x00],  # /
    48: [0x3C,0x46,0x4A,0x52,0x62,0x3C,0x00,0x00],  # 0
    49: [0x18,0x38,0x18,0x18,0x18,0x7E,0x00,0x00],  # 1
    50: [0x3C,0x42,0x02,0x1C,0x20,0x7E,0x00,0x00],  # 2
    51: [0x3C,0x42,0x0C,0x02,0x42,0x3C,0x00,0x00],  # 3
    52: [0x08,0x18,0x28,0x48,0x7E,0x08,0x00,0x00],  # 4
    53: [0x7E,0x40,0x7C,0x02,0x42,0x3C,0x00,0x00],  # 5
    54: [0x1C,0x20,0x7C,0x42,0x42,0x3C,0x00,0x00],  # 6
    55: [0x7E,0x02,0x04,0x08,0x10,0x10,0x00,0x00],  # 7
    56: [0x3C,0x42,0x3C,0x42,0x42,0x3C,0x00,0x00],  # 8
    57: [0x3C,0x42,0x42,0x3E,0x04,0x38,0x00,0x00],  # 9
    58: [0x00,0x18,0x18,0x00,0x18,0x18,0x00,0x00],  # :
    59: [0x00,0x18,0x18,0x00,0x18,0x18,0x08,0x00],  # ;
    60: [0x06,0x18,0x60,0x60,0x18,0x06,0x00,0x00],  # <
    61: [0x00,0x00,0x7E,0x00,0x7E,0x00,0x00,0x00],  # =
    62: [0x60,0x18,0x06,0x06,0x18,0x60,0x00,0x00],  # >
    63: [0x3C,0x42,0x04,0x08,0x00,0x08,0x00,0x00],  # ?
    64: [0x3C,0x42,0x5E,0x56,0x5E,0x40,0x3C,0x00],  # @
    65: [0x18,0x24,0x42,0x7E,0x42,0x42,0x00,0x00],  # A
    66: [0x7C,0x42,0x7C,0x42,0x42,0x7C,0x00,0x00],  # B
    67: [0x3C,0x42,0x40,0x40,0x42,0x3C,0x00,0x00],  # C
    68: [0x78,0x44,0x42,0x42,0x44,0x78,0x00,0x00],  # D
    69: [0x7E,0x40,0x7C,0x40,0x40,0x7E,0x00,0x00],  # E
    70: [0x7E,0x40,0x7C,0x40,0x40,0x40,0x00,0x00],  # F
    71: [0x3C,0x42,0x40,0x4E,0x42,0x3C,0x00,0x00],  # G
    72: [0x42,0x42,0x7E,0x42,0x42,0x42,0x00,0x00],  # H
    73: [0x7E,0x18,0x18,0x18,0x18,0x7E,0x00,0x00],  # I
    74: [0x06,0x02,0x02,0x42,0x42,0x3C,0x00,0x00],  # J
    75: [0x44,0x48,0x70,0x48,0x44,0x42,0x00,0x00],  # K
    76: [0x40,0x40,0x40,0x40,0x40,0x7E,0x00,0x00],  # L
    77: [0x42,0x66,0x5A,0x42,0x42,0x42,0x00,0x00],  # M
    78: [0x42,0x62,0x52,0x4A,0x46,0x42,0x00,0x00],  # N
    79: [0x3C,0x42,0x42,0x42,0x42,0x3C,0x00,0x00],  # O
    80: [0x7C,0x42,0x42,0x7C,0x40,0x40,0x00,0x00],  # P
    81: [0x3C,0x42,0x42,0x4A,0x44,0x3A,0x00,0x00],  # Q
    82: [0x7C,0x42,0x42,0x7C,0x44,0x42,0x00,0x00],  # R
    83: [0x3C,0x40,0x3C,0x02,0x42,0x3C,0x00,0x00],  # S
    84: [0x7E,0x18,0x18,0x18,0x18,0x18,0x00,0x00],  # T
    85: [0x42,0x42,0x42,0x42,0x42,0x3C,0x00,0x00],  # U
    86: [0x42,0x42,0x42,0x42,0x24,0x18,0x00,0x00],  # V
    87: [0x42,0x42,0x42,0x5A,0x66,0x42,0x00,0x00],  # W
    88: [0x42,0x24,0x18,0x18,0x24,0x42,0x00,0x00],  # X
    89: [0x42,0x42,0x24,0x18,0x18,0x18,0x00,0x00],  # Y
    90: [0x7E,0x04,0x08,0x10,0x20,0x7E,0x00,0x00],  # Z
    91: [0x3C,0x30,0x30,0x30,0x30,0x3C,0x00,0x00],  # [
    92: [0x40,0x20,0x10,0x08,0x04,0x02,0x00,0x00],  # backslash
    93: [0x3C,0x0C,0x0C,0x0C,0x0C,0x3C,0x00,0x00],  # ]
    94: [0x10,0x28,0x44,0x00,0x00,0x00,0x00,0x00],  # ^
    95: [0x00,0x00,0x00,0x00,0x00,0x00,0x7E,0x00],  # _
}


def build_tiles():
    """
    Build 4bpp SNES tiles from the font data.
    Tile 0 = empty (transparent)
    Tiles 1-63: ASCII 32-94 mapped
    Tile 64+: special UI tiles
    """
    tiles = bytearray()

    # Tile 0: completely empty
    tiles.extend([0x00] * 32)

    # ASCII tiles (32-94 = 63 characters)
    for ascii_code in range(32, 95):
        glyph = FONT_8X8.get(ascii_code, [0]*8)
        tile_data = convert_1bpp_to_4bpp(glyph)
        tiles.extend(tile_data)

    # Special tiles (starting at tile index 63)
    # Tile 63: Filled block (active step)
    filled = [0x7E, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7E]
    tiles.extend(convert_1bpp_to_4bpp(filled))

    # Tile 64: Half-filled block (cursor)
    cursor = [0x7E, 0xFF, 0xC3, 0xC3, 0xC3, 0xC3, 0xFF, 0x7E]
    tiles.extend(convert_1bpp_to_4bpp(cursor))

    # Tile 65: Dot (inactive step)
    dot = [0x00, 0x00, 0x00, 0x18, 0x18, 0x00, 0x00, 0x00]
    tiles.extend(convert_1bpp_to_4bpp(dot))

    # Tile 66: Playhead marker (downward arrow)
    playhead = [0x18, 0x18, 0x18, 0x7E, 0x3C, 0x18, 0x00, 0x00]
    tiles.extend(convert_1bpp_to_4bpp(playhead))

    # Tile 67: Horizontal line
    hline = [0x00, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00]
    tiles.extend(convert_1bpp_to_4bpp(hline))

    # Tile 68: Small filled square (for pattern display)
    small_fill = [0x00, 0x3C, 0x3C, 0x3C, 0x3C, 0x3C, 0x00, 0x00]
    tiles.extend(convert_1bpp_to_4bpp(small_fill))

    return bytes(tiles)


def convert_1bpp_to_4bpp(glyph_1bpp):
    """
    Convert 8-byte 1bpp glyph to 32-byte SNES 4bpp tile.
    Font pixels use color index 1 (palette entry 1).

    SNES 4bpp format:
      Bytes 0-15: bitplanes 0,1 interleaved by row
        row0_bp0, row0_bp1, row1_bp0, row1_bp1, ...
      Bytes 16-31: bitplanes 2,3 interleaved by row
        row0_bp2, row0_bp3, row1_bp2, row1_bp3, ...

    For color 1 (index 0001): only bitplane 0 has data.
    """
    tile = bytearray(32)
    for row in range(8):
        tile[row * 2] = glyph_1bpp[row]      # BP0
        tile[row * 2 + 1] = 0x00             # BP1
    # BP2 and BP3 are already zero
    return tile


# =============================================================================
# Palette Generation
# =============================================================================

def snes_color(r, g, b):
    """Convert 8-bit RGB to SNES 15-bit BGR format (little-endian, 2 bytes)."""
    r5 = min(31, r >> 3)
    g5 = min(31, g >> 3)
    b5 = min(31, b >> 3)
    val = (b5 << 10) | (g5 << 5) | r5
    return [val & 0xFF, (val >> 8) & 0xFF]


def build_palettes():
    """
    Build SNES color palettes.
    8 palettes, 16 colors each, 2 bytes per color = 256 bytes.
    """
    palette_data = bytearray()

    # Palette 0: Default UI text (cyan on dark background)
    pal0 = [
        snes_color(8, 8, 24),      # 0: dark blue-black (BG)
        snes_color(0, 220, 255),    # 1: bright cyan (text)
        snes_color(0, 120, 140),    # 2: dim cyan
        snes_color(255, 255, 255),  # 3: white
    ]
    pal0 += [snes_color(0,0,0)] * 12
    for c in pal0:
        palette_data.extend(c)

    # Palette 1: Title/header (hot pink)
    pal1 = [
        snes_color(8, 8, 24),
        snes_color(255, 40, 200),   # 1: hot pink
        snes_color(180, 20, 120),   # 2: dark pink
        snes_color(255, 200, 255),  # 3: light pink
    ]
    pal1 += [snes_color(0,0,0)] * 12
    for c in pal1:
        palette_data.extend(c)

    # Palette 2: Kick channel (orange/red)
    pal2 = [
        snes_color(8, 8, 24),
        snes_color(255, 100, 0),    # 1: orange
        snes_color(140, 50, 0),     # 2: dark orange
        snes_color(255, 200, 100),  # 3: light orange
    ]
    pal2 += [snes_color(0,0,0)] * 12
    for c in pal2:
        palette_data.extend(c)

    # Palette 3: Snare channel (yellow)
    pal3 = [
        snes_color(8, 8, 24),
        snes_color(255, 255, 0),    # 1: yellow
        snes_color(140, 140, 0),    # 2: dark yellow
        snes_color(255, 255, 180),  # 3: light yellow
    ]
    pal3 += [snes_color(0,0,0)] * 12
    for c in pal3:
        palette_data.extend(c)

    # Palette 4: Hi-hat channel (green)
    pal4 = [
        snes_color(8, 8, 24),
        snes_color(0, 255, 80),     # 1: green
        snes_color(0, 130, 40),     # 2: dark green
        snes_color(180, 255, 200),  # 3: light green
    ]
    pal4 += [snes_color(0,0,0)] * 12
    for c in pal4:
        palette_data.extend(c)

    # Palette 5: Bass channel (blue)
    pal5 = [
        snes_color(8, 8, 24),
        snes_color(60, 120, 255),   # 1: blue
        snes_color(30, 60, 140),    # 2: dark blue
        snes_color(180, 200, 255),  # 3: light blue
    ]
    pal5 += [snes_color(0,0,0)] * 12
    for c in pal5:
        palette_data.extend(c)

    # Palette 6: Lead channel (purple)
    pal6 = [
        snes_color(8, 8, 24),
        snes_color(200, 80, 255),   # 1: purple
        snes_color(100, 40, 140),   # 2: dark purple
        snes_color(230, 180, 255),  # 3: light purple
    ]
    pal6 += [snes_color(0,0,0)] * 12
    for c in pal6:
        palette_data.extend(c)

    # Palette 7: Pad channel / cursor highlight (white/bright)
    pal7 = [
        snes_color(8, 8, 24),
        snes_color(255, 255, 255),  # 1: white
        snes_color(140, 140, 140),  # 2: gray
        snes_color(255, 255, 200),  # 3: warm white
    ]
    pal7 += [snes_color(0,0,0)] * 12
    for c in pal7:
        palette_data.extend(c)

    return bytes(palette_data)


# =============================================================================
# SPC Upload Payload Builder
# =============================================================================

def build_spc_upload_blocks(driver_code, adsr_table, pitch_table, sample_dir, sample_data):
    """
    Build the SPC upload payload as a SINGLE contiguous block.
    This avoids the complexity of multi-block IPL protocol.
    Format: dest_addr(2), size(2), data(size bytes), exec_addr(2), 0x0000
    """
    base = 0x0200
    # Calculate end of all data
    end = SAMPLE_DATA_ADDR + len(sample_data)
    total_size = end - base

    # Build contiguous RAM image
    ram = bytearray(total_size)

    # Place driver code at offset 0 (addr $0200)
    ram[0:len(driver_code)] = driver_code

    # Place pitch table
    off = PITCH_TABLE_ADDR - base
    ram[off:off+len(pitch_table)] = pitch_table

    # Place ADSR table
    off = ADSR_TABLE_ADDR - base
    ram[off:off+len(adsr_table)] = adsr_table

    # Place sample directory
    off = SAMPLE_DIR_ADDR - base
    ram[off:off+len(sample_dir)] = sample_dir

    # Place sample data
    off = SAMPLE_DATA_ADDR - base
    ram[off:off+len(sample_data)] = sample_data

    payload = bytearray()
    # Single block: address, size, data
    payload.extend(struct.pack('<HH', base, total_size))
    payload.extend(ram)
    # Terminator: execute at $0200
    payload.extend(struct.pack('<HH', 0x0200, 0x0000))

    return bytes(payload)


# =============================================================================
# Main
# =============================================================================

def main():
    os.makedirs(DATA_DIR, exist_ok=True)

    print("Generating SPC700 driver...")
    driver_code = build_spc_driver()
    print(f"  Driver code: {len(driver_code)} bytes (at $0200-${0x0200+len(driver_code)-1:04X})")

    print("Generating ADSR presets...")
    adsr_table = build_adsr_table()
    print(f"  ADSR table: {len(adsr_table)} bytes")

    print("Generating pitch table...")
    pitch_table = build_pitch_table()
    print(f"  Pitch table: {len(pitch_table)} bytes ({len(pitch_table)//2} notes)")

    print("Generating BRR samples...")
    sample_dir, sample_data = build_sample_data()
    print(f"  Sample directory: {len(sample_dir)} bytes")
    print(f"  Sample data: {len(sample_data)} bytes")

    print("Building SPC upload payload...")
    spc_payload = build_spc_upload_blocks(
        driver_code, adsr_table, pitch_table, sample_dir, sample_data
    )
    print(f"  Total SPC payload: {len(spc_payload)} bytes")

    print("Generating tiles...")
    tiles = build_tiles()
    print(f"  Tile data: {len(tiles)} bytes ({len(tiles)//32} tiles)")

    print("Generating palettes...")
    palettes = build_palettes()
    print(f"  Palette data: {len(palettes)} bytes")

    # Write output files
    with open(os.path.join(DATA_DIR, "spc_payload.bin"), "wb") as f:
        f.write(spc_payload)

    with open(os.path.join(DATA_DIR, "tiles.bin"), "wb") as f:
        f.write(tiles)

    with open(os.path.join(DATA_DIR, "palettes.bin"), "wb") as f:
        f.write(palettes)

    with open(os.path.join(DATA_DIR, "pitchtable.bin"), "wb") as f:
        f.write(pitch_table)

    print(f"\nAll data written to {DATA_DIR}/")
    print("Files: spc_payload.bin, tiles.bin, palettes.bin, pitchtable.bin")


if __name__ == "__main__":
    main()
