#!/usr/bin/env python3
"""fp99model.py - the 99110A Macrostore ROM's single-precision floating point,
CR and MM, step for step as Claude reads docs/macrorom.txt (2026-12-17).

The reference for the 99115A's floating point under code 4: the user asked
for the ROM's results bit for bit, in hardware (decisions 88, 90).
sim/fp99rom.py --model checks this model against the ROM itself running on
the RTL; the hardware (rtl/fpu.v with rom set) follows the model.

step(op, op2, st, a0, a1, b0, b1, c0, c1) gives the nine words fp99rom.asm
saves: R0 R1 ST, the source buffer (2 words) and the destination buffer (4
words), with the operands in the buffers (B at *R6, C at *R7) and A in R0 R1.
Addresses in comments are the ROM's.
"""

M16 = 0xFFFF
M32 = 0xFFFFFFFF
LGT, AGT, EQ, C, OV = 0x8000, 0x4000, 0x2000, 0x1000, 0x0800


def sra32(v, n):
    v &= M32
    if v & 0x80000000:
        v -= 1 << 32
    return (v >> n) & M32


def sla32(v, n):
    return (v << n) & M32


def neg48(r0, r1, r2):                  # >0AE6: INV R0 INV R1 NEG R2, carries
    v = ((r0 << 32) | (r1 << 16) | r2)
    v = (-v) & 0xFFFFFFFFFFFF
    return (v >> 32) & M16, (v >> 16) & M16, v & M16


def neg32(hi, lo):
    v = (-((hi << 16) | lo)) & M32
    return v >> 16, v & M16


def div(a, hi, lo):
    """DIV a: (hi, lo) / a; None on overflow (a <= hi), registers unchanged."""
    if a <= hi:
        return None
    n = (hi << 16) | lo
    return n // a, n % a


class Exit(Exception):
    pass


class FP:
    def __init__(self, st):
        self.st = st & 0x07FF              # ANDI R15,>07FF (the handlers' first step)
        self.r0 = self.r1 = 0

    def store_exit(self, r0, r1):          # >09B4: status from R0 R1, store
        self.r0, self.r1 = r0 & M16, r1 & M16
        if self.r0 & 0x8000:
            self.st |= LGT
        elif self.r0 or self.r1:
            self.st |= LGT | AGT
        else:
            self.st |= EQ
        raise Exit

    def zero(self):                        # >09A6
        self.st |= EQ
        self.r0 = self.r1 = 0
        raise Exit

    def ovf(self, r0, r1):                 # >097C: C and OV, then >09B4
        self.st |= C | OV
        self.store_exit(r0, r1)

    def unf(self, r0, r1):                 # >09B0: OV, then >09B4
        self.st |= OV
        self.store_exit(r0, r1)


def addsub(f, a0, a1, b0, b1, sub, cr=False):
    """AR >081E, SR >0814, CR from >0830. Returns the 32-bit sum for CR."""
    r4 = b0
    if not cr:
        if r4 == 0:
            f.store_exit(a0, a1)            # >08F2: the FPA as it is
        if sub:
            r4 = (r4 + 0x8000) & M16
        if a0 == 0:
            f.store_exit(r4, b1)            # >0822: the operand as it is
    elif sub:
        r4 = (r4 + 0x8000) & M16
    r5 = b1
    r2 = 0
    r3, r7 = a0, r4
    r0, r4 = a0 & 0xFF, r4 & 0xFF
    r1 = a1
    if r3 & 0x8000:
        r0, r1, r2 = neg48(r0, r1, r2)
    r3 = (r3 >> 8) & 0x7F
    if r7 & 0x8000:
        r4, r5 = neg32(r4, r5)
    r7 = (r7 >> 8) & 0x7F
    d = r7 - r3
    if d != 0:
        if d >= 6:
            r3 = r7
            r0 = r1 = 0
        elif -d >= 6:
            r7 = r3
            r4 = r5 = 0
        else:
            while r3 != r7:
                if r3 > r7:                 # >0866: the operand right a digit
                    r2 = (r5 << 12) & M16
                    v = sra32((r4 << 16) | r5, 4)
                    r4, r5 = v >> 16, v & M16
                    r7 += 1
                else:                       # >0AD4: the FPA right a digit
                    r2 = (r1 << 12) & M16
                    v = sra32((r0 << 16) | r1, 4)
                    r0, r1 = v >> 16, v & M16
                    r3 += 1
    s = (((r0 << 16) | r1) + ((r4 << 16) | r5))
    carry = s >> 32
    s &= M32
    if cr:
        return s
    r0, r1 = s >> 16, s & M16
    if s == 0:
        f.zero()                            # >08A0 to >09A6
    if s & 0x80000000:                      # not A>: negative
        r0, r1, r2 = neg48(r0, r1, r2)
        r3 |= 0x80
    del carry
    return normalize(f, r0, r1, r2, r3, carry_digit=True)


def right_digit(f, r0, r1, r2, r3):         # >0AD4
    r2 = (r1 << 12) & M16
    v = sra32((r0 << 16) | r1, 4)
    r0, r1 = v >> 16, v & M16
    r3 = (r3 + 1) & M16
    if r3 & 0x7F == 0:
        f.ovf(r0, r1)                       # >0A22: >097C, R1 kept
    return r0, r1, r2, r3


def normalize(f, r0, r1, r2, r3, carry_digit):
    if carry_digit and (r0 & 0xFF00):       # >08AC
        r0, r1, r2, r3 = right_digit(f, r0, r1, r2, r3)
    while True:                             # >08B4
        if (r0 if r0 < 0x8000 else r0 - 0x10000) > 0x000F:
            break
        if r3 & 0x7F == 0:
            f.unf(r0, r1)                   # >09B0
        r3 = (r3 - 1) & M16
        v = sla32((r0 << 16) | r1, 4)
        r0, r1 = v >> 16, v & M16
        r2 >>= 12
        r1 = (r1 + r2) & M16
    r0 = ((r3 & 0xFF) << 8) | (r0 & 0xFF)   # >08CC
    f.store_exit(r0, r1)


def muldiv_setup(f, a0, a1, b0, b1, mul):  # >0A4C
    if a0 == 0:
        f.zero()
    r5 = b1
    r6, r7 = a0, b0
    r0, r4 = a0 & 0xFF, b0 & 0xFF
    r8 = r7 ^ r6
    r6 = (r6 >> 8) & 0x7F
    r7 = (r7 >> 8) & 0x7F
    r6 = (r6 + r7 - 64) if mul else (r6 - r7 + 64)
    if r6 > 127:
        f.ovf(r0, a1)                       # >0A22: >097C, R1 kept
    if r6 < 0:
        f.unf(r0, a1)                       # >09B0
    if r8 & 0x8000:
        r6 += 0x80
    return r0, a1, r4, r5, r6


def mr(f, a0, a1, b0, b1):                  # >08F4
    if b0 == 0:
        f.zero()
    r0, r1, r4, r5, r6 = muldiv_setup(f, a0, a1, b0, b1, True)
    p = ((r0 << 16) | r1) * ((r4 << 16) | r5)
    r0 = (p >> 40) & 0xFF
    r1 = (p >> 24) & M16
    r2 = (p >> 8) & M16                     # SWPB R2: the guard digit on top
    r2 = ((p >> 16) & 0xFF) << 8 | ((p >> 24) & 0xFF)
    normalize(f, r0, r1, r2, r6, carry_digit=False)


def dr(f, a0, a1, b0, b1):                  # >0946
    if b0 == 0:
        f.ovf(a0, a1)                       # >097C: the FPA as it is
    r0, r1, r4, r5, r6 = muldiv_setup(f, a0, a1, b0, b1, False)
    if (r0, r1) >= (r4, r5):                # >0952
        r6 += 1
        if r6 & 0x7F == 0:
            f.ovf(r0, r1)                   # >097C
    v = sla32((r0 << 16) | r1, 4)
    r0, r1 = v >> 16, v & M16
    v = sla32((r4 << 16) | r5, 8)
    r4, r5 = v >> 16, v & M16
    q = div(r4, r0, r1)
    if q:
        r0, r1 = q
    r2 = 0
    q = div(r4, r1, r2)
    if q:
        r1, r2 = q
    r9 = r5 >> 4
    r10 = 0
    q = div(r4, r9, r10)
    if q is None:
        f.ovf(r0, r1)                       # >097C
    r9, r10 = q
    p = r0 * r9                             # MPY R0,R9: R9 R10
    r9, r10 = p >> 16, p & M16
    v = sla32(r9, 4)                        # SLAM R8 (R8 = 0) by 4
    r8, r9 = v >> 16, v & M16
    r9 = (r9 + (r10 >> 12)) & M16
    v = (((r0 << 16) | r1) - ((r8 << 16) | r9)) & M32
    if v >> 28:                             # R0's top digit
        v = sra32(v, 4)
    v = sra32(v, 4)
    r0, r1 = v >> 16, v & M16
    r0 = ((r6 & 0xFF) << 8) | (r0 & 0xFF)
    f.store_exit(r0, r1)


def fix(f, a0, a1, ext):                    # CRI >09CE, CRE >09D2
    r2 = 0
    r7 = a0
    if a0 == 0:
        f.zero()
    r6 = (a0 >> 8) & 0x7F
    r0, r1 = a0 & 0xFF, a1
    r6 -= 65
    if r6 < 0:
        f.store_exit(0, 0)                  # >0A44
    n = 9 - r6
    v = (r0 << 32) | (r1 << 16) | r2
    while True:
        n -= 1
        if n < 0:
            break
        v >>= 4                             # the three-word shift, logical
    r0, r1, r2 = (v >> 32) & M16, (v >> 16) & M16, v & M16
    r4 = r0
    if not ext:                             # >0A0A
        x = r2 if r7 < 0x8000 else (-r2) & M16
        if r2 != 0x8000 and r2 & 0x8000:
            f.ovf(x, r1)                    # >097C
        if (r4 | r1) == 0:
            f.store_exit(x, r2)             # >0A48: R1 = R2
        f.ovf(x, 0)                         # >0A20: CLR R1
    # >0A24
    x0, x2 = r1, r2
    if r7 & 0x8000:
        x0, x2 = neg32(x0, x2)
    if r1 != 0x8000 and r1 & 0x8000:
        f.ovf(x0, x2)                       # >0A40: R1 = R2, >0A22
    if r4 == 0:
        f.store_exit(x0, x2)                # >0A48
    f.ovf(x0, x2)


def flt(f, r0, r1):                         # CER >0A86 (CIR >0A80 first)
    f.st |= C
    if (r0 | r1) == 0:
        f.zero()
    r7 = r0 & 0x8000
    if r7:
        r0, r1 = neg32(r0, r1)
    r6 = 0x48
    if r0 == 0:
        r0, r1 = r1, 0
        r6 -= 4
    if r0 & 0xFF00 == 0:
        v = sla32((r0 << 16) | r1, 8)
        r0, r1 = v >> 16, v & M16
        r6 -= 2
    if r0 & 0xF000 == 0:
        v = sla32((r0 << 16) | r1, 4)
        r0, r1 = v >> 16, v & M16
        r6 -= 1
    v = sra32((r0 << 16) | r1, 8)
    r0, r1 = v >> 16, v & M16
    r0 = ((r6 & 0xFF) << 8) | (r0 & 0xFF) | r7
    f.store_exit(r0, r1)


NAMES = {0x0C40: "AR", 0x0C80: "CIR", 0x0CC0: "SR", 0x0D00: "MR", 0x0D40: "DR",
         0x0D80: "LR", 0x0DC0: "STR", 0x0C00: "CRI", 0x0C02: "NEGR", 0x0C04: "CRE",
         0x0C06: "CER", 0x0301: "CR", 0x0302: "MM"}


def step(op, op2, st, a0, a1, b0, b1, c0, c1):
    name = NAMES.get(op) or NAMES[op & 0xFFC0]
    src = [b0, b1]
    dst = [c0, c1, 0, 0]
    f = FP(st)
    f.r0, f.r1 = a0, a1
    if name == "CR":                        # source *R6 minus destination *R7
        s = addsub(f, b0, b1, c0, c1, True, cr=True)
        if s == 0:
            f.st |= EQ
        elif s & 0x80000000:
            f.st |= LGT
        else:
            f.st |= LGT | AGT
        return [a0, a1, f.st] + src + dst
    if name == "MM":
        p = ((b0 << 16) | b1) * ((c0 << 16) | c1)
        dst = [(p >> 48) & M16, (p >> 32) & M16, (p >> 16) & M16, p & M16]
        if p == 0:
            f.st |= EQ
        return [a0, a1, f.st] + src + dst
    try:
        if name == "AR":
            addsub(f, a0, a1, b0, b1, False)
        elif name == "SR":
            addsub(f, a0, a1, b0, b1, True)
        elif name == "MR":
            mr(f, a0, a1, b0, b1)
        elif name == "DR":
            dr(f, a0, a1, b0, b1)
        elif name == "LR":
            f.st |= st & (C | OV)
            f.store_exit(b0, b1)
        elif name == "STR":
            f.st |= st & (C | OV)
            src = [a0, a1]
            f.store_exit(a0, a1)
        elif name == "NEGR":
            f.st |= st & (C | OV)
            if a0 == 0:
                f.zero()
            f.store_exit((a0 + 0x8000) & M16, a1)
        elif name == "CRI":
            fix(f, a0, a1, False)
        elif name == "CRE":
            fix(f, a0, a1, True)
        elif name == "CER":
            flt(f, a0, a1)
        elif name == "CIR":
            flt(f, 0xFFFF if b0 & 0x8000 else 0, b0)
    except Exit:
        pass
    return [f.r0, f.r1, f.st] + src + dst
