#!/usr/bin/env python3
"""Minimal pure-Python DTS-to-DTB (FDT v17) compiler for Spike when `dtc` is absent.

Supports `dtc -O dtb -I dts` (stdin -> stdout) used internally by Spike.
"""

from __future__ import annotations

import re
import struct
import sys


def compile_dts_to_dtb(text: str) -> bytes:
    text = re.sub(r"/dts-v1/\s*;", "", text)
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    toks = re.findall(r'"[^"]*"|\{|\}|;|=|<[^>]*>|[^\s{};=]+', text)

    pos = [0]
    labels: dict[str, str] = {}
    phandle_refs: set[str] = set()

    def parse_node(path: str):
        props: list[tuple[str, list[str]]] = []
        children = []
        while pos[0] < len(toks) and toks[pos[0]] != "}":
            t = toks[pos[0]]
            if t == ";":
                pos[0] += 1
                continue
            lbl = None
            if t.endswith(":"):
                lbl = t[:-1]
                pos[0] += 1
                t = toks[pos[0]]
            if pos[0] + 1 < len(toks) and toks[pos[0] + 1] == "{":
                name = "" if t == "/" else t
                cpath = "/" if name == "" else (path.rstrip("/") + "/" + name)
                if lbl:
                    labels[lbl] = cpath
                pos[0] += 2
                node = parse_node(cpath)
                if pos[0] < len(toks) and toks[pos[0]] == "}":
                    pos[0] += 1
                if pos[0] < len(toks) and toks[pos[0]] == ";":
                    pos[0] += 1
                children.append((name, cpath, node))
            else:
                pname = t
                pos[0] += 1
                vals: list[str] = []
                if pos[0] < len(toks) and toks[pos[0]] == "=":
                    pos[0] += 1
                    while pos[0] < len(toks) and toks[pos[0]] != ";":
                        tok = toks[pos[0]]
                        vals.append(tok)
                        if tok.startswith("<") and tok.endswith(">"):
                            for cell in tok[1:-1].split():
                                if cell.startswith("&"):
                                    phandle_refs.add(cell[1:])
                        pos[0] += 1
                if pos[0] < len(toks) and toks[pos[0]] == ";":
                    pos[0] += 1
                props.append((pname, vals))
        return props, children

    root_props, root_children = parse_node("/")
    if len(root_children) != 1:
        raise ValueError(f"Expected single root '/' node, got {len(root_children)}")

    phandles: dict[str, int] = {}
    next_ph = 1
    for lbl in sorted(phandle_refs):
        if lbl in labels and labels[lbl] not in phandles:
            phandles[labels[lbl]] = next_ph
            next_ph += 1

    def inject_phandles(node_tuple) -> None:
        _, cpath, (props, children) = node_tuple
        if cpath in phandles and not any(pn == "phandle" for pn, _ in props):
            props.append(("phandle", [f"<{phandles[cpath]}>"]))
        for ch in children:
            inject_phandles(ch)

    inject_phandles(root_children[0])

    str_tab = bytearray()
    str_off: dict[str, int] = {}

    def get_str(name: str) -> int:
        if name not in str_off:
            str_off[name] = len(str_tab)
            str_tab.extend(name.encode("utf-8") + b"\x00")
        return str_off[name]

    struct_blk = bytearray()

    def emit_prop(pname: str, vals: list[str]) -> None:
        raw = bytearray()
        for v in vals:
            if v == ",":
                continue
            v = v.rstrip(",")
            if v.startswith('"') and v.endswith('"'):
                raw.extend(v[1:-1].encode("utf-8") + b"\x00")
            elif v.startswith("&"):
                raw.extend(labels[v[1:]].encode("utf-8") + b"\x00")
            elif v.startswith("<") and v.endswith(">"):
                for cell in v[1:-1].split():
                    if cell.startswith("&"):
                        raw.extend(struct.pack(">I", phandles[labels[cell[1:]]]))
                    else:
                        raw.extend(struct.pack(">I", int(cell, 0)))
        struct_blk.extend(struct.pack(">III", 3, len(raw), get_str(pname)))
        struct_blk.extend(raw + b"\x00" * ((-len(raw)) % 4))

    def emit_node(node_tuple) -> None:
        name, _, (props, children) = node_tuple
        nb = name.encode("utf-8") + b"\x00"
        struct_blk.extend(struct.pack(">I", 1) + nb + b"\x00" * ((-len(nb)) % 4))
        for pn, pv in props:
            emit_prop(pn, pv)
        for ch in children:
            emit_node(ch)
        struct_blk.extend(struct.pack(">I", 2))

    emit_node(root_children[0])
    struct_blk.extend(struct.pack(">I", 9))

    mem_rsv = struct.pack(">QQ", 0, 0)
    off_mem = 40
    off_dt = off_mem + len(mem_rsv)
    off_str = off_dt + len(struct_blk)
    tot = off_str + len(str_tab)
    hdr = struct.pack(
        ">IIIIIIIIII",
        0xD00DFEED,
        tot,
        off_dt,
        off_str,
        off_mem,
        17,
        16,
        0,
        len(str_tab),
        len(struct_blk),
    )
    return bytes(hdr + mem_rsv + struct_blk + str_tab)


def main() -> int:
    dts_text = sys.stdin.read()
    sys.stdout.buffer.write(compile_dts_to_dtb(dts_text))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
