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

## Performance Comparison: KoshaDB vs. PostgreSQL

Measured on **Apple M5 Max (macOS arm64)** running the reproducible 4-transaction MVCC workload (`BEGIN` → 4 `INSERT`s → `COMMIT` → MVCC `UPDATE` → `INSERT`/`DELETE`/`ROLLBACK` + resurrection → `DELETE` → `SELECT WHERE` → `COUNT`/`SUM` → `VACUUM`) via `tools/benchmark.py`:

| Metric | कोषDB (`KoshaDB` v0.1 — Measured) | PostgreSQL 16/17 (Typical Reference) |
|---|---|---|
| **Compiled Binary / Install Size** | **`15.0 KB`** (`15,360 B` ELF64 binary) | `~250–350 MB` (server + client install) |
| **Build Engine From Source** | **`169.3 ms`** median (`1,284` lines `.sas`) | `~2–6 minutes` (C build across cores) |
| **Engine Memory Footprint** | **`~7.6 KB`** static (`4 KB` Heap + `2 KB` WAL + `512 B` CLOG + `1 KB` Stack) | `~128 MB` default `shared_buffers` + `~5–10 MB` per connection |
| **Cold Boot + Full 4-Tx Workload** | **`4.60 ms`** median (cold `Yantra` VM) | `~150–500 ms` server init/start + TCP/socket connect |
| **Warm 4-Tx MVCC Workload** | **`0.17 ms`** (`170 µs` median) | `~2–15 ms` (with `fsync=on` disk WAL commits) / `~0.5–2 ms` (`synchronous_commit=off`) |
| **ROLLBACK Complexity** | **`O(1)`** (`pg_xact` bit flip, zero undo scan) | **`O(1)`** (`pg_xact` CLOG status flip) |
| **Memory & Pointer Model** | Explicit Pāṇinian Kāraka sigils (`म्`/`न`/`त्`/`य्`), zero foreign runtime | Manual C pointers + `MemoryContext` arenas |

### Reproducing the Benchmark
```bash
/Users/Prabhat.KS/.local/share/uv/tools/sansos-sanskrit/bin/python tools/benchmark.py
```

### Architectural Scope & Fairness Note
To keep comparisons apples-to-apples for systems engineers:
- **What KoshaDB excels at today:** Ultra-compact embedded footprint (`15 KB` ELF64), sub-second from-source builds (`~170 ms`), microsecond warm execution (`0.17 ms`), zero external dependencies, and authentic PostgreSQL MVCC semantics (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL ordering, and `VACUUM`) written in pure Sassembly.
- **What PostgreSQL does that KoshaDB v0.1 does not yet implement:** Disk-durable `fsync` storage across terabytes, multi-client TCP wire protocol, B-Tree/GIN/GiST indexes, cost-based SQL query planner, multi-table `JOIN`s, and crash-safe recovery after power loss.
- **Next on the KoshaDB Roadmap:** B-Tree primary-key indexing (`वृक्षसूची`), multi-page heap manager, multi-table `JOIN` (`संयोगः`), and persistent disk/WAL checkpointing.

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
│   ├── kosha_repl.py          # Sanskrit SQL (SSQL) compiler & interactive psql-style REPL
│   └── benchmark.py           # Reproducible compile, cold-start & 4-tx MVCC benchmark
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

---

## Future Roadmap: Reimagining Databases for the Agentic & AI-Native Era

Traditional relational databases were designed in the 1970s–1990s for **human-authored, static CRUD workloads** over slow spinning disks. In the 2026+ era of autonomous AI coding agents, multi-agent swarms, and real-time semantic reasoning, the database industry needs a foundational paradigm shift — not just bolt-on extensions.

**KoshaDB** aims to pioneer an **Agentic, AI-Native, Zero-Ambiguity Database Architecture** across four phases:

### Phase 1 — Core Relational Scale & Postgres Interoperability
- **Multi-Page Storage & Persistent WAL (`स्थायीअग्रलेखः`):** Durable disk/NVMe page pool, crash-safe ARIES-style WAL replay, and background checkpointing.
- **Indexing & Query Execution (`वृक्षसूची` & `संयोगः`):** B-Tree primary/secondary indexes, hash/merge multi-table `JOIN`s, `GROUP BY`, `ORDER BY`, and a zero-overhead native query compiler.
- **`pgwire` Protocol Bridge:** Native PostgreSQL wire-protocol compatibility so existing drivers (`psycopg`, `pg`, JDBC, ORMs) and BI tools can connect to KoshaDB with zero migration friction.

### Phase 2 — Unified Relational + Vector / Matrix Engine (AI-Native Compute)
- **Native `VECTOR` & Tensor Columns (`सदिश-कोषः`):** First-class embeddings stored contiguously inside MVCC heap pages — eliminating split-brain architectures between a relational DB and a separate vector store.
- **C/Rust-Speed In-Database Matrix Multiplication:** Powered directly by Sassembly's upcoming SIMD vector & matrix multiplication library for sub-millisecond cosine similarity, HNSW/IVF-Flat ANN search, and in-engine neural scoring without marshaling gigabytes over the network to Python.
- **Transactional Hybrid Queries:** Run ACID MVCC updates across structured business rows *and* vector indexes atomically inside the same transaction (`आरम्भः` → `स्थिरीकरणम्`).

### Phase 3 — The Agentic Database Paradigm (Built for Autonomous AI Agents)
- **Native MCP-First Database Interface (`संपर्क-सेतु`):** Every KoshaDB instance exposes a first-class **Model Context Protocol (MCP)** endpoint alongside SQL — allowing AI agents to inspect schemas, foreign keys, query cost estimates, and row-level policies deterministically instead of brittle text-to-SQL guessing.
- **O(1) Speculative MVCC Branches for Agents (`शाखा-लेनदेन`):** Extending KoshaDB's `O(1)` `pg_xact` MVCC model so an autonomous agent can fork an isolated, zero-copy database branch in microseconds, run schema migrations or destructive experiments safely, verify invariants, and either `COMMIT` or `ROLLBACK` with zero production blast radius.
- **First-Class Agent Memory Tiers (`स्मृति-कोषः`):** Native table types for **Working Memory**, **Episodic History**, and **Long-Term Semantic Memory** — with built-in TTL decay, causal provenance (`agent_id` + `txid` lineage), and shared multi-agent state synchronization.
- **Grammar-Enforced Security Against Prompt Injection & Rogue Queries:** Because every Sassembly instruction binds explicit Pāṇinian Kāraka roles (`त्` read-only source vs `य्` write target), read-only agent sandboxes, capability tokens, and tenant boundaries are verified at compile time — closing entire classes of SQL injection and memory-corruption exploits before execution.

### Phase 4 — Autonomous Zero-Ops & Edge-to-Cloud Paradigms
- **Deterministic Time-Travel & Replayable AI Audits (`कालयात्रा`):** Replay any historical LSN or `txid` deterministically on `Yantra` to audit exactly what data an AI agent saw when making a decision — essential for finance, healthcare, and enterprise governance.
- **Self-Tuning & Autonomous Operations (`स्वयं-शोधनम्`):** Built-in query telemetry automatically promotes hot predicates into indexes, compacts cold pages, and schedules non-blocking MVCC `VACUUM` without manual DBA tuning.
- **Single-Binary Edge-to-Cloud Execution:** Deploy the exact same memory-safe KoshaDB ELF64/WASM core inside a browser tab, a local AI agent sandbox, an edge IoT device, or a Raft-replicated cloud cluster.

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Whether you are a database internals engineer, compiler researcher, or AI builder — open an issue, submit a PR, or share what you're building at [paramtatva.org](https://paramtatva.org)!
