# कोषDB (KoshaDB) v0.6 — An Enterprise-Security, HA Raft & `pgwire` v3.0 Relational Database Built 100% in Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** relational database engine with **Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20 at-rest encryption), High-Availability Raft Consensus & PITR, Snapshot Isolation, Deadlock Detection, and a live binary PostgreSQL `pgwire` v3.0 TCP server** — **zero Python, zero C, zero Rust runtime, zero OpenSSL, zero emulator**.

With **v0.6**, KoshaDB reaches the **Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)** milestone across **6 pure `.t1` engine modules + 1 live `pgwire` TCP server** (`3,752` total lines compiled natively on **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)**):
- **Role-Based Access Control (RBAC) & Row-Level Security (RLS) (`src/security.t1`):** Enforces `ADMIN(3)` / `WRITER(2)` / `READER(1)` privilege matrices and per-tenant/department row isolation (`make cli ARGS="sec-test"`).
- **Zero-Dependency RFC 8439 ChaCha20 At-Rest Page Encryption (`src/security.t1`):** Full 20-round ChaCha20 quarter-round stream cipher paired with Castagnoli CRC-32C (`0x82F63B78`) Encrypt-then-MAC verification — zero OpenSSL.
- **3-Node Raft Consensus, Automatic Failover & Split-Brain Fencing (`src/ha_raft.t1`):** Elects a new Leader (`Term 1 → Term 2`) on primary crash with `2/3` quorum, fences stale zombie leaders (`baadhitam=0`), and persists Castagnoli CRC-32C replica WAL checkpoints (`प्रतिकृतिलेखः`) to SSD (`make cli ARGS="ha-test"`).
- **Point-in-Time Recovery (`PITR` — `कालयात्रा`) & `pg_stat` Observability:** Replays MVCC tuple visibility at any historical transaction watermark (`make cli ARGS="pitr 2"`) and exports live `pg_stat`-equivalent transaction/WAL/index counters (`make cli ARGS="pgstat"`).
- **Full v0.5 Core Preserved:** Live binary PostgreSQL `pgwire` v3.0 TCP server (`kosha_pg.elf`) with deterministic offline replay, Snapshot Isolation (`SI`), Row-Level Locks & WFG DFS Deadlock Detector, 8-page slotted Buffer Pool, 3-Pass ARIES recovery, B+Tree range scans, secondary index, Hash `JOIN`, `GROUP BY`, and `ORDER BY LIMIT`.

---

## Postgres Architecture → KoshaDB v0.6 Mapping

| PostgreSQL Concept | KoshaDB v0.6 (Sanskrit `.t1`) | Module |
|---|---|---|
| **RBAC, Row-Level Security & TDE Encryption** | `भूमिकाधिकारः` / `पङ्क्तिअधिकारः` / `पृष्ठगुप्तीकरणम्` | RBAC, RLS & RFC 8439 ChaCha20 (`src/security.t1`) |
| **HA Raft Failover, WAL Replication & PITR** | `स्थायित्वम्` (`नेतृत्वचयनम्`, `बहुमतलेखनम्`, `कालयात्रा`) | 3-node Raft quorum, split-brain fencing, replica WAL & PITR (`src/ha_raft.t1`) |
| **`pg_stat` Observability** | `कोषस्थितिदर्शनम्` (`pgstat`) | Live commit/abort/WAL/B+Tree telemetry (`src/kosha.t1`) |
| **`pgwire` v3.0 Binary Protocol Server** | `पोजालम्` (`SSLRequest`, `Startup`, `Q`, `T`/`D`/`C`/`Z`, `X`) | Live TCP server + deterministic replay (`src/pgwire.t1`) |
| **Snapshot Isolation & Deadlock Detector** | `संवरणम्` (`स्नैपशॉटग्रहणम्`, `तालाग्रहणम्`, `चक्रअन्वेषणम्`) | SI First-Committer-Wins + WFG DFS cycle abort (`src/locks.t1`) |
| **8-Page Buffer Pool, Castagnoli CRC-32C, B+Tree & Hash `JOIN`** | `पृष्ठसञ्चयः` + `परीक्षकः` + `वृक्षः` | ARIES 3-pass recovery, range scans, Hash `JOIN`, `GROUP BY` (`src/kosha.t1`, `src/btree.t1`, `src/crc32c.t1`) |

---

## Performance Comparison: KoshaDB v0.6 (6-Module Native arm64) vs. SQLite3 WAL & PostgreSQL

Measured as **full cold OS processes with real multi-file SSD writes** via `make bench` on **Apple M5 Max (Darwin arm64)** running the identical 2-table MVCC + Rollback + `VACUUM` + Range Scan + Hash `JOIN` + `GROUP BY` + `ORDER BY LIMIT` + disk checkpoint workload:

| Metric | कोषDB (`KoshaDB` v0.6 Native arm64 — **Measured**) | SQLite3 WAL Mode (**Measured, Same Host**) | PostgreSQL 16/17 (*Reference*) |
|---|---|---|---|
| **Source / ELF64 / Native Binary** | **`3,176` lines (6 modules) → `98.3 KB` ELF64 → `2.0 MB` Mach-O** (`13.8 KB` `pgwire` ELF64) | `~1.8 MB` (`/usr/bin/sqlite3`) | `~250–350 MB` (server + client) |
| **From-Source Full Compile** | **`0.89 s`** (native Stage 1 `sassembly-build`) | `~5–15 s` (C amalgamation) | `~2–6 minutes` (C multi-core build) |
| **Cold OS Process + Full 2-Table Workload** | **`13.0 ms`** avg (`0.26 s` / 20 runs, direct `image.native`) | **`12.5 ms`** avg (`0.25 s` / 20 runs, WAL `sqlite3`) | `~150–500 ms` (server start + connect) |
| **Full OS Process Peak RSS** | **`2.73 MB`** (`1.64 MB` peak footprint) | **`3.28 MB`** (`1.94 MB` peak footprint — **`17%`** less RAM) | `~128 MB` default `shared_buffers` |
| **Security, HA & Wire Protocol** | **RBAC/RLS + ChaCha20 + Raft HA + PITR + `pgwire` v3.0** | Embedded file locks (no wire/HA/RBAC) | **Full Enterprise Stack** |

### Reproducing All 9 Automated Verification Suites & Benchmarks
```bash
make test   # Verifies 8-page MVCC, SI, WFG deadlock, live pgwire v3.0 + replay, RBAC/RLS/ChaCha20, Raft HA, PITR, pg_stat & ARIES
make bench  # Side-by-side KoshaDB v0.6 native arm64 vs disk-backed sqlite3 WAL mode
```

### Architectural Scope & Fairness Note
- **Wrapper vs. Direct Binary Timing:** `sassembly-run` adds ~`80 ms` POSIX shell `shasum` cache-lookup overhead; `13.0 ms` measures direct cold execution of the translated Mach-O binary (`image.native`) with real multi-file SSD writes.
- **Current v0.6 Scope:** KoshaDB v0.6 verifies RBAC/RLS, ChaCha20 encryption, 3-node Raft failover/fencing, PITR, `pg_stat`, Snapshot Isolation, WFG deadlock detection, ARIES crash recovery, and live loopback `pgwire` v3.0 TCP — remaining gaps before `v1.0 Enterprise GA` are unbounded multi-GB `fdatasync` NVMe page storage, concurrent multi-client OS TCP networking (tracking native Sassembly OS socket support), TLS 1.3 transport, and TPC-C / `pgbench` certification.

---

## Quickstart (Sassembly `v1.2.1` Native)

```bash
make build                                # Compile kosha_t1.elf (6 modules) & kosha_pg.elf (pgwire v3.0 TCP)
make run                                  # Initialize 8-page CRC-32C DB in ./data
make cli ARGS="sec-test"                  # Verify RBAC, RLS & RFC 8439 ChaCha20 page encryption
make cli ARGS="ha-test"                   # Verify 3-node Raft failover, split-brain fencing & replica WAL
make cli ARGS="pitr 2"                    # Point-in-Time Recovery snapshot at historical TX 2
make cli ARGS="pgstat"                    # Live pg_stat-equivalent transaction/WAL/index telemetry
make serve-pg PGPORT=5432                 # Start live binary PostgreSQL pgwire v3.0 TCP server
make test && make bench                   # Run all 9 automated suites & SQLite3 WAL benchmark
```

---

## Future Roadmap: Enterprise GA (`v1.0`) → Agentic & AI-Native Era (`v1.5+`)

- [x] **v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence**
- [x] **v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI**
- [x] **v0.4 — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & SQL Runner**
- [x] **v0.5 — Live Binary `pgwire` v3.0 TCP Server + Deterministic Replay, Snapshot Isolation (`SI`), Row-Level Locks & WFG Deadlock Detector**
- [x] **v0.6 — Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20), 3-Node Raft Failover + Split-Brain Fencing, Replica WAL, PITR & `pg_stat`**

### Milestone v1.0 (Enterprise GA) — Production Certification
- Unbounded multi-GB NVMe storage with `fdatasync`, concurrent multi-client TCP pooling & TLS 1.3 (as Sassembly exposes OS networking), full ACID & Jepsen-style fault-tolerance certification, reproducible TPC-C / `pgbench` benchmarks against PostgreSQL, and zero-downtime rolling upgrades.

### Post-v1.0 (v1.5+): Reimagining Databases for the Agentic & AI-Native Era
- Unified Relational + Vector / Matrix Engine (`सदिश-कोषः`), Native MCP-First Database Protocol (`संपर्क-सेतु`), `O(1)` Speculative MVCC Agent Branches (`शाखा-लेनदेन`), First-Class Agent Memory Tiers (`स्मृति-कोषः`), and Deterministic Time-Travel Audits (`कालयात्रा`).

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs zero-copy with **[Pravaha](https://github.com/paramtatv/pravah)** and **[Sassembly](https://github.com/paramtatv/sassembly)**.
