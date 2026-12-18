#!/usr/bin/env python3
"""Convert an RV32I ELF into 32-bit word-per-line hex files for rv32i_core
and verify the disassembly contains zero C/M/unsupported instructions.

Usage:
  python elf2hex.py <input.elf> <out.imem.hex> <out.dmem.hex> [--dis <prog.dis>] [--allow-illegal-trap]
"""

import argparse
import re
import struct
import sys

IMEM_BASE = 0x80000000
IMEM_SIZE = 64 * 1024  # 64 KB (16384 words)
DMEM_BASE = 0x80010000
DMEM_SIZE = 64 * 1024  # 64 KB (16384 words)

ALLOWED_CSRS = {
    "mstatus", "misa", "mie", "mtvec",
    "mscratch", "mepc", "mcause", "mtval", "mip",
}
FORBIDDEN_M_MNEMONICS = {
    "mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"
}
# Matches objdump instruction lines like: "   0:\t00020137          \tlui\tsp,0x20"
INST_LINE_RE = re.compile(
    r"^\s*([0-9a-fA-F]+):\s+([0-9a-fA-F]+)\s+(\S+)(?:\s+(.*))?$"
)


def elf_to_hex(elf_path: str, imem_hex_path: str, dmem_hex_path: str) -> None:
    with open(elf_path, "rb") as f:
        data = f.read()

    if data[:4] != b"\x7fELF":
        raise ValueError(f"{elf_path}: not an ELF file")
    ei_class, ei_data = data[4], data[5]
    if ei_class != 1 or ei_data != 1:
        raise ValueError(f"{elf_path}: expected ELF32 little-endian")

    e_phoff, = struct.unpack_from("<I", data, 28)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 42)

    imem = bytearray(IMEM_SIZE)
    dmem = bytearray(DMEM_SIZE)

    for idx in range(e_phnum):
        off = e_phoff + idx * e_phentsize
        p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, p_align = (
            struct.unpack_from("<IIIIIIII", data, off)
        )
        if p_type != 1 or p_filesz == 0:  # PT_LOAD only
            continue
        payload = data[p_offset : p_offset + p_filesz]
        end_addr = p_paddr + p_filesz
        if IMEM_BASE <= p_paddr and end_addr <= IMEM_BASE + IMEM_SIZE:
            rel = p_paddr - IMEM_BASE
            imem[rel : rel + p_filesz] = payload
        elif DMEM_BASE <= p_paddr and end_addr <= DMEM_BASE + DMEM_SIZE:
            rel = p_paddr - DMEM_BASE
            dmem[rel : rel + p_filesz] = payload
        else:
            raise ValueError(
                f"{elf_path}: PT_LOAD segment [{p_paddr:#x}..{end_addr:#x}) out of IMEM/DMEM bounds"
            )

    def write_words(buf: bytearray, out_path: str) -> None:
        words = struct.unpack(f"<{len(buf) // 4}I", buf)
        with open(out_path, "w", encoding="ascii", newline="\n") as out:
            for w in words:
                out.write(f"{w:08x}\n")

    write_words(imem, imem_hex_path)
    write_words(dmem, dmem_hex_path)


def check_disassembly(dis_path: str, allow_illegal_trap: bool) -> None:
    errors = []
    inst_count = 0
    with open(dis_path, "r", encoding="utf-8", errors="replace") as f:
        for lineno, line in enumerate(f, 1):
            m = INST_LINE_RE.match(line)
            if not m:
                continue
            addr_hex, raw_hex, mnemonic, operands = m.groups()
            mnemonic_l = mnemonic.lower()
            operands_l = (operands or "").lower()
            inst_count += 1

            is_intentional_illegal_word = allow_illegal_trap and (
                (raw_hex.lower(), mnemonic_l) in {("0000", "unimp"), ("ffff", "0xffff")}
            )

            # 1. Strictly 32-bit instructions (zero 16-bit compressed instructions)
            if len(raw_hex) != 8 and not is_intentional_illegal_word:
                errors.append(
                    f"line {lineno} (0x{addr_hex}): non-32-bit instruction '{raw_hex} {mnemonic}'"
                )

            # 2. Zero M-extension instructions
            if mnemonic_l in FORBIDDEN_M_MNEMONICS:
                errors.append(
                    f"line {lineno} (0x{addr_hex}): forbidden M-ext '{mnemonic} {operands_l}'"
                )

            # 3. Zero c.* compressed mnemonics
            if mnemonic_l.startswith("c."):
                errors.append(
                    f"line {lineno} (0x{addr_hex}): compressed mnemonic '{mnemonic}'"
                )

            # 4. Zero ebreak / unimp unless intentional trap test
            if not allow_illegal_trap and mnemonic_l in {"ebreak", "unimp", ".word"}:
                errors.append(
                    f"line {lineno} (0x{addr_hex}): unexpected '{mnemonic} {operands_l}'"
                )

            # 5. CSR instructions must target only supported 6 CSRs
            if mnemonic_l.startswith("csr"):
                # Extract CSR token (e.g. "csrw mtvec,t0" or "csrrs a0,mstatus,zero")
                tokens = [t.strip() for t in re.split(r"[,\s]+", operands_l) if t.strip()]
                # CSR is either token[0] (csrw/csrs/csrc/csrwi/csrsi/csrci) or token[1] (csrr/csrrw/...)
                if mnemonic_l in {"csrw", "csrs", "csrc", "csrwi", "csrsi", "csrci"}:
                    csr_tok = tokens[0] if tokens else ""
                else:
                    csr_tok = tokens[1] if len(tokens) > 1 else ""
                if csr_tok not in ALLOWED_CSRS and not allow_illegal_trap:
                    errors.append(
                        f"line {lineno} (0x{addr_hex}): unsupported CSR '{csr_tok}' in '{mnemonic} {operands_l}'"
                    )

    if inst_count == 0:
        raise ValueError(f"{dis_path}: no instructions found in disassembly")
    if errors:
        msg = "\n".join(errors[:20])
        raise ValueError(f"{dis_path}: ISA compliance check failed ({len(errors)} issues):\n{msg}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("elf")
    ap.add_argument("imem_hex")
    ap.add_argument("dmem_hex")
    ap.add_argument("--dis", default=None)
    ap.add_argument("--allow-illegal-trap", action="store_true")
    args = ap.parse_args()

    elf_to_hex(args.elf, args.imem_hex, args.dmem_hex)
    if args.dis:
        check_disassembly(args.dis, args.allow_illegal_trap)
    return 0


if __name__ == "__main__":
    sys.exit(main())
