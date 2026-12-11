#!/usr/bin/env python3
"""Convert a TI 990 absolute object file (asm990 output) to a raw ROM image.

Usage: obj2rom.py file.obj file.rom [base] [size]
  base defaults to 0xFC00, size to 1024 bytes. Unwritten bytes are 0.

Handles the absolute tags used for ROM code:
  0 IDT (len + 8-char name)   9 absolute load address
  B absolute data word        7 / 8 checksum   F end of record
  ':' end of file. Relocatable tags (A, C, ...) are rejected.
"""
import sys

def main():
    src, dst = sys.argv[1], sys.argv[2]
    base = int(sys.argv[3], 0) if len(sys.argv) > 3 else 0xFC00
    size = int(sys.argv[4], 0) if len(sys.argv) > 4 else 1024
    rom = bytearray(size)
    addr = None
    for line in open(src, encoding="ascii", errors="replace"):
        line = line.rstrip("\r\n")
        if line.startswith(":"):
            break
        i = 0
        while i < len(line):
            tag = line[i]
            if tag == "F" or tag == " ":
                break                       # end of record / sequence field
            if tag == "0":
                i += 1 + 4 + 8              # program length + IDT name
            elif tag == "9":
                addr = int(line[i + 1:i + 5], 16); i += 5
            elif tag == "B":
                if addr is None:
                    sys.exit("data before load address")
                val = int(line[i + 1:i + 5], 16); i += 5
                off = addr - base
                if not 0 <= off < size - 1:
                    sys.exit("address >%04X outside ROM" % addr)
                rom[off] = val >> 8
                rom[off + 1] = val & 0xFF
                addr += 2
            elif tag in "78":
                i += 5                      # checksum (not verified)
            else:
                sys.exit("unsupported object tag %r in: %s" % (tag, line))
    open(dst, "wb").write(rom)

if __name__ == "__main__":
    main()
