#!/usr/bin/env python3
"""
कोषDB (KoshaDB) — Sanskrit SQL (SSQL) Compiler & Interactive REPL.
Compiles Sanskrit SQL / Postgres-like commands directly into RV64I Sassembly,
links with KoshaDB's native engine (io.sas, wal.sas, mvcc.sas), assembles an
ELF64 binary via SadhanaAssembler, and executes it on YantraMachine.

Usage:
  python tools/kosha_repl.py examples/company_payroll.ssql   # Run an .ssql script
  python tools/kosha_repl.py                                  # Interactive REPL
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))

from link_and_run import link_kosha_db, to_deva

def emit_load_imm(reg: str, val: int) -> list[str]:
    """Emit pure RV64I instructions (all immediates 0..2047) to load any 32-bit unsigned int."""
    if val < 0:
        raise ValueError(f"Negative integer not supported: {val}")
    if val <= 2047:
        return [f"योगः {reg}म् शून्यःन {to_deva(val)}न ।"]
    hi = val // 4096
    lo = val % 4096
    ins = [f"उपरिभारः {reg}म् {to_deva(hi)}न ।"]
    if lo > 2047:
        half = lo // 2
        rem = lo - half
        ins.append(f"योगः {reg}म् {reg}न {to_deva(half)}न ।")
        ins.append(f"योगः {reg}म् {reg}न {to_deva(rem)}न ।")
    elif lo > 0:
        ins.append(f"योगः {reg}म् {reg}न {to_deva(lo)}न ।")
    return ins

def compile_ssql(script_text: str) -> tuple[str, dict[str, str]]:
    """Compile SSQL lines into a Sassembly main body + extra UTF-8 string table."""
    code = [
        "॰ Auto-compiled from Sanskrit SQL (SSQL) by KoshaDB",
        "उपरिभारः क्षणिक०म् ०षोड्१००००न ।",
        "स्थानसापेक्षयोगः स्तूपसूचकःम् स्तूपतलम्ॱउपरिन ।",
        "योगः स्तूपसूचकःम् स्तूपसूचकःन स्तूपतलम्ॱअधःन ।",
        "लङ्घनम् पुनःस्थानम्म् कोषआरम्भःय् ।",
        "स्थानसापेक्षयोगः अर्थ०म् कोषशीर्षकम्ॱउपरिन ।",
        "योगः अर्थ०म् अर्थ०न कोषशीर्षकम्ॱअधःन ।",
        "लङ्घनम् पुनःस्थानम्म् मुद्रणपाठःय् ।",
    ]
    extra_strings: dict[str, str] = {}
    str_counter = 0

    def intern_str(text: str) -> str:
        nonlocal str_counter
        str_counter += 1
        lbl = f"पृच्छापाठ{to_deva(str_counter)}"
        extra_strings[lbl] = text
        return lbl

    for raw_line in script_text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("--") or line.startswith("#") or line.startswith("॰"):
            continue
        line = line.rstrip(";।").strip()
        tokens = line.split()
        if not tokens:
            continue
        cmd = tokens[0].upper()

        if cmd in ("BEGIN", "आरम्भः"):
            code.append("लङ्घनम् पुनःस्थानम्म् लेनदेनआरम्भःय् ।")
        elif cmd in ("COMMIT", "स्थिरीकरणम्"):
            code.append("लङ्घनम् पुनःस्थानम्म् लेनदेनस्थिरीकरणम्य् ।")
        elif cmd in ("ROLLBACK", "प्रत्यावर्तनम्"):
            code.append("लङ्घनम् पुनःस्थानम्म् लेनदेनप्रत्यावर्तनम्य् ।")
        elif cmd in ("INSERT", "निवेशः"):
            # INSERT <id> <name> <val1> <val2>
            if len(tokens) < 5:
                raise ValueError(f"INSERT syntax: निवेशः <id> <name> <val1> <val2>  (got: {line})")
            rid = int(tokens[1])
            name = tokens[2].strip("'\"")
            val1 = int(tokens[3])
            val2 = int(tokens[4])
            lbl = intern_str(name)
            code += emit_load_imm("अर्थ०", rid)
            code += emit_load_imm("अर्थ१", val1)
            code += emit_load_imm("अर्थ२", val2)
            code.append(f"स्थानसापेक्षयोगः अर्थ३म् {lbl}ॱउपरिन ।")
            code.append(f"योगः अर्थ३म् अर्थ३न {lbl}ॱअधःन ।")
            code.append("लङ्घनम् पुनःस्थानम्म् निवेशःय् ।")
        elif cmd in ("UPDATE", "संशोधनम्"):
            # UPDATE <id> [SET] <new_val1>
            nums = [t for t in tokens[1:] if t.upper() not in ("SET", "मानम्१", "=")]
            if len(nums) < 2:
                raise ValueError(f"UPDATE syntax: संशोधनम् <id> <new_val1>  (got: {line})")
            rid, new_val = int(nums[0]), int(nums[1])
            code += emit_load_imm("अर्थ०", rid)
            code += emit_load_imm("अर्थ१", new_val)
            code.append("लङ्घनम् पुनःस्थानम्म् संशोधनम्य् ।")
        elif cmd in ("DELETE", "उन्मूलनम्"):
            # DELETE [WHERE] <id>
            nums = [t for t in tokens[1:] if t.upper() not in ("WHERE", "ID", "=")]
            if not nums:
                raise ValueError(f"DELETE syntax: उन्मूलनम् <id>  (got: {line})")
            rid = int(nums[0])
            code += emit_load_imm("अर्थ०", rid)
            code.append("लङ्घनम् पुनःस्थानम्म् उन्मूलनम्य् ।")
        elif cmd in ("SELECT", "अन्वेषणम्"):
            # SELECT *  |  SELECT WHERE >= 12000  |  अन्वेषणम् >= 12000
            m = re.search(r">=\s*(\d+)", line)
            thresh = int(m.group(1)) if m else 0
            hdr = intern_str(f"\n> {line}\n")
            code.append(f"स्थानसापेक्षयोगः अर्थ०म् {hdr}ॱउपरिन ।")
            code.append(f"योगः अर्थ०म् अर्थ०न {hdr}ॱअधःन ।")
            code.append("लङ्घनम् पुनःस्थानम्म् मुद्रणपाठःय् ।")
            code += emit_load_imm("अर्थ०", thresh)
            code.append("लङ्घनम् पुनःस्थानम्म् अन्वेषणम्य् ।")
        elif cmd in ("AGGREGATE", "COUNT", "SUM", "गणना", "समूहगणना"):
            hdr = intern_str(f"\n> {line}\n")
            code.append(f"स्थानसापेक्षयोगः अर्थ०म् {hdr}ॱउपरिन ।")
            code.append(f"योगः अर्थ०म् अर्थ०न {hdr}ॱअधःन ।")
            code.append("लङ्घनम् पुनःस्थानम्म् मुद्रणपाठःय् ।")
            code.append("लङ्घनम् पुनःस्थानम्म् समूहगणनाय् ।")
        elif cmd in ("VACUUM", "शोधनम्"):
            code.append("लङ्घनम् पुनःस्थानम्म् शोधनम्य् ।")
        elif cmd in ("STAT", "STATS", "WAL", "स्थितिः"):
            code.append("लङ्घनम् पुनःस्थानम्म् अग्रलेखस्थितिःय् ।")
        else:
            raise ValueError(f"Unknown SSQL command: {line}")

    # Clean exit
    code += [
        "उपरिभारः क्षणिक४म् ०षोड्१००न ।",
        "उपरिभारः क्षणिक५म् ०षोड्५न ।",
        "योगः क्षणिक५म् क्षणिक५न ०षोड्५५५न ।",
        "निधानम्ॱअ३२ क्षणिक४य् ०न क्षणिक५न ।",
        "समाप्तिचक्रम्ॱॱ",
        "लङ्घनम् शून्यःम् समाप्तिचक्रम्य् ।",
    ]
    return "\n".join(code), extra_strings

def execute_ssql(script_text: str) -> tuple[str, bytes]:
    from sanskrit.sadhana import SadhanaAssembler
    from sanskrit.yantra import YantraMachine

    main_sas, extra = compile_ssql(script_text)
    full_sas = link_kosha_db(main_sas=main_sas, extra_strings=extra)
    asm = SadhanaAssembler()
    res = asm.assemble(full_sas)
    if not res["success"]:
        raise RuntimeError(f"Sadhana Assembly Failed:\n{res['errors']}")
    vm = YantraMachine()
    run = vm.execute(res["elf"], budget=100000, host_mode=False)
    if run["code"] != 0:
        raise RuntimeError(f"Yantra Execution Failed ({run['code']}): {run['halt_reason']}\n{run['output']}")
    return run["output"], res["elf"]

def main():
    if len(sys.argv) > 1:
        with open(sys.argv[1], "r", encoding="utf-8") as f:
            script = f.read()
        out, elf = execute_ssql(script)
        print(out)
        print(f"[Compiled native RV64 ELF64: {len(elf)} bytes | Header: {elf[:4].hex(' ')}]")
        return

    print("कोषDB (KoshaDB) Interactive Sanskrit SQL Shell")
    print("Commands: आरम्भः/BEGIN, निवेशः/INSERT <id> <name> <v1> <v2>, संशोधनम्/UPDATE <id> <v1>,")
    print("          उन्मूलनम्/DELETE <id>, स्थिरीकरणम्/COMMIT, प्रत्यावर्तनम्/ROLLBACK,")
    print("          अन्वेषणम्/SELECT [>= n], गणना/SUM, शोधनम्/VACUUM, स्थितिः/WAL, RUN, QUIT")
    history: list[str] = []
    while True:
        try:
            line = input("kosha=# ").strip()
        except EOFError:
            break
        if not line:
            continue
        if line.upper() in ("QUIT", "EXIT", "\\Q"):
            break
        if line.upper() == "RUN":
            try:
                out, elf = execute_ssql("\n".join(history))
                print(out)
                print(f"[ELF64: {len(elf)} bytes]")
            except Exception as e:
                print(f"Error: {e}")
            continue
        history.append(line)
        # Auto-run on read/diagnostic commands for instant Postgres psql feel!
        first = line.split()[0].upper()
        if first in ("SELECT", "अन्वेषणम्", "COUNT", "SUM", "गणना", "VACUUM", "शोधनम्", "STAT", "WAL", "स्थितिः"):
            try:
                out, _ = execute_ssql("\n".join(history))
                print(out)
            except Exception as e:
                print(f"Error: {e}")
                history.pop()

if __name__ == "__main__":
    main()
