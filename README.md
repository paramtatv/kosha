# कोषDB (KoshaDB) v0.2 — A Postgres-Inspired Relational Database Built 100% in Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** relational database engine — **zero Python, zero C, zero Rust runtime code, zero emulator**.

With **v0.2**, KoshaDB upgrades to **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)** high-level Sanskrit (`.t1`):
- Compiled by the self-hosting native Stage 1 compiler (`sassembly-build`) into a **`14.6 KB` (`14,998 B`) RISC-V ELF64 binary**.
- Translated ahead-of-time (`anuvada`) and executed directly as a **native Apple Silicon `Mach-O 64-bit arm64` binary (`339 KB`)** via `sassembly-run` — **no emulator**.
- **Real cross-process SSD persistence** via capability-granted file I/O (`YANTRA_FILES=./data` → file `कोषदत्तम्`), automatically reloading committed MVCC tables, `pg_xact` CLOG, and WAL LSN across cold OS process restarts.
- **Built-in Sassembly `v1.2.1` memory & bounds safety** — every array read/write and capability path is enforced at runtime with named refusals (`0x355`/`0x359`/`0x35d`; `..` and symlink escapes refused).

The original **T0 pure RV64I `.sas`** modular core (`src/*.sas`, including the native UTF-8 SSQL parser) also remains in the repository via `make build-t0` / `make run-t0` / `make query`.

---

## Postgres Architecture → KoshaDB Mapping

| PostgreSQL Concept | KoshaDB (Sanskrit `.t1` & `.sas`) | Implementation |
|---|---|---|
| **MVCC Heap Table** | `कुञ्जी`, `सृष्टिः` (`xmin`), `नाशः` (`xmax`), `मानम्१`, `मानम्२` | Copy-on-write `UPDATE` & snapshot visibility (`दृश्यता`) in `src/kosha.t1` |
| **`pg_xact` / CLOG** | `लेनदेनस्थितिः` | Per-tx status (`ACTIVE=1`, `COMMITTED=2`, `ABORTED=3`) |
| **Write-Ahead Log (WAL)** | `अग्रलेखक्रमः` (monotonic LSN) | Every mutation advances WAL LSN before committing |
| **Transactions** (`BEGIN`/`COMMIT`/`ROLLBACK`) | `आरम्भः` / `स्थिरीकरणम्` / `प्रत्यावर्तनम्` | **`O(1)` instant ROLLBACK** + automatic deleted-row resurrection |
| **`VACUUM`** | `शोधनम्` | In-place dead-tuple compaction & slot reclamation (`6 → 3` slots) |
| **`SELECT WHERE` / `COUNT` / `SUM`** | `अन्वेषणम्` / `समूहगणना` | Filtered scans & aggregates (`योगफलम्`, `पङ्क्तिगणः`) |
| **Single-File Disk Persistence** | `कोषरक्षणम्` / `कोषपुनर्प्राप्तिः` | Real capability-granted SSD file (`YANTRA_FILES` → `कोषदत्तम्`, 192B → 240B across restarts) |
| **Native UTF-8 SSQL Parser (T0)** | `पृच्छाविश्लेषकः` | Pure RV64I SSQL & decimal parser (`src/parser.sas`, via `make query`) |

---

## Performance Comparison: KoshaDB v0.2 (Native arm64 + SSD) vs. SQLite3 & PostgreSQL

Measured as **full cold OS processes with real SSD disk writes** via `make bench` on **Apple M5 Max (Darwin arm64)** running the 4-transaction MVCC + `O(1)` Rollback + Delete + Aggregate + `VACUUM` + disk persistence workload:

| Metric | कोषDB (`KoshaDB` v0.2 Native arm64 — **Measured**) | SQLite3 Disk-Backed (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Source / ELF64 / Native Binary** | **`471` lines `.t1` → `14.6 KB` ELF64 → `339 KB` Mach-O arm64** | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.17 s`** (native Stage 1 `sassembly-build`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process + 4-Tx + SSD Write** | **`6.0 ms`** avg (`0.12 s` / 20 runs, direct `image.native`) | **`12.0 ms`** avg (`0.24 s` / 20 runs, disk `sqlite3` — **`2.0×`** faster) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.08 MB`** (`1.50 MB` peak footprint) | **`3.16 MB`** (`1.86 MB` peak footprint — **`34%`** less RAM) | `~128 MB` default `shared_buffers` |
| **ROLLBACK Complexity** | **`O(1)`** (`pg_xact` status flip, zero undo scan) | Rollback journal / WAL undo | **`O(1)`** (`pg_xact` CLOG flip) |
| **Language & Safety Model** | **100% Pure Sassembly `v1.2.1`** (bounds + capability checked) | Manual C pointers | Manual C pointers + `MemoryContext` |

### Reproducing the Native Benchmark
```bash
make test   # Verifies ELF64, Run 1 MVCC + VACUUM + 192B SSD write, Run 2 cold reload + TX 5 + 240B write
make bench  # Side-by-side KoshaDB v0.2 native arm64 vs disk-backed sqlite3
```

### Architectural Scope & Fairness Note
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` is a POSIX `sh` wrapper that computes `shasum` on the ELF and checks the translation cache (~`80 ms` shell overhead per call). The `6.0 ms` figure measures direct cold execution of the cached native Mach-O binary (`~/.cache/sassembly-native/.../image.native`) with `YANTRA_FILES` set and real SSD writes on every run, matching how a deployed binary executes.
- **Current v0.2 Scope:** KoshaDB v0.2 now provides **real cross-process single-file SSD persistence** via capability-granted I/O (`YANTRA_FILES`) and runs natively on Apple Silicon arm64 — however, it is still a **single-file, in-memory-snapshot embedded engine** without multi-page slotted buffer pools, `fsync` ARIES crash-recovery WAL segments, B+Trees, or a multi-user `pgwire` TCP server. Closing each of those gaps step by step is the core focus of Milestones `v0.3`–`v1.0` below.

---

## Project Structure (Zero Python — 100% Sassembly Core)

```text
kosha_db/
├── Makefile                   # Native Sassembly v1.2.1 (.t1) + legacy T0 (.sas) build, run, test & bench
├── src/
│   ├── kosha.t1               # Primary v0.2 MVCC database + capability-granted SSD persistence (Sassembly v1.2.1)
│   ├── main.sas               # Legacy T0 RV64I boot & SSQL script runner entrypoint
│   ├── io.sas                 # Legacy T0 RV64I UART I/O & decimal printer
│   ├── wal.sas                # Legacy T0 Write-Ahead Log, pg_xact CLOG, BEGIN/COMMIT/ROLLBACK
│   ├── mvcc.sas               # Legacy T0 MVCC visibility & VACUUM
│   ├── parser.sas             # Legacy T0 UTF-8 Sanskrit SQL (SSQL) & decimal parser
│   └── data_layout.sas        # Legacy T0 static 4KB Heap, 2KB WAL, 512B CLOG, 1KB Stack
├── build/
│   ├── kosha_t1.elf           # Compiled 14.6 KB Sassembly v1.2.1 Stage 1 ELF64 binary
│   ├── kosha_db_full.sas      # Linked T0 pure Sassembly engine
│   └── kosha_db.elf           # Compiled 18.4 KB T0 RV64I ELF64 binary
├── examples/
│   └── company_payroll.ssql   # Sample Sanskrit SQL script parsed natively in T0 RV64I
└── tests/
    ├── run_tests.sh           # Native v0.2 verification suite (ELF64, Run 1 SSD persist, Run 2 cold reload)
    └── bench.sh               # Native arm64 benchmark (KoshaDB v0.2 vs disk-backed sqlite3)
```

---

## Quickstart (Sassembly `v1.2.1` Native)

Requires `sassembly-build` and `sassembly-run` from [paramtatv/sassembly `v1.2.1`](https://github.com/paramtatv/sassembly) on `PATH`.

```bash
make build                                    # Compile src/kosha.t1 -> build/kosha_t1.elf via native Stage 1
make run                                      # Run natively on arm64 with real SSD persistence in ./data/कोषदत्तम्
make run                                      # Run a 2nd time -> reloads SSD state & executes TX 5 (sum 75500 -> 106500)
make test                                     # Run automated 2-process persistence & MVCC verification suite
make bench                                    # Run KoshaDB v0.2 native arm64 vs disk-backed sqlite3 benchmark

# Legacy T0 (.sas) targets (requires sadhana + yantra-run):
make build-t0                                 # Assemble src/*.sas -> build/kosha_db.elf
make query FILE=examples/company_payroll.ssql # Parse & run any custom .ssql file in T0 RV64I
```

---

## Future Roadmap: Stepwise Enterprise Readiness → Agentic & AI-Native Scale

KoshaDB **v0.2** runs natively on Apple Silicon arm64 via Sassembly `v1.2.1` (`.t1`) with real cross-process SSD persistence (`YANTRA_FILES`) and built-in bounds safety. To become a truly scalable, enterprise-ready database — and then advance into the **Agentic & AI-Native** era — development follows a strict milestone-gated engineering ladder:

### Milestone v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence (`स्थायी-कोषः`) — *Completed*
- [x] Port MVCC engine (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL LSN, `VACUUM`, aggregates) to Sassembly `v1.2.1` (`.t1`) running as a native Mach-O arm64 binary with zero emulator.
- [x] Capability-granted cross-process SSD persistence (`YANTRA_FILES` → `कोषदत्तम्`) verified across cold OS process restarts.

### Milestone v0.3 — Multi-Page Slotted Buffer Pool & Crash-Safe ARIES WAL (`पृष्ठ-सञ्चयः` + `स्थायी-अग्रलेखः`)
- **8 KB Slotted Pages & Free Space Map (FSM):** Replace the single-file snapshot with variable-length PostgreSQL-style slotted pages, line pointers, Clock-Sweep / LRU-K buffer pool eviction, and TOAST overflow storage.
- **Durable Checksummed WAL & ARIES Recovery:** Append-only CRC32C WAL segments with `fsync`/`fdatasync`, group commit, fuzzy checkpoints, and automated `SIGKILL` crash-recovery tests (zero committed data loss).

### Milestone v0.4 — B+Tree Indexing, Query Planner & Full SQL Engine (`वृक्षसूची` + `योजनाकारः`)
- **Concurrent B+Tree Indexes:** Primary & secondary `O(log N)` point/range indexes + composite indexes.
- **Full Native SQL/SSQL Optimizer:** Expand the native parser into a recursive-descent AST & cost-based planner supporting `JOIN` (`संयोगः`), `GROUP BY`, `ORDER BY`, `LIMIT`, and background auto-vacuum.

### Milestone v0.5 — Multi-User Concurrency, Isolation & `pgwire` TCP Server (`बहुउपयोक्तृ-जालम्`)
- **Native Network Server:** High-concurrency TCP/Unix-socket server (once Sassembly native exposes OS TCP/async I/O) with connection pooling.
- **Full Transaction Isolation:** Snapshot Isolation (SI), Serializable Snapshot Isolation (SSI), row-level lock manager, and deadlock detection.
- **PostgreSQL `pgwire` v3 Compatibility:** Drop-in support for `psql`, `psycopg`, `node-postgres`, JDBC, Prisma, and BI tools.

### Milestone v0.6 — Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)
- TLS 1.3, SCRAM-SHA-256 auth, RBAC, Row-Level Security (RLS), encrypted-at-rest pages, streaming WAL replication with Raft failover, PITR, and `pg_stat` / OpenTelemetry observability.

### Milestone v1.0 (Enterprise GA) — Production Certification
- Full ACID & Jepsen-style fault-tolerance suite, reproducible TPC-C / `pgbench` benchmarks against PostgreSQL on identical NVMe hardware, and zero-downtime rolling upgrades.

---

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
Built *on top of* the durable, indexed, replicated v1.0 enterprise core:
- **Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`):** Contiguous `VECTOR` columns inside MVCC slotted pages paired with Sassembly's native matrix math for atomic hybrid SQL + semantic search.
- **Native MCP-First Database Protocol (`संपर्क-सेतु`):** First-class Model Context Protocol endpoint alongside `pgwire` for deterministic schema/plan inspection.
- **O(1) Speculative MVCC Branches for Agents (`शाखा-लेनदेन`):** Zero-copy transactional forks so autonomous agents test migrations safely before committing or rolling back in `O(1)`.
- **First-Class Agent Memory Tiers (`स्मृति-कोषः`) & Deterministic Time-Travel (`कालयात्रा`):** Working/Episodic/Semantic tables with Kāraka read/write guardrails and deterministic LSN replay.

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs directly with **[Pravaha](https://github.com/paramtatv/pravah)** (our Sanskrit Node.js alternative) and **[Sassembly](https://github.com/paramtatv/sassembly)**.
