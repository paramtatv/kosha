#!/usr/bin/env python3
"""
KoshaDB Linker, Compiler & Verification Runner.
Links modular pure-Sassembly engine files (src/*.sas) into build/kosha_db_full.sas,
compiles to a native 64-bit RISC-V ELF64 binary (build/kosha_db.elf) via SadhanaAssembler,
and verifies execution on YantraMachine + verify_sassembly MCP handler.
"""
import asyncio
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, "src")
BUILD_DIR = os.path.join(ROOT, "build")
os.makedirs(BUILD_DIR, exist_ok=True)

DEVA_DIGITS = str.maketrans("0123456789", "०१२३४५६७८९")

def to_deva(n: int) -> str:
    return str(n).translate(DEVA_DIGITS)

def bytes_directive(raw: bytes) -> str:
    """Emit pure Devanagari ॥ अष्टकाः ... ॥ lines for arbitrary UTF-8 or binary bytes."""
    lines = []
    chunk = 24
    for i in range(0, len(raw), chunk):
        part = raw[i:i + chunk]
        nums = " ".join(to_deva(b) for b in part)
        lines.append(f"॥ अष्टकाः {nums} ॥")
    return "\n".join(lines)

def u64_table_directive(values: list[int]) -> str:
    raw = b"".join(struct.pack("<Q", v) for v in values)
    return bytes_directive(raw)

def string_label(label: str, text: str) -> str:
    return f"{label}ॱॱ\n{bytes_directive(text.encode('utf-8') + b'\x00')}\n"

def generate_data_layout(extra_strings: dict[str, str] | None = None) -> str:
    parts = [
        "॰ ============================================================================",
        "॰ कोषDB (KoshaDB) — Aligned Data Section, Heap Page, WAL, pg_xact & Stack",
        "॰ ============================================================================",
        "॥ कोष्ठकम् ॱदत्त ॥",
        "",
        "॰ 8-byte aligned powers of 10 table for pure RV64I decimal output",
        "दशघाताःॱॱ",
        u64_table_directive([1000000, 100000, 10000, 1000, 100, 10, 1, 0]),
        "",
        "॰ 64-byte DB engine control state (tuple_count, cur_txid, next_txid, wal_lsn, ...)",
        "कोषस्थितिःॱॱ",
        bytes_directive(bytes(64)),
        "",
        "॰ 512-byte Postgres-style pg_xact CLOG (64 txids x 8 bytes)",
        "लेनदेनस्थितिःॱॱ",
        bytes_directive(bytes(512)),
        "",
        "॰ 2048-byte Write-Ahead Log (अग्रलेखः: 64 records x 32 bytes)",
        "अग्रलेखःॱॱ",
        bytes_directive(bytes(2048)),
        "",
        "॰ 4096-byte Postgres-style Heap Page (पृष्ठकोषः: 64 MVCC tuples x 64 bytes)",
        "पृष्ठकोषःॱॱ",
        bytes_directive(bytes(4096)),
        "",
        "॰ 1024-byte Call Stack (स्तूपक्षेत्रम् -> स्तूपतलम्)",
        "स्तूपक्षेत्रम्ॱॱ",
        bytes_directive(bytes(1024)),
        "स्तूपतलम्ॱॱ",
        bytes_directive(bytes(8)),
        "",
    ]

    ui_strings = {
        "कोषशीर्षकम्": "=== कोषDB (KoshaDB) — Sanskrit Relational Engine (RV64I) ===\n",
        "तालिकाशीर्षम्": "ID | नाम | मानम्१ | मानम्२ | XMIN\n",
        "स्तम्भविभाजकः": " | ",
        "गणनापाठः": "COUNT: ",
        "योगपाठः": "  |  SUM(मानम्१): ",
        "शोधनपाठः": "VACUUM (शोधनम्) — Reclaimed dead tuples: ",
        "स्थितिपाठः": "WAL LSN: ",
        "कोष्ठकपाठः": "  |  Heap Slots: ",
        "लेनदेनपाठः": "  |  Tx Issued: ",
        "चरण१पाठः": "\n[TX1 COMMIT] SELECT * FROM कर्मकरः;\n",
        "चरण२पाठः": "\n[TX2 UPDATE + TX3 ROLLBACK + TX4 DELETE] SELECT * WHERE मानम्१ >= 12000;\n",
        "चरण३पाठः": "\n[AGGREGATE] SELECT COUNT(*), SUM(मानम्१) FROM कर्मकरः;\n",
        "चरण४पाठः": "\n[PG_STAT + VACUUM] Compacting dead MVCC tuples:\n",
        "नाम१": "अर्जुन",
        "नाम२": "चाणक्य",
        "नाम३": "आर्यभट",
        "नाम४": "गार्गी",
        "नाम५": "माया",
    }
    if extra_strings:
        ui_strings.update(extra_strings)

    for lbl, txt in ui_strings.items():
        parts.append(string_label(lbl, txt))

    return "\n".join(parts)

def link_kosha_db(main_sas: str | None = None, extra_strings: dict[str, str] | None = None) -> str:
    if main_sas is None:
        with open(os.path.join(SRC_DIR, "main_demo.sas"), "r", encoding="utf-8") as f:
            main_sas = f.read()

    modules = []
    for mod in ("io.sas", "wal.sas", "mvcc.sas"):
        with open(os.path.join(SRC_DIR, mod), "r", encoding="utf-8") as f:
            modules.append(f.read())

    data_sas = generate_data_layout(extra_strings)
    # Save standalone data_layout.sas for inspection
    if extra_strings is None:
        with open(os.path.join(SRC_DIR, "data_layout.sas"), "w", encoding="utf-8") as f:
            f.write(data_sas)

    return "\n\n".join([main_sas] + modules + [data_sas])

def main():
    from sanskrit.sadhana import SadhanaAssembler
    from sanskrit.yantra import YantraMachine
    from sanskrit.mcp_server import handle_call_tool

    full_sas = link_kosha_db()
    sas_out = os.path.join(BUILD_DIR, "kosha_db_full.sas")
    elf_out = os.path.join(BUILD_DIR, "kosha_db.elf")

    with open(sas_out, "w", encoding="utf-8") as f:
        f.write(full_sas)

    asm = SadhanaAssembler()
    res = asm.assemble(full_sas)
    if not res["success"]:
        print("ASSEMBLY FAILED:\n", res["errors"], file=sys.stderr)
        sys.exit(1)

    elf = res["elf"]
    with open(elf_out, "wb") as f:
        f.write(elf)

    print(f"Assembled OK -> {elf_out} ({len(elf)} bytes, header: {elf[:4].hex(' ')})")

    vm = YantraMachine()
    run_res = vm.execute(elf, budget=100000, host_mode=False)
    print(f"Execution Code: {run_res['code']} | Halt: {run_res['halt_reason']}\n")
    print(run_res["output"])

    # Also verify through official MCP tool verify_sassembly!
    mcp_res = asyncio.run(handle_call_tool("verify_sassembly", {"code": full_sas, "kind": "boot-proof"}))
    if not mcp_res[0].text.startswith("Assembled OK. Ran OK."):
        print("MCP verify_sassembly FAILED:\n", mcp_res[0].text, file=sys.stderr)
        sys.exit(1)
    print("✓ Verified cleanly through official MCP verify_sassembly!")

if __name__ == "__main__":
    main()
