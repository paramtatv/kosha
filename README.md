# कोषDB (KoshaDB) — A Postgres-Inspired Relational Database Built Entirely in Sanskrit (Sassembly)

**कोषDB (`KoshaDB`)** is a native 64-bit RISC-V (`RV64I`) relational database engine written in pure **Sassembly** — implementing PostgreSQL's core storage and concurrency architecture directly in Devanagari assembly using Pāṇinian Kāraka sigils (`म्`, `न`, `त्`, `य्`).

It compiles via `SadhanaAssembler` into a **~15 KB genuine ELF64 binary (`7f 45 4c 46`)** with zero C/Rust runtime dependencies and executes natively on `YantraMachine`.

---

## Postgres Architecture → KoshaDB Mapping

| PostgreSQL Concept | KoshaDB (Sanskrit) | Implementation in Sassembly (`src/`) |
|---|---|---|
| **Heap Page** (`8 KB` blocks) | `पृष्ठकोषः` (`4 KB` page) | 64-byte fixed MVCC tuples (`mvcc.sas`) |
| **MVCC Tuple Header** (`xmin`/`xmax`) | `सृष्टिलेनदेन` / `नाशलेनदेन` | Copy-on-write `UPDATE` & version visibility (`दृश्यपरीक्षा`) |
| **`pg_xact` / CLOG** | `लेनदेनस्थितिः` | Per-tx status (`ACTIVE=1`, `COMMITTED=2`, `ABORTED=3`) |
| **Write-Ahead Log (WAL)** | `अग्रलेखः` (`32 B`/entry) | Monotonic LSN logged *before* heap mutations (`wal.sas`) |
| **Transactions** (`BEGIN`/`COMMIT`/`ROLLBACK`) | `आरम्भः` / `स्थिरीकरणम्` / `प्रत्यावर्तनम्` | **O(1) instant ROLLBACK** + automatic deleted-row resurrection |
| **`VACUUM`** | `शोधनम्` | In-place dead-tuple compaction & heap-slot reclamation |
| **`SELECT` / `WHERE` / `COUNT` / `SUM`** | `अन्वेषणम्` / `समूहगणना` | Filtered scans & register-level aggregates (`mvcc.sas`) |
| **`psql` / SQL** | **SSQL (`संस्कृत-पृच्छा`)** | Compiles `.ssql` scripts & REPL queries straight to ELF64 (`tools/kosha_repl.py`) |

---

## 64-Byte MVCC Tuple Layout (`पृष्ठकोषः + slot << 6`)

```text
Offset  0..7   (8B) : id    (प्राथमिककुञ्जी — Primary Key, uint64)
Offset  8..15  (8B) : xmin  (सृष्टिलेनदेन — Creating txid)
Offset 16..23  (8B) : xmax  (नाशलेनदेन — Deleting/Updating txid, 0 = live)
Offset 24..31  (8B) : val1  (मानम्१ — Integer column 1, e.g. salary / balance)
Offset 32..39  (8B) : val2  (मानम्२ — Integer column 2, e.g. dept_id)
Offset 40..63 (24B) : name  (नाम — Null-terminated UTF-8 Devanagari/ASCII string)
```

---

## Project Structure

```text
kosha_db/
├── src/
│   ├── io.sas                 # Pure RV64I UART I/O & powers-of-10 decimal printer
│   ├── wal.sas                # Write-Ahead Log (अग्रलेखः), pg_xact CLOG, BEGIN/COMMIT/ROLLBACK
│   ├── mvcc.sas               # MVCC visibility, INSERT/UPDATE/DELETE/SELECT/COUNT/SUM/VACUUM
│   ├── main_demo.sas          # End-to-end transactional workload demo
│   └── data_layout.sas        # Generated data section (4KB Heap, 2KB WAL, 512B CLOG, 1KB Stack)
├── build/
│   ├── kosha_db_full.sas      # Linked single-file pure Sassembly engine
│   └── kosha_db.elf           # Compiled 15 KB native 64-bit RISC-V ELF64 binary
├── tools/
│   ├── link_and_run.py        # Modular Sassembly linker + Sadhana compiler + Yantra runner
│   └── kosha_repl.py          # Sanskrit SQL (SSQL) compiler & interactive psql-style REPL
├── examples/
│   └── company_payroll.ssql   # Sample Sanskrit SQL script
└── tests/
    └── test_kosha_db.py       # Automated MVCC, Rollback, Aggregate, VACUUM & MCP test suite
```

---

## Quickstart

### 1. Build, Assemble ELF64 & Run Full Engine Demo
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/link_and_run.py
```

### 2. Run a Sanskrit SQL (`.ssql`) Script
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/kosha_repl.py examples/company_payroll.ssql
```

### 3. Launch Interactive `kosha=#` SQL Shell
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/kosha_repl.py
```

### 4. Run Automated Integration Tests
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tests/test_kosha_db.py
```

---

## Sanskrit SQL (SSQL) Quick Reference

| Sanskrit SQL | Postgres Alias | Example |
|---|---|---|
| `आरम्भः` | `BEGIN` | `आरम्भः` |
| `निवेशः` | `INSERT` | `निवेशः 101 पाणिनि 25000 1` |
| `संशोधनम्` | `UPDATE` | `संशोधनम् 102 26500` |
| `उन्मूलनम्` | `DELETE` | `उन्मूलनम् 101` |
| `स्थिरीकरणम्` | `COMMIT` | `स्थिरीकरणम्` |
| `प्रत्यावर्तनम्` | `ROLLBACK` | `प्रत्यावर्तनम्` |
| `अन्वेषणम्` | `SELECT` | `अन्वेषणम् >= 24000` |
| `गणना` | `COUNT` / `SUM` | `गणना` |
| `शोधनम्` | `VACUUM` | `शोधनम्` |
| `स्थितिः` | `WAL` / `STAT` | `स्थितिः` |
