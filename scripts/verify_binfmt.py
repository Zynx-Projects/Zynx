#!/usr/bin/env python3
"""Strict zero-dependency binary format verifier for Zynx outputs.

Validates:
  - ELF64 (ET_EXEC, ET_DYN, ET_REL) on x86-64
  - PE32+ (.exe, .dll) and COFF (.obj) on x86-64
  - Mach-O 64-bit (MH_EXECUTE, MH_DYLIB, MH_OBJECT) on ARM64
  - Static archives (!<arch>\\n .a / .lib), recursively validating members
  - Zynx packages (ZPX1 .zp) and embedded/standalone ZXA1 archives, verifying
    SHA-256 digests, path safety, regular file modes, CHECKSUMS, and objects

Exits 0 only if every supplied file passes every structural, security, and
integrity check with zero errors and zero warnings.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import struct
import sys
from typing import List, Optional, Tuple


class VerifyError(Exception):
    pass


def is_pow2(n: int) -> bool:
    return n > 0 and (n & (n - 1)) == 0


def align_up(v: int, a: int) -> int:
    if a <= 1:
        return v
    return (v + a - 1) & ~(a - 1)


def read_cstr(data: bytes, start: int, end: int, label: str) -> str:
    if start < 0 or start >= end or end > len(data):
        raise VerifyError(f"{label}: string offset {start:#x} out of bounds [{0:#x}, {end:#x})")
    nul = data.find(b"\x00", start, end)
    if nul < 0:
        raise VerifyError(f"{label}: unterminated C-string at {start:#x}")
    raw = data[start:nul]
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        raise VerifyError(f"{label}: invalid UTF-8 string at {start:#x}")


def check_no_overlap(ranges: List[Tuple[int, int, str]], label: str) -> None:
    filtered = [(s, e, n) for (s, e, n) in ranges if e > s]
    filtered.sort(key=lambda x: (x[0], x[1]))
    for i in range(1, len(filtered)):
        ps, pe, pn = filtered[i - 1]
        cs, ce, cn = filtered[i]
        if cs < pe:
            raise VerifyError(
                f"{label}: overlapping ranges {pn} [{ps:#x}, {pe:#x}) and {cn} [{cs:#x}, {ce:#x})"
            )


# =========================================================================
# ELF64 verifier (x86-64 ET_EXEC, ET_DYN, ET_REL)
# =========================================================================

ELF_PT_LOAD = 1
ELF_PT_DYNAMIC = 2
ELF_PT_GNU_STACK = 0x6474E551
ELF_PF_X = 1
ELF_PF_W = 2
ELF_PF_R = 4

ELF_SHT_SYMTAB = 2
ELF_SHT_STRTAB = 3
ELF_SHT_RELA = 4
ELF_SHT_NOBITS = 8
ELF_SHT_DYNSYM = 11

ELF_VALID_X64_RELOCS = {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
    19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34,
    35, 36, 37, 38, 41, 42,
}
ELF_VALID_ARM64_RELOCS = {
    0, 257, 258, 259, 260, 261, 275, 277, 278, 279, 282, 283, 284, 285, 286, 311, 312,
}


def verify_elf64(data: bytes, path: str, allow_no_gnu_stack: bool = False) -> None:
    n = len(data)
    if n < 64:
        raise VerifyError(f"ELF: truncated header ({n} bytes)")
    if data[:4] != b"\x7fELF":
        raise VerifyError("ELF: bad magic")
    ei_class, ei_data, ei_version = data[4], data[5], data[6]
    if ei_class != 2 or ei_data != 1 or ei_version != 1:
        raise VerifyError(f"ELF: expected ELF64 LSB v1, got class={ei_class} data={ei_data} ver={ei_version}")

    e_type, e_machine, e_version = struct.unpack_from("<HHI", data, 16)
    e_entry, e_phoff, e_shoff = struct.unpack_from("<QQQ", data, 24)
    e_flags, e_ehsize, e_phentsize, e_phnum, e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<IHHHHHH", data, 48)
    if e_machine not in (62, 183):
        raise VerifyError(f"ELF: expected EM_X86_64 (62) or EM_AARCH64 (183), got {e_machine}")
    if e_version != 1:
        raise VerifyError(f"ELF: bad e_version {e_version}")
    if e_ehsize != 64:
        raise VerifyError(f"ELF: expected e_ehsize=64, got {e_ehsize}")
    if e_type not in (1, 2, 3):
        raise VerifyError(f"ELF: unsupported e_type {e_type}")

    loads: List[Tuple[int, int, int, int, int]] = []  # (off, vaddr, filesz, memsz, flags)
    dynamic_ph = None
    has_gnu_stack = False

    if e_phnum > 0:
        if e_phentsize != 56:
            raise VerifyError(f"ELF: expected e_phentsize=56, got {e_phentsize}")
        if e_phoff + e_phnum * 56 > n:
            raise VerifyError("ELF: program header table exceeds file size")
        va_ranges = []
        file_ranges = []
        for i in range(e_phnum):
            p_type, p_flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_align = struct.unpack_from(
                "<IIQQQQQQ", data, e_phoff + i * 56
            )
            if p_type == ELF_PT_LOAD:
                if p_filesz > p_memsz:
                    raise VerifyError(f"ELF: PT_LOAD[{i}] filesz ({p_filesz:#x}) > memsz ({p_memsz:#x})")
                if p_offset + p_filesz > n:
                    raise VerifyError(f"ELF: PT_LOAD[{i}] exceeds file size")
                if p_align > 0:
                    if not is_pow2(p_align):
                        raise VerifyError(f"ELF: PT_LOAD[{i}] non-power-of-two align {p_align:#x}")
                    if (p_offset - p_vaddr) % p_align != 0:
                        raise VerifyError(
                            f"ELF: PT_LOAD[{i}] offset {p_offset:#x} not congruent to vaddr {p_vaddr:#x} mod {p_align:#x}"
                        )
                if (p_flags & ELF_PF_W) and (p_flags & ELF_PF_X):
                    raise VerifyError(f"ELF: PT_LOAD[{i}] violates W^X (flags={p_flags:#x})")
                loads.append((p_offset, p_vaddr, p_filesz, p_memsz, p_flags))
                va_ranges.append((p_vaddr, p_vaddr + p_memsz, f"PT_LOAD[{i}]"))
                file_ranges.append((p_offset, p_offset + p_filesz, f"PT_LOAD[{i}]"))
            elif p_type == ELF_PT_DYNAMIC:
                if p_offset + p_filesz > n:
                    raise VerifyError(f"ELF: PT_DYNAMIC[{i}] exceeds file size")
                dynamic_ph = (p_offset, p_vaddr, p_filesz, p_memsz)
            elif p_type == ELF_PT_GNU_STACK:
                has_gnu_stack = True
                if p_flags & ELF_PF_X:
                    raise VerifyError(f"ELF: PT_GNU_STACK must not be executable (flags={p_flags:#x})")
        check_no_overlap(va_ranges, "ELF PT_LOAD vaddr")
        check_no_overlap(file_ranges, "ELF PT_LOAD file")

    def vaddr_to_off(va: int, sz: int = 1) -> Optional[int]:
        for off, v, fsz, msz, _ in loads:
            if va >= v and va + sz <= v + fsz:
                return off + (va - v)
        return None

    if e_type in (2, 3):
        if not loads:
            raise VerifyError("ELF: executable/shared object has no PT_LOAD segments")
        if not has_gnu_stack and not allow_no_gnu_stack:
            raise VerifyError("ELF: missing PT_GNU_STACK segment (non-executable stack required)")

    if e_type == 2:
        ok_entry = any(
            (flags & ELF_PF_X) and v <= e_entry < v + fsz
            for _, v, fsz, _, flags in loads
        )
        if not ok_entry:
            raise VerifyError(f"ELF: e_entry {e_entry:#x} is not inside any executable PT_LOAD segment")

    if e_type == 3:
        if dynamic_ph is None:
            raise VerifyError("ELF ET_DYN: missing PT_DYNAMIC segment")
        doff, dva, dfsz, _ = dynamic_ph
        if dfsz % 16 != 0:
            raise VerifyError(f"ELF ET_DYN: PT_DYNAMIC size {dfsz} not a multiple of 16")
        if vaddr_to_off(dva, dfsz) != doff:
            raise VerifyError("ELF ET_DYN: PT_DYNAMIC not covered by PT_LOAD with matching offset")
        dyn_entries = {}
        saw_null = False
        for pos in range(doff, doff + dfsz, 16):
            tag, val = struct.unpack_from("<qQ", data, pos)
            if tag == 0:
                saw_null = True
                break
            dyn_entries[tag] = val
        if not saw_null:
            raise VerifyError("ELF ET_DYN: .dynamic missing DT_NULL terminator")
        for req in (5, 6, 10, 11):  # STRTAB, SYMTAB, STRSZ, SYMENT
            if req not in dyn_entries:
                raise VerifyError(f"ELF ET_DYN: missing required dynamic tag {req}")
        if dyn_entries[11] != 24:
            raise VerifyError(f"ELF ET_DYN: DT_SYMENT expected 24, got {dyn_entries[11]}")
        strtab_va = dyn_entries[5]
        strsz = dyn_entries[10]
        strtab_off = vaddr_to_off(strtab_va, strsz)
        if strtab_off is None:
            raise VerifyError("ELF ET_DYN: DT_STRTAB/DT_STRSZ not within PT_LOAD")
        if 14 in dyn_entries:
            read_cstr(data, strtab_off + dyn_entries[14], strtab_off + strsz, "ELF DT_SONAME")
        symtab_va = dyn_entries[6]
        nsyms = None
        if 4 in dyn_entries:  # DT_HASH (SysV)
            hash_off = vaddr_to_off(dyn_entries[4], 8)
            if hash_off is None:
                raise VerifyError("ELF ET_DYN: DT_HASH not within PT_LOAD")
            nbuckets, nchain = struct.unpack_from("<II", data, hash_off)
            if nbuckets == 0 or nchain == 0:
                raise VerifyError(f"ELF ET_DYN: invalid DT_HASH counts ({nbuckets}, {nchain})")
            hash_full_sz = (2 + nbuckets + nchain) * 4
            if vaddr_to_off(dyn_entries[4], hash_full_sz) is None:
                raise VerifyError("ELF ET_DYN: DT_HASH table extends beyond PT_LOAD")
            buckets = struct.unpack_from(f"<{nbuckets}I", data, hash_off + 8)
            chains = struct.unpack_from(f"<{nchain}I", data, hash_off + 8 + nbuckets * 4)
            for b in buckets:
                if b >= nchain:
                    raise VerifyError(f"ELF ET_DYN: DT_HASH bucket index {b} >= nchain {nchain}")
            for c in chains:
                if c >= nchain:
                    raise VerifyError(f"ELF ET_DYN: DT_HASH chain index {c} >= nchain {nchain}")
            nsyms = nchain
        if nsyms is not None:
            symtab_off = vaddr_to_off(symtab_va, nsyms * 24)
            if symtab_off is None:
                raise VerifyError("ELF ET_DYN: DT_SYMTAB extends beyond PT_LOAD")
            for i in range(nsyms):
                st_name, st_info, st_other, st_shndx, st_val, st_sz = struct.unpack_from(
                    "<IBBHQQ", data, symtab_off + i * 24
                )
                if st_name >= strsz:
                    raise VerifyError(f"ELF ET_DYN: dynsym[{i}] st_name {st_name} >= DT_STRSZ {strsz}")
                if i > 0:
                    nm = read_cstr(data, strtab_off + st_name, strtab_off + strsz, f"ELF dynsym[{i}]")
                    if st_shndx != 0 and vaddr_to_off(st_val, 1) is None:
                        raise VerifyError(f"ELF ET_DYN: dynsym[{i}] '{nm}' value {st_val:#x} not mapped")

    # Section headers
    if e_shnum > 0:
        if e_shentsize != 64:
            raise VerifyError(f"ELF: expected e_shentsize=64, got {e_shentsize}")
        if e_shoff + e_shnum * 64 > n:
            raise VerifyError("ELF: section header table exceeds file size")
        if e_shstrndx >= e_shnum:
            raise VerifyError(f"ELF: e_shstrndx {e_shstrndx} >= e_shnum {e_shnum}")
        shdrs = []
        for i in range(e_shnum):
            shdrs.append(struct.unpack_from("<IIQQQQIIQQ", data, e_shoff + i * 64))
        shstr_off = shdrs[e_shstrndx][4]
        shstr_sz = shdrs[e_shstrndx][5]
        if shstr_off + shstr_sz > n:
            raise VerifyError("ELF: .shstrtab exceeds file size")
        for i, sh in enumerate(shdrs):
            sh_name, sh_type, sh_flags, sh_addr, sh_offset, sh_size, sh_link, sh_info, sh_addralign, sh_entsize = sh
            if sh_name >= shstr_sz:
                raise VerifyError(f"ELF: section[{i}] sh_name {sh_name} >= .shstrtab size {shstr_sz}")
            sname = read_cstr(data, shstr_off + sh_name, shstr_off + shstr_sz, f"ELF section[{i}]")
            if i == 0:
                continue
            if sh_type != ELF_SHT_NOBITS and sh_offset + sh_size > n:
                raise VerifyError(f"ELF: section '{sname}' exceeds file size")
            if sh_type in (ELF_SHT_SYMTAB, ELF_SHT_DYNSYM):
                if sh_entsize != 24 or sh_size % 24 != 0:
                    raise VerifyError(f"ELF: section '{sname}' invalid symtab entsize/size")
                if sh_link >= e_shnum:
                    raise VerifyError(f"ELF: section '{sname}' sh_link {sh_link} out of range")
                st_off = shdrs[sh_link][4]
                st_sz = shdrs[sh_link][5]
                sym_cnt = sh_size // 24
                if sh_info > sym_cnt:
                    raise VerifyError(f"ELF: section '{sname}' sh_info {sh_info} > symbol count {sym_cnt}")
                for si in range(sym_cnt):
                    nm_off, _, _, s_shndx, _, _ = struct.unpack_from("<IBBHQQ", data, sh_offset + si * 24)
                    if nm_off >= st_sz:
                        raise VerifyError(f"ELF: sym[{si}] in '{sname}' name offset out of bounds")
                    if s_shndx < 0xFF00 and s_shndx >= e_shnum:
                        raise VerifyError(f"ELF: sym[{si}] in '{sname}' shndx {s_shndx} >= shnum {e_shnum}")
            elif sh_type == ELF_SHT_RELA:
                if sh_entsize != 24 or sh_size % 24 != 0:
                    raise VerifyError(f"ELF: section '{sname}' invalid rela entsize/size")
                if sh_link >= e_shnum or sh_info >= e_shnum:
                    raise VerifyError(f"ELF: section '{sname}' invalid sh_link/sh_info")
                target_sz = shdrs[sh_info][5]
                sym_cnt = shdrs[sh_link][5] // 24
                for ri in range(sh_size // 24):
                    r_off, r_info, _ = struct.unpack_from("<QQq", data, sh_offset + ri * 24)
                    r_sym = r_info >> 32
                    r_type = r_info & 0xFFFFFFFF
                    if r_off + 4 > target_sz:
                        raise VerifyError(f"ELF: rela[{ri}] in '{sname}' offset {r_off:#x} exceeds section size {target_sz:#x}")
                    if r_sym >= sym_cnt:
                        raise VerifyError(f"ELF: rela[{ri}] in '{sname}' r_sym {r_sym} >= sym_cnt {sym_cnt}")
                    if e_machine == 183:
                        if r_type not in ELF_VALID_ARM64_RELOCS:
                            raise VerifyError(f"ELF: rela[{ri}] in '{sname}' unknown AArch64 reloc type {r_type}")
                    elif r_type not in ELF_VALID_X64_RELOCS:
                        raise VerifyError(f"ELF: rela[{ri}] in '{sname}' unknown x86-64 reloc type {r_type}")
    elif e_type == 1:
        raise VerifyError("ELF ET_REL: missing section headers")


# =========================================================================
# PE32+ verifier (Windows x86-64 .exe / .dll)
# =========================================================================

PE_SCN_MEM_EXECUTE = 0x20000000
PE_SCN_MEM_WRITE = 0x80000000
PE_FILE_RELOCS_STRIPPED = 0x0001
PE_DLL_HIGH_ENTROPY_VA = 0x0020
PE_DLL_DYNAMIC_BASE = 0x0040


def verify_pe32_plus(data: bytes, path: str, allow_no_aslr: bool = False) -> None:
    n = len(data)
    if n < 0x100:
        raise VerifyError(f"PE: truncated file ({n} bytes)")
    if data[:2] != b"MZ":
        raise VerifyError("PE: missing MZ magic")
    pe_off = struct.unpack_from("<I", data, 0x3C)[0]
    if pe_off + 24 > n or data[pe_off:pe_off + 4] != b"PE\x00\x00":
        raise VerifyError(f"PE: missing PE signature at {pe_off:#x}")

    coff_off = pe_off + 4
    machine, nsects, _, symtab_off, nsyms, opt_sz, chars = struct.unpack_from("<HHIIIHH", data, coff_off)
    if machine != 0x8664:
        raise VerifyError(f"PE: expected AMD64 (0x8664), got {machine:#x}")
    if opt_sz != 240:
        raise VerifyError(f"PE: expected PE32+ SizeOfOptionalHeader=240, got {opt_sz}")
    opt_off = coff_off + 20
    if opt_off + opt_sz + nsects * 40 > n:
        raise VerifyError("PE: optional/section headers exceed file size")

    magic = struct.unpack_from("<H", data, opt_off)[0]
    if magic != 0x020B:
        raise VerifyError(f"PE: expected PE32+ magic 0x020B, got {magic:#x}")
    entry_rva = struct.unpack_from("<I", data, opt_off + 16)[0]
    image_base = struct.unpack_from("<Q", data, opt_off + 24)[0]
    sect_align, file_align = struct.unpack_from("<II", data, opt_off + 32)
    size_of_image, size_of_headers, checksum, subsystem, dll_chars = struct.unpack_from("<IIIHH", data, opt_off + 56)
    num_rva_sizes = struct.unpack_from("<I", data, opt_off + 108)[0]
    if num_rva_sizes != 16:
        raise VerifyError(f"PE: expected NumberOfRvaAndSizes=16, got {num_rva_sizes}")
    if not is_pow2(sect_align) or not is_pow2(file_align) or file_align < 512 or sect_align < file_align:
        raise VerifyError(f"PE: invalid alignments sect={sect_align:#x} file={file_align:#x}")
    hdr_end = opt_off + opt_sz + nsects * 40
    if size_of_headers < hdr_end or size_of_headers % file_align != 0 or size_of_headers > n:
        raise VerifyError(f"PE: invalid SizeOfHeaders={size_of_headers:#x} (headers end {hdr_end:#x})")
    if size_of_image % sect_align != 0:
        raise VerifyError(f"PE: SizeOfImage={size_of_image:#x} not aligned to {sect_align:#x}")
    if image_base % 0x10000 != 0:
        raise VerifyError(f"PE: ImageBase={image_base:#x} not 64 KiB aligned")

    sects = []
    sec_off = opt_off + opt_sz
    va_ranges = []
    file_ranges = [(0, size_of_headers, "headers")]
    prev_end_va = 0
    for i in range(nsects):
        raw_name, vsz, va, rsz, rptr, _, _, _, _, schars = struct.unpack_from("<8sIIIIIIHHI", data, sec_off + i * 40)
        sname = raw_name.split(b"\x00", 1)[0].decode("ascii", errors="replace")
        if va % sect_align != 0:
            raise VerifyError(f"PE: section '{sname}' VA {va:#x} not aligned to {sect_align:#x}")
        if rsz > 0 and (rptr % file_align != 0 or rptr + rsz > n):
            raise VerifyError(f"PE: section '{sname}' raw [{rptr:#x}, {rptr+rsz:#x}) invalid or out of bounds")
        if (schars & PE_SCN_MEM_WRITE) and (schars & PE_SCN_MEM_EXECUTE):
            raise VerifyError(f"PE: section '{sname}' violates W^X (chars={schars:#x})")
        span = max(vsz, rsz)
        end_va = align_up(va + span, sect_align)
        if i > 0 and va < prev_end_va:
            raise VerifyError(f"PE: section '{sname}' VA {va:#x} overlaps previous end {prev_end_va:#x}")
        prev_end_va = end_va
        sects.append((sname, vsz, va, rsz, rptr, schars))
        va_ranges.append((va, va + max(vsz, 1), sname))
        if rsz > 0:
            file_ranges.append((rptr, rptr + rsz, sname))
    check_no_overlap(va_ranges, "PE sections VA")
    check_no_overlap(file_ranges, "PE sections file")
    if prev_end_va != size_of_image:
        raise VerifyError(f"PE: SizeOfImage {size_of_image:#x} != expected {prev_end_va:#x}")

    def rva_to_off(rva: int, sz: int = 1) -> Optional[int]:
        for _, vsz, va, rsz, rptr, _ in sects:
            mapped = max(vsz, rsz)
            if rva >= va and rva + sz <= va + mapped:
                rel = rva - va
                if rel + sz <= rsz:
                    return rptr + rel
                return None
        return None

    def rva_mapped(rva: int, sz: int = 1) -> bool:
        return any(rva >= va and rva + sz <= va + max(vsz, rsz) for _, vsz, va, rsz, _, _ in sects)

    # Entry point inside executable section
    if not any((sc & PE_SCN_MEM_EXECUTE) and va <= entry_rva < va + vsz for _, vsz, va, _, _, sc in sects):
        raise VerifyError(f"PE: entry RVA {entry_rva:#x} not inside any executable section")

    dd_off = opt_off + 112
    dirs = [struct.unpack_from("<II", data, dd_off + i * 8) for i in range(16)]
    for i, (drva, dsz) in enumerate(dirs):
        if dsz > 0 and not rva_mapped(drva, dsz):
            raise VerifyError(f"PE: DataDirectory[{i}] RVA {drva:#x} size {dsz:#x} not covered by sections")

    # ASLR / .reloc check
    if not allow_no_aslr:
        if chars & PE_FILE_RELOCS_STRIPPED:
            raise VerifyError("PE: IMAGE_FILE_RELOCS_STRIPPED must not be set when ASLR is enabled")
        if not (dll_chars & PE_DLL_DYNAMIC_BASE):
            raise VerifyError(f"PE: missing IMAGE_DLLCHARACTERISTICS_DYNAMIC_BASE (dll_chars={dll_chars:#x})")
        if not (dll_chars & PE_DLL_HIGH_ENTROPY_VA):
            raise VerifyError(f"PE: missing IMAGE_DLLCHARACTERISTICS_HIGH_ENTROPY_VA (dll_chars={dll_chars:#x})")
        rel_rva, rel_sz = dirs[5]
        if rel_rva == 0 or rel_sz == 0:
            raise VerifyError("PE: missing DataDirectory[BASERELOC] for ASLR")
    rel_rva, rel_sz = dirs[5]
    if rel_sz > 0:
        rel_off = rva_to_off(rel_rva, rel_sz)
        if rel_off is None:
            raise VerifyError("PE: .reloc directory not backed by raw section data")
        pos = rel_off
        end = rel_off + rel_sz
        while pos < end:
            if pos + 8 > end:
                raise VerifyError("PE: truncated base relocation block header")
            page_rva, blk_sz = struct.unpack_from("<II", data, pos)
            if blk_sz < 8 or blk_sz % 4 != 0 or pos + blk_sz > end:
                raise VerifyError(f"PE: invalid base relocation block size {blk_sz} at RVA {page_rva:#x}")
            if not rva_mapped(page_rva, 1):
                raise VerifyError(f"PE: base relocation block page RVA {page_rva:#x} not mapped")
            for ep in range(pos + 8, pos + blk_sz, 2):
                entry = struct.unpack_from("<H", data, ep)[0]
                rtype = entry >> 12
                roff = entry & 0x0FFF
                if rtype == 0:  # IMAGE_REL_BASED_ABSOLUTE (padding)
                    continue
                if rtype != 10:  # IMAGE_REL_BASED_DIR64
                    raise VerifyError(f"PE: unexpected base reloc type {rtype} at page {page_rva:#x}")
                if not rva_mapped(page_rva + roff, 8):
                    raise VerifyError(f"PE: DIR64 reloc target {page_rva + roff:#x} not mapped")
            pos += blk_sz

    # Import table check
    imp_rva, imp_sz = dirs[1]
    if imp_sz > 0:
        imp_off = rva_to_off(imp_rva, imp_sz)
        if imp_off is None:
            raise VerifyError("PE: Import directory not backed by file data")
        pos = imp_off
        saw_term = False
        while pos + 20 <= imp_off + imp_sz:
            oft, ts, fwd, name_rva, ft = struct.unpack_from("<IIIII", data, pos)
            if oft == 0 and ts == 0 and fwd == 0 and name_rva == 0 and ft == 0:
                saw_term = True
                break
            name_off = rva_to_off(name_rva, 1)
            if name_off is None:
                raise VerifyError(f"PE: import DLL name RVA {name_rva:#x} unmapped")
            read_cstr(data, name_off, n, "PE import DLL name")
            ilt_rva = oft if oft != 0 else ft
            ilt_off = rva_to_off(ilt_rva, 8)
            iat_off = rva_to_off(ft, 8)
            if ilt_off is None or iat_off is None:
                raise VerifyError("PE: ILT/IAT RVA unmapped")
            idx = 0
            while True:
                if ilt_off + (idx + 1) * 8 > n or iat_off + (idx + 1) * 8 > n:
                    raise VerifyError("PE: ILT/IAT extends past EOF")
                ival = struct.unpack_from("<Q", data, ilt_off + idx * 8)[0]
                aval = struct.unpack_from("<Q", data, iat_off + idx * 8)[0]
                if ival == 0:
                    if aval != 0:
                        raise VerifyError("PE: IAT/ILT terminator mismatch")
                    break
                if ival != aval:
                    raise VerifyError(f"PE: ILT[{idx}] ({ival:#x}) != IAT[{idx}] ({aval:#x})")
                if (ival & (1 << 63)) == 0:
                    hn_rva = ival & 0x7FFFFFFF
                    hn_off = rva_to_off(hn_rva, 3)
                    if hn_off is None:
                        raise VerifyError(f"PE: import hint/name RVA {hn_rva:#x} unmapped")
                    read_cstr(data, hn_off + 2, n, f"PE import[{idx}]")
                idx += 1
            pos += 20
        if not saw_term:
            raise VerifyError("PE: import directory missing null descriptor terminator")

    # Export table check
    exp_rva, exp_sz = dirs[0]
    if exp_sz > 0:
        exp_off = rva_to_off(exp_rva, 40)
        if exp_off is None:
            raise VerifyError("PE: export directory unmapped")
        _, _, _, _, ename_rva, _, nfuncs, nnames, aof_rva, aon_rva, aono_rva = struct.unpack_from(
            "<IIHHIIIIIII", data, exp_off
        )
        en_off = rva_to_off(ename_rva, 1)
        if en_off is None:
            raise VerifyError("PE: export DLL name unmapped")
        read_cstr(data, en_off, n, "PE export DLL name")
        prev_name = ""
        if nnames > 0:
            aon_off = rva_to_off(aon_rva, nnames * 4)
            aono_off = rva_to_off(aono_rva, nnames * 2)
            aof_off = rva_to_off(aof_rva, nfuncs * 4)
            if aon_off is None or aono_off is None or aof_off is None:
                raise VerifyError("PE: export tables unmapped")
            for i in range(nnames):
                nrva = struct.unpack_from("<I", data, aon_off + i * 4)[0]
                ord_i = struct.unpack_from("<H", data, aono_off + i * 2)[0]
                noff = rva_to_off(nrva, 1)
                if noff is None:
                    raise VerifyError(f"PE: export name[{i}] RVA {nrva:#x} unmapped")
                nm = read_cstr(data, noff, n, f"PE export[{i}]")
                if i > 0 and nm < prev_name:
                    raise VerifyError(f"PE: export names not sorted: '{prev_name}' > '{nm}'")
                prev_name = nm
                if ord_i >= nfuncs:
                    raise VerifyError(f"PE: export ordinal {ord_i} >= NumberOfFunctions {nfuncs}")
                frva = struct.unpack_from("<I", data, aof_off + ord_i * 4)[0]
                if not rva_mapped(frva, 1):
                    raise VerifyError(f"PE: export function '{nm}' RVA {frva:#x} unmapped")

    # Optional COFF symtab (used by DWARF-in-PE)
    if symtab_off != 0 or nsyms != 0:
        strtab_off = symtab_off + nsyms * 18
        if strtab_off + 4 > n:
            raise VerifyError("PE: COFF symtab/strtab exceeds EOF")
        strtab_sz = struct.unpack_from("<I", data, strtab_off)[0]
        if strtab_off + strtab_sz > n:
            raise VerifyError("PE: COFF strtab exceeds EOF")

    # Checksum: 0 is compliant for normal executables/DLLs (mandatory only for drivers/services).
    _ = checksum


# =========================================================================
# COFF x86-64 object verifier (.obj)
# =========================================================================

COFF_VALID_AMD64_RELOCS = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16}


def verify_coff_obj(data: bytes, path: str) -> None:
    n = len(data)
    if n < 20:
        raise VerifyError("COFF: truncated header")
    machine, nsects, _, symtab_off, nsyms, opt_sz, _ = struct.unpack_from("<HHIIIHH", data, 0)
    if machine != 0x8664:
        raise VerifyError(f"COFF: expected AMD64 (0x8664), got {machine:#x}")
    if opt_sz != 0:
        raise VerifyError(f"COFF obj: expected SizeOfOptionalHeader=0, got {opt_sz}")
    if 20 + nsects * 40 > n:
        raise VerifyError("COFF: section headers exceed EOF")
    for i in range(nsects):
        raw_name, _, _, rsz, rptr, relptr, _, nrel, _, _ = struct.unpack_from("<8sIIIIIIHHI", data, 20 + i * 40)
        sname = raw_name.split(b"\x00", 1)[0].decode("ascii", errors="replace")
        if rsz > 0 and rptr + rsz > n:
            raise VerifyError(f"COFF: section '{sname}' exceeds EOF")
        if nrel > 0:
            if relptr + nrel * 10 > n:
                raise VerifyError(f"COFF: section '{sname}' relocations exceed EOF")
            for ri in range(nrel):
                rvaddr, rsidx, rtype = struct.unpack_from("<IIH", data, relptr + ri * 10)
                if rvaddr + 4 > rsz:
                    raise VerifyError(f"COFF: reloc[{ri}] in '{sname}' offset {rvaddr:#x} >= size {rsz:#x}")
                if rsidx >= nsyms:
                    raise VerifyError(f"COFF: reloc[{ri}] in '{sname}' sym idx {rsidx} >= nsyms {nsyms}")
                if rtype not in COFF_VALID_AMD64_RELOCS:
                    raise VerifyError(f"COFF: reloc[{ri}] in '{sname}' unknown AMD64 reloc type {rtype}")
    if symtab_off != 0 or nsyms != 0:
        strtab_off = symtab_off + nsyms * 18
        if strtab_off + 4 > n:
            raise VerifyError("COFF: symtab/strtab exceeds EOF")
        strtab_sz = struct.unpack_from("<I", data, strtab_off)[0]
        if strtab_off + strtab_sz > n:
            raise VerifyError("COFF: strtab exceeds EOF")


# =========================================================================
# Mach-O 64-bit ARM64 verifier (MH_EXECUTE, MH_DYLIB, MH_OBJECT)
# =========================================================================

MACHO_MAGIC_64 = 0xFEEDFACF
MACHO_CPU_ARM64 = 0x0100000C
MACHO_MH_OBJECT = 1
MACHO_MH_EXECUTE = 2
MACHO_MH_DYLIB = 6
MACHO_MH_PIE = 0x00200000
MACHO_PAGE_SIZE = 0x4000


def verify_macho64(data: bytes, path: str) -> None:
    n = len(data)
    if n < 32:
        raise VerifyError("Mach-O: truncated header")
    magic, cputype, cpusub, filetype, ncmds, sizeofcmds, flags, _ = struct.unpack_from("<IIIIIIII", data, 0)
    if magic != MACHO_MAGIC_64:
        raise VerifyError(f"Mach-O: unexpected magic {magic:#x}")
    if cputype != MACHO_CPU_ARM64:
        raise VerifyError(f"Mach-O: expected ARM64 ({MACHO_CPU_ARM64:#x}), got {cputype:#x}")
    if filetype not in (MACHO_MH_OBJECT, MACHO_MH_EXECUTE, MACHO_MH_DYLIB):
        raise VerifyError(f"Mach-O: unsupported filetype {filetype}")
    if 32 + sizeofcmds > n:
        raise VerifyError("Mach-O: load commands exceed EOF")

    pos = 32
    end_cmds = 32 + sizeofcmds
    segs = {}
    seg_va_ranges = []
    seg_file_ranges = []
    text_sect = None
    data_got_sect = None
    symtab_cmd = None
    fixups_cmd = None
    exports_cmd = None
    codesig_cmd = None
    main_cmd = None
    has_id_dylib = False

    for ci in range(ncmds):
        if pos + 8 > end_cmds:
            raise VerifyError(f"Mach-O: load command[{ci}] exceeds sizeofcmds")
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmdsize < 8 or cmdsize % 8 != 0 or pos + cmdsize > end_cmds:
            raise VerifyError(f"Mach-O: load command[{ci}] ({cmd:#x}) invalid cmdsize {cmdsize}")
        if cmd == 0x19:  # LC_SEGMENT_64
            if cmdsize < 72:
                raise VerifyError("Mach-O: LC_SEGMENT_64 too small")
            raw_sn, vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects, _ = struct.unpack_from(
                "<16sQQQQIIII", data, pos + 8
            )
            sname = raw_sn.split(b"\x00", 1)[0].decode("ascii", errors="replace")
            if cmdsize != 72 + nsects * 80:
                raise VerifyError(f"Mach-O: segment '{sname}' cmdsize {cmdsize} != {72 + nsects * 80}")
            if fileoff + filesize > n:
                raise VerifyError(f"Mach-O: segment '{sname}' file range exceeds EOF")
            if filetype != MACHO_MH_OBJECT:
                if sname != "__PAGEZERO":
                    if (initprot & 2) and (initprot & 4):
                        raise VerifyError(f"Mach-O: segment '{sname}' initprot violates W^X ({initprot:#x})")
                    if (maxprot & 2) and (maxprot & 4):
                        raise VerifyError(f"Mach-O: segment '{sname}' maxprot violates W^X ({maxprot:#x})")
                    if vmsize > 0 and vmaddr % MACHO_PAGE_SIZE != 0:
                        raise VerifyError(f"Mach-O: segment '{sname}' vmaddr {vmaddr:#x} not 16 KiB aligned")
                    if filesize > 0 and fileoff % MACHO_PAGE_SIZE != 0:
                        raise VerifyError(f"Mach-O: segment '{sname}' fileoff {fileoff:#x} not 16 KiB aligned")
                if vmsize > 0:
                    seg_va_ranges.append((vmaddr, vmaddr + vmsize, sname))
                if filesize > 0:
                    seg_file_ranges.append((fileoff, fileoff + filesize, sname))
            segs[sname] = (vmaddr, vmsize, fileoff, filesize, maxprot, initprot, nsects)
            sp = pos + 72
            for si in range(nsects):
                secn, segn, addr, sz, off, align, reloff, nreloc, sflags = struct.unpack_from(
                    "<16s16sQQIIIII", data, sp
                )
                sec_name = secn.split(b"\x00", 1)[0].decode("ascii", errors="replace")
                seg_name = segn.split(b"\x00", 1)[0].decode("ascii", errors="replace")
                if sz > 0 and filetype != MACHO_MH_OBJECT:
                    if addr < vmaddr or addr + sz > vmaddr + vmsize:
                        raise VerifyError(f"Mach-O: section {seg_name},{sec_name} outside segment VM")
                    if off < fileoff or off + sz > fileoff + filesize:
                        raise VerifyError(f"Mach-O: section {seg_name},{sec_name} outside segment file")
                elif sz > 0 and off + sz > n:
                    raise VerifyError(f"Mach-O: object section {seg_name},{sec_name} exceeds EOF")
                if nreloc > 0 and reloff + nreloc * 8 > n:
                    raise VerifyError(f"Mach-O: section {seg_name},{sec_name} relocs exceed EOF")
                if seg_name == "__TEXT" and sec_name == "__text":
                    text_sect = (addr, sz, off, reloff, nreloc)
                elif seg_name == "__DATA" and sec_name == "__got":
                    data_got_sect = (addr, sz, off)
                sp += 80
        elif cmd == 0x02:  # LC_SYMTAB
            symtab_cmd = struct.unpack_from("<IIII", data, pos + 8)
        elif cmd == 0x80000034:  # LC_DYLD_CHAINED_FIXUPS
            fixups_cmd = struct.unpack_from("<II", data, pos + 8)
        elif cmd == 0x80000033:  # LC_DYLD_EXPORTS_TRIE
            exports_cmd = struct.unpack_from("<II", data, pos + 8)
        elif cmd == 0x1D:  # LC_CODE_SIGNATURE
            codesig_cmd = struct.unpack_from("<II", data, pos + 8)
        elif cmd == 0x80000028:  # LC_MAIN
            main_cmd = struct.unpack_from("<QQ", data, pos + 8)
        elif cmd == 0x0D:  # LC_ID_DYLIB
            has_id_dylib = True
        pos += cmdsize

    if pos != end_cmds:
        raise VerifyError(f"Mach-O: load command walk ended at {pos}, expected {end_cmds}")

    if filetype == MACHO_MH_OBJECT:
        if symtab_cmd is None:
            raise VerifyError("Mach-O object: missing LC_SYMTAB")
        symoff, nsyms, stroff, strsize = symtab_cmd
        if symoff + nsyms * 16 > n or stroff + strsize > n:
            raise VerifyError("Mach-O object: symtab/strtab exceeds EOF")
        for i in range(nsyms):
            n_strx = struct.unpack_from("<I", data, symoff + i * 16)[0]
            if n_strx >= strsize:
                raise VerifyError(f"Mach-O object: sym[{i}] n_strx {n_strx} >= strsize {strsize}")
        if text_sect is not None:
            _, tsz, _, reloff, nreloc = text_sect
            for ri in range(nreloc):
                r_addr, r_info = struct.unpack_from("<iI", data, reloff + ri * 8)
                r_sym = r_info & 0x00FFFFFF
                r_extern = (r_info >> 27) & 1
                r_type = (r_info >> 28) & 0xF
                if r_addr < 0 or r_addr + 4 > tsz:
                    raise VerifyError(f"Mach-O object: reloc[{ri}] r_addr {r_addr:#x} outside __text ({tsz:#x})")
                if r_type != 10 and r_extern == 1 and r_sym >= nsyms:
                    raise VerifyError(f"Mach-O object: reloc[{ri}] r_sym {r_sym} >= nsyms {nsyms}")
        return

    # MH_EXECUTE or MH_DYLIB
    check_no_overlap(seg_va_ranges, "Mach-O segment VM")
    check_no_overlap(seg_file_ranges, "Mach-O segment file")
    if "__TEXT" not in segs or "__LINKEDIT" not in segs:
        raise VerifyError("Mach-O: missing __TEXT or __LINKEDIT segment")
    le_vm, le_vmsz, le_off, le_fsz, _, _, _ = segs["__LINKEDIT"]
    le_end = le_off + le_fsz

    def check_in_linkedit(off: int, sz: int, label: str) -> None:
        if sz == 0:
            return
        if off < le_off or off + sz > le_end:
            raise VerifyError(f"Mach-O: {label} [{off:#x}, {off+sz:#x}) outside __LINKEDIT [{le_off:#x}, {le_end:#x})")

    if filetype == MACHO_MH_EXECUTE:
        if not (flags & MACHO_MH_PIE):
            raise VerifyError("Mach-O exe: missing MH_PIE flag")
        if "__PAGEZERO" not in segs:
            raise VerifyError("Mach-O exe: missing __PAGEZERO")
        if main_cmd is None or text_sect is None:
            raise VerifyError("Mach-O exe: missing LC_MAIN or __TEXT,__text")
        entryoff, _ = main_cmd
        _, tsz, toff, _, _ = text_sect
        if not (toff <= entryoff < toff + tsz):
            raise VerifyError(f"Mach-O exe: LC_MAIN entryoff {entryoff:#x} outside __text [{toff:#x}, {toff+tsz:#x})")
    elif filetype == MACHO_MH_DYLIB:
        if not has_id_dylib:
            raise VerifyError("Mach-O dylib: missing LC_ID_DYLIB")

    if exports_cmd is not None:
        check_in_linkedit(exports_cmd[0], exports_cmd[1], "LC_DYLD_EXPORTS_TRIE")

    if symtab_cmd is not None:
        symoff, nsyms, stroff, strsize = symtab_cmd
        if nsyms > 0:
            check_in_linkedit(symoff, nsyms * 16, "LC_SYMTAB nlists")
            check_in_linkedit(stroff, strsize, "LC_SYMTAB strtab")
            for i in range(nsyms):
                n_strx = struct.unpack_from("<I", data, symoff + i * 16)[0]
                if n_strx >= strsize:
                    raise VerifyError(f"Mach-O: nlist[{i}] n_strx {n_strx} >= strsize {strsize}")

    if fixups_cmd is not None:
        foff, fsz = fixups_cmd
        check_in_linkedit(foff, fsz, "LC_DYLD_CHAINED_FIXUPS")
        if fsz < 28:
            raise VerifyError("Mach-O: chained fixups header too small")
        fver, starts_off, imps_off, syms_off, imp_cnt, imp_fmt, _ = struct.unpack_from("<7I", data, foff)
        if fver != 0 or imp_fmt != 1:
            raise VerifyError(f"Mach-O: unsupported chained fixups version={fver} fmt={imp_fmt}")
        if imps_off + imp_cnt * 4 > fsz or syms_off > fsz:
            raise VerifyError("Mach-O: chained fixups imports/symbols exceed data size")
        for i in range(imp_cnt):
            word = struct.unpack_from("<I", data, foff + imps_off + i * 4)[0]
            name_off = (word >> 9) & 0x7FFFFF
            read_cstr(data, foff + syms_off + name_off, foff + fsz, f"Mach-O chained import[{i}]")
        if data_got_sect is not None and imp_cnt > 0:
            _, gsz, goff = data_got_sect
            if imp_cnt * 8 > gsz:
                raise VerifyError("Mach-O: __got smaller than chained import count")
            seen = 0
            idx = 0
            while True:
                if idx * 8 + 8 > gsz:
                    raise VerifyError("Mach-O: chained bind walk exceeds __got")
                entry = struct.unpack_from("<Q", data, goff + idx * 8)[0]
                is_bind = (entry >> 63) & 1
                if not is_bind:
                    raise VerifyError(f"Mach-O: expected chained bind entry at __got[{idx}]")
                ordinal = entry & 0xFFFFFF
                nxt = (entry >> 51) & 0xFFF
                if ordinal >= imp_cnt:
                    raise VerifyError(f"Mach-O: chained bind ordinal {ordinal} >= imp_cnt {imp_cnt}")
                seen += 1
                if nxt == 0:
                    break
                if nxt % 2 != 0:
                    raise VerifyError(f"Mach-O: unaligned chained bind next delta {nxt}")
                idx += nxt // 2
            if seen != imp_cnt:
                raise VerifyError(f"Mach-O: chained bind chain visited {seen} entries, expected {imp_cnt}")

    if codesig_cmd is None:
        raise VerifyError("Mach-O: missing LC_CODE_SIGNATURE")
    csoff, cssz = codesig_cmd
    check_in_linkedit(csoff, cssz, "LC_CODE_SIGNATURE")
    if csoff + cssz != n:
        raise VerifyError(f"Mach-O: LC_CODE_SIGNATURE must end at EOF ({csoff+cssz:#x} != {n:#x})")
    if cssz < 20:
        raise VerifyError("Mach-O: SuperBlob truncated")
    sb_magic, sb_len, sb_cnt = struct.unpack_from(">III", data, csoff)
    if sb_magic != 0xFADE0CC0 or sb_len > cssz or sb_cnt < 1:
        raise VerifyError(f"Mach-O: invalid SuperBlob header magic={sb_magic:#x} len={sb_len} cnt={sb_cnt}")
    cd_found = False
    for bi in range(sb_cnt):
        b_type, b_off = struct.unpack_from(">II", data, csoff + 12 + bi * 8)
        if b_type == 0:
            cd_pos = csoff + b_off
            if cd_pos + 44 > n:
                raise VerifyError("Mach-O: CodeDirectory truncated")
            cd_magic, cd_len, cd_ver, cd_flags, hash_off, ident_off, n_special, n_code, code_limit = struct.unpack_from(
                ">IIIIIIIII", data, cd_pos
            )
            hash_size = data[cd_pos + 36]
            hash_type = data[cd_pos + 37]
            page_size = 1 << data[cd_pos + 39]
            if cd_magic != 0xFADE0C02 or cd_pos + cd_len > n:
                raise VerifyError("Mach-O: invalid CodeDirectory magic or length")
            if hash_type != 2 or hash_size != 32:
                raise VerifyError(f"Mach-O: expected SHA-256 CodeDirectory, got type={hash_type} size={hash_size}")
            if code_limit != csoff:
                raise VerifyError(f"Mach-O: codeLimit {code_limit:#x} != codesig offset {csoff:#x}")
            expected_slots = (code_limit + page_size - 1) // page_size
            if n_code != expected_slots:
                raise VerifyError(f"Mach-O: nCodeSlots {n_code} != expected {expected_slots}")
            hashes_pos = cd_pos + hash_off
            if hashes_pos + n_code * 32 > cd_pos + cd_len:
                raise VerifyError("Mach-O: CodeDirectory hashes exceed length")
            for slot in range(n_code):
                ps = slot * page_size
                pe = min(ps + page_size, code_limit)
                actual = hashlib.sha256(data[ps:pe]).digest()
                recorded = data[hashes_pos + slot * 32: hashes_pos + (slot + 1) * 32]
                if actual != recorded:
                    raise VerifyError(f"Mach-O: CodeDirectory SHA-256 mismatch at page slot {slot}")
            cd_found = True
    if not cd_found:
        raise VerifyError("Mach-O: SuperBlob missing CodeDirectory")


# =========================================================================
# Static archive verifier (!<arch>\n .a / .lib)
# =========================================================================

def verify_archive(data: bytes, path: str, allow_no_gnu_stack: bool = False, allow_no_aslr: bool = False) -> None:
    n = len(data)
    if n < 8 or data[:8] != b"!<arch>\n":
        raise VerifyError("archive: bad !<arch>\\n magic")
    pos = 8
    members = []
    symdef_offsets = []
    while pos < n:
        if pos + 60 > n:
            raise VerifyError(f"archive: truncated member header at {pos:#x}")
        if data[pos + 58:pos + 60] != b"`\n":
            raise VerifyError(f"archive: bad member trailer at {pos:#x}")
        raw_name = data[pos:pos + 16].decode("ascii", errors="replace").rstrip(" ")
        raw_size = data[pos + 48:pos + 58].decode("ascii", errors="replace").strip()
        try:
            msz = int(raw_size)
        except ValueError:
            raise VerifyError(f"archive: invalid member size '{raw_size}' at {pos:#x}")
        body = pos + 60
        end = body + msz
        if end > n:
            raise VerifyError(f"archive: member '{raw_name}' extends past EOF ({end} > {n})")
        members.append((pos, raw_name, data[body:end]))
        if raw_name in ("/", "/SYM64/"):
            payload = data[body:end]
            if len(payload) < 4:
                raise VerifyError("archive: truncated symbol table")
            cnt = struct.unpack_from(">I", payload, 0)[0]
            if 4 + cnt * 4 > len(payload):
                raise VerifyError("archive: symbol table offsets truncated")
            offs = list(struct.unpack_from(f">{cnt}I", payload, 4))
            symdef_offsets.extend(offs)
            str_pos = 4 + cnt * 4
            for si in range(cnt):
                nul = payload.find(b"\x00", str_pos)
                if nul < 0:
                    raise VerifyError(f"archive: unterminated symbol name[{si}] in '/' table")
                str_pos = nul + 1
        elif not raw_name.startswith("//") and not raw_name.startswith("__.SYMDEF"):
            verify_bytes(data[body:end], f"{path}({raw_name})", allow_no_gnu_stack, allow_no_aslr)
        pos = align_up(end, 2)

    valid_member_offs = {m[0] for m in members}
    for off in symdef_offsets:
        if off not in valid_member_offs:
            raise VerifyError(f"archive: symbol index offset {off:#x} does not match any member header")
    if not members:
        raise VerifyError("archive: empty archive")


# =========================================================================
# Zynx archive verifier (ZXA1) & package verifier (ZPX1 .zp)
# =========================================================================

ZXA1_MAX_ENTRIES = 4096
ZXA1_HEX_LOWER = frozenset("0123456789abcdef")


def is_safe_rel_path(rel: str) -> bool:
    if not rel or rel[0] in ("/", "\\"):
        return False
    if "\x00" in rel or "\\" in rel or ":" in rel:
        return False
    for seg in rel.split("/"):
        if seg in ("", ".", ".."):
            return False
    return True


def verify_zxa1(data: bytes, path: str) -> None:
    n = len(data)
    if n < 12 or data[:4] != b"ZXA1":
        raise VerifyError("zxa1: bad ZXA1 magic")
    aver, count = struct.unpack_from("<II", data, 4)
    if aver != 1:
        raise VerifyError(f"zxa1: unsupported archive version {aver}")
    if count > ZXA1_MAX_ENTRIES:
        raise VerifyError(f"zxa1: invalid entry count {count} (max {ZXA1_MAX_ENTRIES})")

    pos = 12
    entries = {}
    for i in range(count):
        if pos + 4 > n:
            raise VerifyError(f"zxa1: truncated entry[{i}] path length")
        rlen = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        if rlen == 0 or pos + rlen + 12 > n:
            raise VerifyError(f"zxa1: truncated entry[{i}] header")
        raw_rel = data[pos:pos + rlen]
        pos += rlen
        try:
            rel = raw_rel.decode("utf-8")
        except UnicodeDecodeError:
            raise VerifyError(f"zxa1: entry[{i}] path is not valid UTF-8")
        if not is_safe_rel_path(rel):
            raise VerifyError(f"zxa1: unsafe entry path '{rel}'")
        if rel in entries:
            raise VerifyError(f"zxa1: duplicate entry path '{rel}'")
        mode, _mtime, clen = struct.unpack_from("<III", data, pos)
        pos += 12
        ftype = mode & 0xF000
        if ftype == 0xA000:
            raise VerifyError(f"zxa1: symlink entry forbidden: '{rel}'")
        if ftype not in (0, 0x8000):
            raise VerifyError(f"zxa1: non-regular file mode {mode:#o} forbidden: '{rel}'")
        if pos + clen > n:
            raise VerifyError(f"zxa1: truncated entry '{rel}' data")
        entries[rel] = data[pos:pos + clen]
        pos += clen

    if pos != n:
        raise VerifyError(f"zxa1: trailing bytes after archive entries (rem={n - pos})")

    if "CHECKSUMS" in entries:
        try:
            cs_text = entries["CHECKSUMS"].decode("utf-8")
        except UnicodeDecodeError:
            raise VerifyError("zxa1: CHECKSUMS is not valid UTF-8")
        seen_cs = set()
        for lineno, raw_line in enumerate(cs_text.split("\n"), start=1):
            line = raw_line.strip(" \t\r")
            if not line:
                continue
            if len(line) < 67 or line[64:66] != "  ":
                raise VerifyError(f"zxa1: malformed CHECKSUMS line {lineno}")
            expected = line[:64]
            if any(ch not in ZXA1_HEX_LOWER for ch in expected):
                raise VerifyError(f"zxa1: invalid SHA-256 hex in CHECKSUMS line {lineno}")
            rel = line[66:]
            if not is_safe_rel_path(rel):
                raise VerifyError(f"zxa1: unsafe path '{rel}' in CHECKSUMS line {lineno}")
            if rel == "CHECKSUMS":
                raise VerifyError(f"zxa1: CHECKSUMS must not list itself (line {lineno})")
            if rel in seen_cs:
                raise VerifyError(f"zxa1: duplicate path '{rel}' in CHECKSUMS line {lineno}")
            if rel not in entries:
                raise VerifyError(f"zxa1: CHECKSUMS references missing entry '{rel}'")
            actual = hashlib.sha256(entries[rel]).hexdigest()
            if actual != expected:
                raise VerifyError(f"zxa1: CHECKSUMS mismatch for '{rel}'")
            seen_cs.add(rel)
        missing = sorted(set(entries.keys()) - {"CHECKSUMS"} - seen_cs)
        if missing:
            raise VerifyError(f"zxa1: entries missing from CHECKSUMS: {', '.join(missing)}")


import zlib


def _zhf1_decompress(comp: bytes, expected_raw_len: int) -> bytes:
    if len(comp) < 11 or comp[:4] != b"ZHF1":
        raise VerifyError("zhf1: bad magic or truncated header")
    raw_len = struct.unpack_from("<I", comp, 4)[0]
    if raw_len != expected_raw_len:
        raise VerifyError(f"zhf1: raw_len mismatch ({raw_len} != {expected_raw_len})")
    max_bits = comp[8]
    sym_count = struct.unpack_from("<H", comp, 9)[0]
    if raw_len == 0:
        if max_bits != 0 or sym_count != 0 or len(comp) != 11:
            raise VerifyError("zhf1: invalid empty stream")
        return b""
    if not (1 <= sym_count <= 256) or not (1 <= max_bits <= 24):
        raise VerifyError("zhf1: invalid table bounds")
    pos = 11
    if pos + sym_count * 2 > len(comp):
        raise VerifyError("zhf1: truncated symbol table")
    syms, lens = [], []
    bl_count = [0] * 32
    prev = -1
    saw_max = False
    kraft = 0
    for _ in range(sym_count):
        s, l = comp[pos], comp[pos + 1]
        pos += 2
        if s <= prev:
            raise VerifyError("zhf1: symbol table not strictly sorted")
        if l < 1 or l > max_bits:
            raise VerifyError("zhf1: code length out of range")
        if l == max_bits:
            saw_max = True
        prev = s
        syms.append(s)
        lens.append(l)
        bl_count[l] += 1
        kraft += 1 << (max_bits - l)
    if sym_count == 1:
        if not saw_max or max_bits != 1 or pos != len(comp):
            raise VerifyError("zhf1: invalid single-symbol stream")
        return bytes([syms[0]]) * raw_len
    if not saw_max or kraft != (1 << max_bits):
        raise VerifyError("zhf1: invalid Huffman tree (Kraft check failed)")
    first_code = [0] * 32
    first_sym = [0] * 32
    ordered = [0] * sym_count
    fill = [0] * 32
    code_acc = 0
    sym_acc = 0
    for bits in range(1, max_bits + 1):
        code_acc = (code_acc + bl_count[bits - 1]) << 1
        first_code[bits] = code_acc
        first_sym[bits] = sym_acc
        fill[bits] = sym_acc
        sym_acc += bl_count[bits]
    for s, l in zip(syms, lens):
        ordered[fill[l]] = s
        fill[l] += 1
    out = bytearray(raw_len)
    bitbuf = 0
    bitcnt = 0
    for opos in range(raw_len):
        code = 0
        found = False
        for l in range(1, max_bits + 1):
            if bitcnt == 0:
                if pos >= len(comp):
                    raise VerifyError("zhf1: truncated bitstream")
                bitbuf = (bitbuf << 8) | comp[pos]
                pos += 1
                bitcnt += 8
            bitcnt -= 1
            code = (code << 1) | ((bitbuf >> bitcnt) & 1)
            cnt_l = bl_count[l]
            if cnt_l > 0 and first_code[l] <= code < first_code[l] + cnt_l:
                out[opos] = ordered[first_sym[l] + (code - first_code[l])]
                found = True
                break
        if not found:
            raise VerifyError("zhf1: invalid code in bitstream")
    if pos != len(comp) or not (0 <= bitcnt <= 7):
        raise VerifyError("zhf1: trailing bytes after bitstream")
    if bitcnt > 0 and (bitbuf & ((1 << bitcnt) - 1)) != 0:
        raise VerifyError("zhf1: non-zero padding bits")
    return bytes(out)


def _rs_gf_verify(data: bytes, parity: bytes, num_stripes: int, rs_p: int) -> bool:
    if len(data) == 0 or num_stripes == 0:
        return num_stripes == 0
    exp = [0] * 512
    log = [0] * 256
    x = 1
    for i in range(255):
        exp[i] = x
        log[x] = i
        x <<= 1
        if x & 256:
            x ^= 0x11D
    for i in range(255, 512):
        exp[i] = exp[i - 255]
    rs_k = 200
    n = rs_k + rs_p
    for s in range(num_stripes):
        cw = [data[s + j * num_stripes] if s + j * num_stripes < len(data) else 0 for j in range(rs_k)]
        cw.extend(parity[s * rs_p:(s + 1) * rs_p])
        for i in range(rs_p):
            root = exp[i]
            val = 0
            for b in cw:
                val = (exp[log[val] + log[root]] if val and root else 0) ^ b
            if val != 0:
                return False
    return True


def _skip_tlv(data: bytes, start: int, limit: int, label: str) -> int:
    if start + 4 > limit:
        raise VerifyError(f"{label}: truncated TLV count")
    cnt = struct.unpack_from("<I", data, start)[0]
    pos = start + 4
    for _ in range(cnt):
        if pos + 8 > limit:
            raise VerifyError(f"{label}: truncated TLV entry")
        tag, elen = struct.unpack_from("<II", data, pos)
        pos += 8
        if pos + elen > limit:
            raise VerifyError(f"{label}: TLV entry out of bounds")
        if tag & 0x80000000:
            raise VerifyError(f"{label}: unknown critical extension tag {tag:#x}")
        pos += elen
    return pos


def verify_zp(data: bytes, path: str, allow_no_gnu_stack: bool = False, allow_no_aslr: bool = False) -> None:
    n = len(data)
    if n < 40:
        raise VerifyError("zp: file too small for 8-section ZPX1")
    foff = n - 28
    if data[foff + 24:foff + 28] != b"ZPE1":
        raise VerifyError("zp: missing ZPE1 EOF footer (legacy uncompressed ZPX1 unsupported)")
    check_off, tail_ext_off, total_size = struct.unpack_from("<QQQ", data, foff)
    if total_size != n or not (12 <= check_off <= tail_ext_off <= foff):
        raise VerifyError("zp: invalid ZPE1 footer offsets or total_size mismatch")
    if data[:4] != b"ZPX1":
        raise VerifyError("zp: bad ZPX1 magic")
    pos = 4
    if pos + 16 > check_off:
        raise VerifyError("zp: truncated meta header")
    abi_ver, target_id, flags, codec = struct.unpack_from("<IIII", data, pos)
    pos += 16
    if abi_ver != 1:
        raise VerifyError(f"zp: unsupported ABI version {abi_ver}")
    if target_id not in (0, 1, 2, 3):
        raise VerifyError(f"zp: unknown target_id {target_id}")
    if codec not in (0, 1):
        raise VerifyError(f"zp: unsupported codec {codec}")

    for label in ("pkg_name", "pkg_ver", "comp_ver"):
        if pos + 4 > check_off:
            raise VerifyError(f"zp: truncated {label} length")
        blen = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        if pos + blen > check_off:
            raise VerifyError(f"zp: truncated {label} body")
        pos += blen
    if pos + 16 > check_off:
        raise VerifyError("zp: truncated section lengths")
    iface_raw_len, iface_comp_len, data_raw_len, data_comp_len = struct.unpack_from("<IIII", data, pos)
    pos += 16

    iface_off = _skip_tlv(data, pos, check_off, "zp header ext")
    data_off = iface_off + iface_comp_len
    if data_off + data_comp_len != check_off:
        raise VerifyError("zp: section lengths do not match check_off")

    if check_off + 128 > tail_ext_off:
        raise VerifyError("zp: truncated ZXC1 checksum header")
    if data[check_off:check_off + 4] != b"ZXC1":
        raise VerifyError("zp: bad ZXC1 magic")
    stored_crc = struct.unpack_from("<I", data, check_off + 124)[0]
    actual_crc = zlib.crc32(data[check_off:check_off + 124]) & 0xFFFFFFFF
    if stored_crc != actual_crc:
        raise VerifyError("zp: ZXC1 header CRC-32 mismatch")
    hash_algo = struct.unpack_from("<I", data, check_off + 4)[0]
    int_hash = data[check_off + 8:check_off + 40]
    iface_hash = data[check_off + 40:check_off + 72]
    raw_hash = data[check_off + 72:check_off + 104]
    fec_algo = struct.unpack_from("<I", data, check_off + 104)[0]
    rec_pct, rs_k, rs_p, _rsv = struct.unpack_from("<BBBB", data, check_off + 108)
    num_stripes, protected_len, parity_len = struct.unpack_from("<III", data, check_off + 112)
    parity_off = check_off + 128
    if (hash_algo != 1 or fec_algo != 1 or not (1 <= rec_pct <= 10) or rs_k != 200
            or rs_p != rec_pct * 2 or protected_len != check_off
            or parity_len != num_stripes * rs_p or parity_off + parity_len != tail_ext_off):
        raise VerifyError("zp: invalid ZXC1 recovery metadata")
    if hashlib.sha256(data[:check_off]).digest() != int_hash:
        raise VerifyError("zp: integrity_sha256 mismatch")
    if not _rs_gf_verify(data[:check_off], data[parity_off:parity_off + parity_len], num_stripes, rs_p):
        raise VerifyError("zp: RS-GF256 parity syndrome mismatch")
    after_te = _skip_tlv(data, tail_ext_off, foff, "zp trailer ext")
    if after_te != foff:
        raise VerifyError("zp: trailing bytes in trailer extensions")

    iface_blob = data[iface_off:iface_off + iface_comp_len]
    iraw = _zhf1_decompress(iface_blob, iface_raw_len) if (codec == 1 and (flags & 16)) else iface_blob
    if hashlib.sha256(iraw).digest() != iface_hash:
        raise VerifyError("zp: interface_sha256 mismatch")
    if len(iraw) < 16 or iraw[:4] != b"ZXI1":
        raise VerifyError("zp: invalid ZXI1 interface table magic")

    data_blob = data[data_off:data_off + data_comp_len]
    draw = _zhf1_decompress(data_blob, data_raw_len) if codec == 1 else data_blob
    if hashlib.sha256(draw).digest() != raw_hash:
        raise VerifyError("zp: raw_data_sha256 mismatch")
    dpos = 0
    saw_chunk = False
    while dpos < len(draw):
        if dpos + 8 > len(draw):
            raise VerifyError("zp: truncated data chunk header")
        ctag, clen = struct.unpack_from("<II", draw, dpos)
        dpos += 8
        if dpos + clen > len(draw):
            raise VerifyError("zp: truncated data chunk body")
        cbytes = draw[dpos:dpos + clen]
        if ctag == 1:
            saw_chunk = True
            if len(cbytes) < 8 or cbytes[:4] != b"ZXB1" or struct.unpack_from("<I", cbytes, 4)[0] != 1:
                raise VerifyError("zp: invalid ZXB1 chunk")
        elif ctag == 2:
            saw_chunk = True
            verify_zxa1(cbytes, f"{path}[zxa1]")
        dpos += clen
    if not saw_chunk:
        raise VerifyError("zp: data section contains no ZXB1/ZXA1 chunk")


# =========================================================================
# Dispatch & CLI
# =========================================================================

def verify_bytes(data: bytes, path: str, allow_no_gnu_stack: bool = False, allow_no_aslr: bool = False) -> str:
    if len(data) < 4:
        raise VerifyError(f"file too small ({len(data)} bytes)")
    if data[:4] == b"\x7fELF":
        verify_elf64(data, path, allow_no_gnu_stack=allow_no_gnu_stack)
        e_type = struct.unpack_from("<H", data, 16)[0]
        kind = {1: "ELF64-obj", 2: "ELF64-exe", 3: "ELF64-so"}.get(e_type, "ELF64")
        return kind
    if data[:2] == b"MZ":
        verify_pe32_plus(data, path, allow_no_aslr=allow_no_aslr)
        pe_off = struct.unpack_from("<I", data, 0x3C)[0]
        chars = struct.unpack_from("<H", data, pe_off + 22)[0]
        return "PE32+-dll" if (chars & 0x2000) else "PE32+-exe"
    if struct.unpack_from("<I", data, 0)[0] == MACHO_MAGIC_64:
        verify_macho64(data, path)
        ft = struct.unpack_from("<I", data, 12)[0]
        return {1: "MachO64-obj", 2: "MachO64-exe", 6: "MachO64-dylib"}.get(ft, "MachO64")
    if len(data) >= 8 and data[:8] == b"!<arch>\n":
        verify_archive(data, path, allow_no_gnu_stack=allow_no_gnu_stack, allow_no_aslr=allow_no_aslr)
        return "archive"
    if data[:4] == b"ZPX1":
        verify_zp(data, path, allow_no_gnu_stack=allow_no_gnu_stack, allow_no_aslr=allow_no_aslr)
        return "zp"
    if data[:4] == b"ZXA1":
        verify_zxa1(data, path)
        return "zxa1"
    if len(data) >= 20 and struct.unpack_from("<H", data, 0)[0] == 0x8664:
        verify_coff_obj(data, path)
        return "COFF64-obj"
    raise VerifyError("unrecognized binary format")


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify Zynx PE/ELF/Mach-O/obj/archive/zp/zxa1 artifacts.")
    ap.add_argument("files", nargs="+", help="Binary files to verify")
    ap.add_argument("--allow-no-gnu-stack", action="store_true", help="Allow legacy ELF without PT_GNU_STACK")
    ap.add_argument("--allow-no-aslr", action="store_true", help="Allow legacy PE without DYNAMIC_BASE/.reloc")
    ap.add_argument("-q", "--quiet", action="store_true", help="Suppress per-file PASS lines")
    args = ap.parse_args()

    failed = 0
    for path in args.files:
        if not os.path.isfile(path):
            print(f"FAIL {path}: file not found", file=sys.stderr)
            failed += 1
            continue
        try:
            with open(path, "rb") as f:
                data = f.read()
            kind = verify_bytes(
                data,
                path,
                allow_no_gnu_stack=args.allow_no_gnu_stack,
                allow_no_aslr=args.allow_no_aslr,
            )
            if not args.quiet:
                print(f"PASS {kind:14s} {len(data):>10d} B  {path}")
        except VerifyError as e:
            print(f"FAIL {path}: {e}", file=sys.stderr)
            failed += 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
