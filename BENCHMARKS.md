# कोषDB (KoshaDB) `v0.9.6` vs. PostgreSQL `17.12` — PostgresBench-Style Performance Report

> **Methodology Reference:** Modeled after ClickHouse's open-source [**PostgresBench**](https://clickhouse.com/blog/postgresbench) philosophy — **100% reproducible scripts, real local PostgreSQL `17.12` + `pgbench` on matched hardware, exact result cross-verification, tail latencies (`P50`/`P95`/`P99`), and full disclosure of every architectural boundary and trade-off.**

---

## 1. Benchmark Architecture & Executive Summary

**कोषDB (`KoshaDB`) `v0.9.6`** is a unified multi-model database (**MVCC Relational + 256-Entry Inline-XOR Castagnoli CRC-32C + 8 Native PG Types + Dynamic `CREATE TABLE` + `JSONB ->>` + `pgvector` Vectors + Apache AGE Property Graphs + Hybrid GraphRAG + Extended Query `pgwire` v3.0 + `SCRAM-SHA-256` / `.pem` / `Ed25519` Auth, Tenant RLS & Hash-Chained Audit**) written **100% in pure Sanskrit Sassembly `v1.2.1` (`.t1`)** — **zero Python, zero C, zero Rust, zero OpenSSL, zero FPU/float dependencies** — compiled natively to Apple Silicon Mach-O `arm64`.

```mermaid
flowchart LR
    HOST["Apple M5 Max (18 Cores, Darwin arm64, Local SSD)"] --> T1["Tier 1: PostgresBench TPC-B (make postgresbench)"]
    HOST --> T2["Tier 2: Relational Scale 1K & 4K (make bench)"]
    HOST --> T3["Tier 3: Complex SQL Q1-Q6 (make bench-complex)"]
    HOST --> T4["Tier 4: Vector 500x16d & Graph 500V/2000E (make bench-vec-graph)"]
    T1 --> V["Bit-Exact Result Cross-Check & P50/P95/P99 Audit"]
    T2 --> V
    T3 --> V
    T4 --> V
```

| Benchmark Tier (All Outputs Cross-Verified Identical) | कोषDB (`KoshaDB` `v0.9.6`) | PostgreSQL `17.12` (Same Host) | Winner & Factor |
|---|---:|---:|---|
| **Native Embedded TPC-B (`100K` 5-stmt txns, batch CRC-32C)** | **`3,333,333 TPS`** (`0.30 µs/txn`, `10K` cold=`1,000K TPS`) | `4,233 TPS` (`-c 1`) / `17,874 TPS` (`-c 16`, per-tx `fdatasync`) | **KoshaDB** (embedded in-process); **PG17** (multi-client ACID `fdatasync`) |
| **Live TCP Wire TPC-B (`50` txns, Simple Query via `psql 17.12`)** | **`250–313 TPS`** (`0.16–0.20 s` over 3 runs, **`1.84M` insns**; `1.46M` in `v0.9.5`) | **`1,250 TPS`** (`0.04 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (KoshaDB wall time is `yantra-run` host I/O, and noisy) |
| **Live TCP Wire TPC-B (`500` txns sustained via `psql 17.12`)** | **`877–962 TPS`** (`0.52–0.57 s` over 3 runs, **`16.42M` insns = `32.4K`/txn**; `22.5K` in `v0.9.5`) | **`3,571–4,545 TPS`** (`0.11–0.14 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (awaits native Mach-O TCP in Sassembly) |
| **Live TCP Wire TPC-B (`50` txns, Extended `\bind` `PQexecParams`)** | **`263–294 TPS`** (`0.17–0.19 s` over 3 runs, **`2.39M` insns**, `'P'/'B'/'D'/'E'/'S'`) | **`1,250–1,667 TPS`** (`0.03–0.04 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (full Extended Query parity) |
| **Relational OLTP Workload A (`20` runs: MVCC + `JOIN` + `GROUP BY` + `ORDER BY`)** | **`10.5 ms`** avg (cold OS + 256-table CRC-32C SSD; `10.5–11.5 ms` over 3 runs) | `32.0 ms` avg (warm server; `32.0–32.5 ms`) | **KoshaDB (`3.05×` faster)** |
| **Relational Scale B (`1,000` inserts + index + `10,000` PK lookups + `CHECKPOINT`)** | **`17.0 ms`** avg (`175,075,000` sum; `16.0–17.0 ms` over 3 runs) | `52.0 ms` avg (`52.0–54.0 ms`) | **KoshaDB (`3.06×` faster)** |
| **Relational Scale C (`4,000` inserts + index + `20,000` PK lookups + `CHECKPOINT`)** | **`30.0 ms`** avg (`800,150,000` sum; `30.0 ms` in all 3 runs) | `64.0 ms` avg (`64.0 ms` in all 3 runs) | **KoshaDB (`2.13×` faster)** |
| **Complex Analytical SQL `Q1–Q5` (`400` complex queries/run)** | **`21.0 ms`** E2E (**`11.0 ms`** compute) | `53.0 ms` E2E (`26.07 ms` compute) | **KoshaDB (`2.52×` E2E / `2.37×` compute)** |
| **Mixed OLTP+OLAP `Q6` (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`10.0 ms`** | `32.0 ms` | **KoshaDB (`3.20×` faster)** |
| **Vector Similarity & ANN (`500×16d`: `50×` L2 + `50×` Cos + Index + `50×` KNN)** | **`32.0 ms`** E2E (**`27.0 ms`** compute; L2²=`20,799,129`) | `88.34 ms` compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **KoshaDB (`3.27×` faster compute)** |
| **Property Graph (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijk + PR)** | **`40.0 ms`** E2E (**`35.0 ms`** compute; `1,691` / `249`) | `4,733.09 ms` (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **KoshaDB (`135×` faster compute)** |
| **Active Memory Footprint (RSS)** | **`4.67–5.22 MB`** peak RSS (`1.59 MB` footprint) | `33.75–43.89 MB` active cluster RSS | **KoshaDB (`6–9×` less RAM)** |
| **Deterministic TCP Replay (`--events`)** | **Built-in (bit-exact retired steps & SHA-256)** | Not supported | **KoshaDB (Native)** |

> [!NOTE]
> **How the `v0.9.6` numbers were taken (measured `2026-12-09`):** every tier was run `3` times on the `v0.9.6` build and the tables report the median, with the observed range where it matters. **The host was again on battery in macOS Low Power Mode**, as for the `v0.9.5` report, so the milliseconds here compare with `v0.9.5` and not with `v0.9.4` and earlier (PostgreSQL's own `pgbench -c 1` is `4,233 TPS` here, `4,538 TPS` in the `v0.9.5` report and `6,577 TPS` in the `v0.9.4` report). A run on mains power was not possible in this session. Deterministic retired-instruction counts show what changed in the engine itself: **the native workloads are within `0.1%` of `v0.9.5`** (default run `2,545,339` → `2,547,396`; 1K scale `24,930,866` → `24,936,007`; 4K scale `93,875,516` → `93,889,657`; complex load `61,143,208` → `61,144,817`; vector `125,972,716` → `125,974,312`; graph `161,387,919` → `161,389,515`; `tpcb 10000` `27,230,805` → `27,235,950`), while **the live `pgwire` sessions cost more than in `v0.9.5`** (50 transactions `1,463,081` → `1,838,865`, `+26%`; 500 transactions `11,604,767` → `16,417,551`, `+41%`; Extended Query `2,122,050` → `2,391,832`, `+13%`). That increase is the price of the statement checks added in `v0.9.6` (every write and every general `SELECT` is now validated before it runs) and of routing socket input and output through the code that can also speak TLS; see section 3.2. The native tiers (2–4) were timed on the final engine image; the live-wire rows of tier 1 were timed again, 3 runs, after the last change to the server. KoshaDB wall-clock figures come from `/usr/bin/time`, which resolves `10 ms` across a 10- or 20-run batch, so per-run values are quantised to `0.5–1.0 ms`. PostgreSQL `pgbench` figures are from the first of the three runs.

---

## 2. Test Environment & Reproducibility

Every number in this report was measured locally with zero synthetic extrapolation:

- **Host:** Apple M5 Max (`18` CPU cores, `Darwin arm64`), local Apple SSD; on battery in Low Power Mode for the `v0.9.5` and `v0.9.6` runs
- **KoshaDB:** `v0.9.6` (`14` pure `.t1` engine modules + the TLS 1.3 module, `16,965` lines, + `9,163`-line `pgwire` v3.0 Simple & Extended Query server = `26,128` lines; `515 KB` ELF64 (`526,997 B`) → `10.8 MB` native Mach-O `arm64` (`11,360,384 B`); `712 KB` `pgwire` ELF64 (`728,816 B`); full compile `8.6–8.7 s` in Low Power Mode)
- **PostgreSQL:** Official Homebrew `PostgreSQL 17.12` + `pgbench 17.12` + `psql 17.12`, freshly initialized ephemeral cluster (`shared_buffers=256MB`, loopback `127.0.0.1`, `--auth=trust`)
- **Reproduce Everything With 5 Commands:**
  ```bash
  make test             # 40 verification groups (incl. SCRAM-SHA-256, .pem & Ed25519 auth, launcher, TLS in the server and the front end, several sessions, files at rest, 32K pool and dynamic tables, unsupported statements, ringfence, RLS, audit, live psql 17.12 Simple + Extended \bind, Vector, Cypher, GraphRAG & replay)
  make postgresbench    # Tier 1: TPC-B (KoshaDB native + PG17 pgbench -c 1/-c 8/-c 16 + live TCP psql wire)
  make bench            # Tier 2: Relational OLTP Workloads A, B (1K) & C (4K) vs PG 17.12
  make bench-complex    # Tier 3: Complex Analytical & Mixed OLTP/OLAP Queries Q1-Q6 vs PG 17.12
  make bench-vec-graph  # Tier 4: Vector (500x16d) & Property Graph (500V/2,000E) vs PG 17.12
  ```

---

## 3. Tier 1 — PostgresBench TPC-B OLTP Throughput & Tail Latencies (`make postgresbench`)

ClickHouse's PostgresBench centers on **`pgbench`'s 5-statement TPC-B banking transaction** (`UPDATE accounts`, `SELECT balance`, `UPDATE tellers`, `UPDATE branches`, `INSERT history`) reporting **TPS, Avg, P50, P95, and P99** latencies.

### 3.1 Official PostgreSQL `17.12` `pgbench` Throughput & Tail Latency Curves (`-M prepared`, `--log`)

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Throughput Across Scale & Concurrency (TPS)"
    x-axis ["s1 c1", "s1 c8", "s1 c16", "s10 c1", "s10 c16"]
    y-axis "Transactions Per Second (TPS)" 0 --> 25000
    bar [4233, 7114, 6838, 4287, 17874]
    line [4233, 7114, 6838, 4287, 17874]
```

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Scale-1 Tail Latencies (ms) — P50 vs P95 vs P99"
    x-axis ["1 Client", "8 Clients", "16 Clients"]
    y-axis "Latency (ms)" 0 --> 12
    line [0.226, 0.875, 1.523]
    line [0.283, 2.736, 7.166]
    line [0.409, 3.819, 10.991]
```
*(Bottom line = `P50`; Middle line = `P95`; Top line = `P99` — clearly showing Scale-1 single-branch lock contention raising `P99` from `0.409 ms` to `10.991 ms` at `16` clients, which disappears at Scale 10 with 10 branches where `P99` drops back to `1.900 ms` at `18,064 TPS`. Values are from the first of three runs; across the three, TPS varied by under `1%` in every configuration. The host was in Low Power Mode, so these are about `0.7×` the `v0.9.4` report's PostgreSQL figures.)*

| PostgreSQL `17.12` Configuration | Dataset Size | Total Txns | Throughput (TPS) | Avg Latency | P50 Latency | P95 Latency | P99 Latency |
|---|---|---:|---:|---:|---:|---:|---:|
| `pgbench -s 1 -c 1 -j 1 -M prepared` | `100K` rows (~15 MB) | `42,330` | **`4,232.5 TPS`** | `0.236 ms` | `0.226 ms` | `0.283 ms` | `0.409 ms` |
| `pgbench -s 1 -c 8 -j 4 -M prepared` | `100K` rows (~15 MB) | `71,112` | **`7,114.2 TPS`** | `1.125 ms` | `0.875 ms` | `2.736 ms` | `3.819 ms` |
| `pgbench -s 1 -c 16 -j 8 -M prepared` | `100K` rows (1 branch lock) | `68,319` | **`6,837.5 TPS`** | `2.340 ms` | `1.523 ms` | `7.166 ms` | `10.991 ms` |
| `pgbench -s 10 -c 1 -j 1 -M prepared` | `1M` rows (~150 MB) | `42,880` | **`4,286.9 TPS`** | `0.233 ms` | `0.225 ms` | `0.270 ms` | `0.385 ms` |
| `pgbench -s 10 -c 16 -j 8 -M prepared` | `1M` rows (10 branches) | `178,541` | **`17,873.8 TPS`** | `0.895 ms` | `0.814 ms` | `1.384 ms` | `1.900 ms` |

### 3.2 KoshaDB TPC-B: `v0.8.1` → `v0.8.2` → `v0.8.3` → `v0.9.1` → `v0.9.5` → `v0.9.6` Instruction Trajectory

Across **`v0.8.2` + `v0.8.3`**, profiling the live `pgwire` TCP path drove retired VM instructions per 50-txn TPC-B run down by **`10.8×`** (`15.26M` → `2.60M` → **`1.42M`**) and marginal per-transaction cost down from **`231,117` → `45,522` → `22,278` instructions/txn**:
- **`v0.8.2`:** Lazy startup + `1,408 B` page reads + dirty-page-only CRC-32C `COMMIT` (10 file writes → 1) + zero-alloc `फपा१/२/३` + O(1) `SELECT ... WHERE id = N` + full Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`).
- **`v0.8.3`:** **256-entry byte-table inline-XOR Castagnoli CRC-32C** + **fully unrolled `अष्टलेखः`/`अष्टपठनम्`** (`crc32c.t1`, also cutting native `arm64` 4K Scale C from `28.0 ms → 24.0 ms`!), zero-alloc `अङ्कप्रारूपम्`, O(1) `UPDATE t SET val1 = V WHERE id = ID` fast-path, and direct-MMIO wire framing (`तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `आदेशप्रकारप्रेषणम्`, `'Q'` loop).
- **Wall clock is host I/O, not VM instructions (`v0.8.3` observation, re-checked on `v0.9.1`):** In `v0.8.3`, halving 500-txn VM instructions from `23.17M` (`v0.8.2`) → `11.44M` left wall time unchanged at `0.60 s` (`833.3 TPS`), which showed that `yantra-run`'s host-side per-byte `--record-events` logging (`115 KB` of byte events) plus 500 APFS `open/write/close` rewrites dominates live TCP wall time. The `v0.9.1` re-measurement supports the same reading from the other side: with the instruction count essentially unchanged (`11.49M`), the same 500 transactions took `0.28–0.39 s` across three runs (`1,282–1,786 TPS`), and the 50-txn run took `0.05–0.17 s`. Wall time moves by `2×–3×` between runs and sessions while the instruction count does not move at all. The `0.60 s` figure should therefore not be read as a fixed floor. On native Apple M5 Max `arm64` (`~3.5 GIPS`), `22,313` instructions/txn would execute in **`~6 µs/txn`**; that figure is an estimate from the instruction count, not a measurement.
- **`v0.9.1`:** Authentication, ringfencing, row-level security and audit were added to the `pgwire` server. The benchmark session runs without a role catalog, and the added checks raise the 50-txn run from `~1.42M` to `1,448,035` instructions (about `+2%`); marginal cost per transaction is `22,313` instructions (`v0.8.3`: `22,278`). An authenticated `SCRAM-SHA-256` login is a separate one-time cost of roughly `15–30M` instructions per session at the test iteration count and is not part of this benchmark.
- **`v0.9.4`:** The 50-txn run costs `1,451,342` instructions, the 500-txn run `11,511,580` (`22,356` per marginal transaction) and the Extended Query run `2,110,313`, the same counts as `v0.9.2`: the tenant checks added in `v0.9.4` sit on the vector and graph paths, which this workload does not use.
- **`v0.9.5`:** The 50-txn run costs `1,463,081` instructions, the 500-txn run `11,604,767` (`22,537` per marginal transaction) and the Extended Query run `2,122,050`, about `0.8%` more than `v0.9.4`. The increase was not profiled; the code added on this path is the start-policy check at session start and the bookkeeping for the larger page pool and transaction table. A database that stays within the first `8` pages and `128` transaction ids does not allocate the larger structures. Wall time for these runs (`0.14–0.20 s` for 50, `0.48–0.60 s` for 500) was taken in Low Power Mode and is `yantra-run` host I/O, as described above.
- **`v0.9.6`:** The 50-txn run costs `1,838,865` instructions, the 500-txn run `16,417,551` (`32,397` per marginal transaction, `+44%`) and the Extended Query run `2,391,832`. This is the first release in which the live path got more expensive by more than `1%`, and it is deliberate. Measured per statement on a 100-statement session against the `v0.9.5` server: a point `SELECT` `6.9K` → `10.1K` instructions, `UPDATE … WHERE id = n` `12.5K` → `17.7K`, `INSERT` `38.8K` → `43.9K`, `BEGIN`/`COMMIT` `1.5K` → `2.1K` each. The added work is (1) checking that a statement is one of the forms the server implements before running it (before, `DELETE FROM nosuch WHERE id = 101` deleted from table `t`), (2) keeping the whole query string so that a string with several statements runs all of them, and (3) a test on each socket read and write for whether the session is inside TLS. A first version of these changes cost `2,310,236` / `21,205,322` instructions; recognising the three common write forms by template, a character-class table and inlining the plain-socket write brought it to the figures above. Opening a large table got cheaper in the same release (a point lookup session on a full `32,768`-row table: `154,112,867` → `77,391,357` instructions).

```mermaid
xychart-beta
    title "Live pgwire 50-Txn TPC-B Instruction Reduction Across Releases (Millions — Lower is Better)"
    x-axis ["v0.8.1 (Eager 8-Page)", "v0.8.2 (Dirty-Page + Lazy)", "v0.8.3 (256-Table CRC + Fast-Path)", "v0.9.1-v0.9.5 (+ Auth & Audit)", "v0.9.6 (+ Statement Checks)"]
    y-axis "Million Retired VM Instructions" 0 --> 16
    bar [15.26, 2.60, 1.42, 1.46, 1.84]
    line [15.26, 2.60, 1.42, 1.46, 1.84]
```

| Execution Path | Workload | Throughput (TPS) | Avg / Tail Latency & Retired VM Steps | Peak RSS | Durability Scope |
|---|---|---:|---|---:|---|
| **KoshaDB Native `arm64` (`tpcb 10000`, 20 cold runs)** | `10,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`1,000,000 TPS`** | avg `10.0 ms` \| P50 `10.0 ms` \| P95 `10.0 ms` \| P99 `10.0 ms` (per 10K batch, identical in all three runs) | **`5.22 MB`** | Batch CRC-32C checkpoint |
| **KoshaDB Native `arm64` (`tpcb 100000`, sustained)** | `100,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`3,333,333 TPS`** | `0.03 s` total (**`0.30 µs/txn`**; `0.03 s` is three ticks of the `10 ms` timer, `0.02 s` in the `v0.9.4` report) | **`5.22 MB`** | Batch CRC-32C checkpoint |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.1` (`50` txns, baseline)** | `50` Simple Query TPC-B txns over loopback TCP | `138.9 TPS` | `0.36 s` (`15,257,169` insns, `231.1K`/txn) | `~4 MB` | Per-`COMMIT` 8-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.2` (`50` / `500` txns)** | Simple Query TPC-B txns over loopback TCP | `555.6` / `833.3 TPS` | `0.09 s` (`2.60M`) / `0.60 s` (`23.17M` = `45.5K`/txn) | `~4 MB` | Per-`COMMIT` dirty-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.3` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `500–556` / `833.3 TPS` | `0.09–0.10 s` (`1.42M`) / `0.60 s` (`11.44M` = `22.3K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.5` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `250–357` / `833–1,042 TPS` | `0.14–0.20 s` (`1.46M`) / `0.48–0.60 s` (`11.60M` = `22.5K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.6` (`50` / `500` txns, 3 runs)** | Identical `50` / `500` Simple Query TPC-B txns | **`250–313` / `877–962 TPS`** | **`0.16–0.20 s`** (**`1.84M`**) / **`0.52–0.57 s`** (**`16.42M` = `32.4K`/txn, `7.2×` fewer than `v0.8.1`**) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.6` (`50` txns, Extended `\bind`, 3 runs)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`263–294 TPS`** | **`0.17–0.19 s`** (**`2.39M` insns**; `v0.9.5`: `2.12M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → PostgreSQL `17.12` (`50` / `500` / Ext)** | Identical `50` / `500` / Extended `\bind` via `psql -f` | **`1,250` / `3,571–4,545` / `1,250–1,667 TPS`** | `0.04 s` / `0.11–0.14 s` / `0.03–0.04 s` (native C TCP) | `33.75 MB` | Per-`COMMIT` `fdatasync` WAL |

> [!IMPORTANT]
> **Transparent Disclosure on `pgbench` Multi-Client Concurrency:** `yantra-run --listen` accepts one connection per process, and `pgbench` always opens a second one, so `pgbench` cannot be pointed at `kosha_pg.elf` directly. Since `v0.9.6` it runs through the front end: `scripts/kosha-serve --front HOST:PORT --sessions N` starts one server process per client and passes a turn between them, and the test suite runs `pgbench -c 8` in simple, extended and prepared mode that way (every transaction accounted for). **This is interleaving, not parallel execution** — one statement or one transaction runs at a time, and each server re-reads the stores after another session's write — so no multi-client TPS figure is reported for KoshaDB, and PostgreSQL's `-c 8` / `-c 16` figures above have no KoshaDB counterpart.

---

## 4. Tier 2 & 3 — Relational Scale & Complex SQL Analytics (`make bench` & `make bench-complex`)

### 4.1 End-to-End Workload Latency Comparison (`ms`, Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency Comparison (ms — Lower is Better)"
    x-axis ["OLTP A (20-run)", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 95
    bar [10.5, 17.0, 30.0, 21.0, 10.0, 32.0]
    bar [32.0, 52.0, 64.0, 53.0, 32.0, 88.3]
```
*(Bar 1 = KoshaDB `v0.9.6` Native `arm64`; Bar 2 = Local PostgreSQL `17.12`; both in Low Power Mode. The vector pair compares KoshaDB end-to-end against PostgreSQL in-engine compute, as in the table in section 5.)*

### 4.2 Complex Analytical Queries `Q1–Q5b`: Pure Compute Breakdown (`ms`)

```mermaid
xychart-beta
    title "Complex SQL Q1-Q5b Pure Compute (ms — Lower is Better)"
    x-axis ["Q1 Hash JOIN", "Q2 GROUP BY", "Q3 B+Tree Range", "Q4 Top-20 Heap", "Q5b Subquery"]
    y-axis "Pure Compute (ms)" 0 --> 9
    bar [0.5, 2.0, 2.0, 4.0, 2.0]
    bar [4.18, 4.11, 5.17, 4.41, 8.13]
```
*(Bar 1 = KoshaDB `v0.9.6`, computed as total minus the `10.0 ms` reload baseline and therefore quantised to `1 ms`; Bar 2 = PostgreSQL `17.12` `clock_timestamp()`; both in Low Power Mode. On `Q4` the two are level in this run, `4.41 ms` against about `4–5 ms`; the `v0.9.4` report had the two at parity, `2.95 ms` against `3.0 ms`.)*

### 4.3 Optimization Trajectory: `Q4` Top-20 & `Q1–Q5` Combined Across Releases

```mermaid
xychart-beta
    title "Complex Query Optimization Trajectory (ms — v0.7.0 vs v0.7.1-v0.9.4 vs PG 17.12, as measured for the v0.9.4 report)"
    x-axis ["Kosha v0.7.0 (Sorted Insert)", "Kosha v0.7.1-v0.9.4 (Min-Heap)", "PostgreSQL 17.12"]
    y-axis "Milliseconds (ms)" 0 --> 40
    line [7.0, 3.0, 2.95]
    line [20.0, 15.0, 37.0]
```
*(Lower line = `Q4` Top-20 pure compute; Upper line = Combined `Q1–Q5` 400-query end-to-end wall clock. This chart keeps the `v0.9.4` report's figures, taken when the host ran about `1.4×` faster, because the `v0.7.0` point was never measured in Low Power Mode; the query code has not changed since `v0.7.1`.)*

| Query (Exact Identical Checksum Verified) | KoshaDB Pure Compute (`Total − 10.0 ms` reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`) | Speedup |
|---|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **`~0–1.0 ms`** | `4.18 ms` | **`~4×` or more** |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~2.0–3.0 ms`** | `4.11 ms` | **`~1.4–2.1×`** |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~2.0–3.0 ms`** | `5.17 ms` | **`~1.7–2.6×`** |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (Binary Min-Heap, `20` / `497,150`) | **`~4.0–6.0 ms`** | `4.41 ms` | **PostgreSQL ahead or level (`0.7–1.1×`)** |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~2.0–4.0 ms`** | `602.00 ms` *(SubPlan)* | **`~150–300×`** |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~2.0–4.0 ms`** | `8.13 ms` | **`~2.0–4.1×`** |
| **Q1–Q5 Combined (`400` queries/run, fair Q5b)** | **`11.0 ms`** (`21.0 ms` E2E; `20.0–22.0 ms` over 3 runs) | `26.07 ms` (`53.0 ms` E2E) | **`2.37×` compute / `2.52×` E2E** |
| **Q6: Mixed OLTP+OLAP (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`10.0 ms`** E2E | `32.0 ms` E2E | **`3.20×` E2E** |

*(Per-query KoshaDB compute is a difference of two timings that each resolve `1 ms`, so single queries are shown as the range seen over 3 runs, and the five ranges do not add up to the combined figure. The combined `Q1–Q5` figure is the reliable one. `Q6` at `9.0 ms` equals the reload baseline at this resolution, i.e. its compute cost is under `1 ms`.)*

---

## 5. Tier 4 — Multi-Model Vector (`pgvector`) & Property Graph (Apache AGE) (`make bench-vec-graph`)

### 5.1 Vector Benchmark Breakdown (`500×16d` — Where PostgreSQL `17.12`'s `88.34 ms` Goes)

```mermaid
pie showData
    title PostgreSQL 17.12 Vector Benchmark Breakdown (88.34 ms Total vs KoshaDB 27.0 ms)
    "SQL Exact 50x Cosine (ms)" : 75.81
    "C-cube GiST Index Build (ms)" : 4.48
    "C-cube GiST 50x L2 (ms)" : 4.23
    "C-cube Exact 50x L2 (ms)" : 3.82
```

### 5.2 Property Graph Traversal (`500V / 2,000E` — Native CSR vs. SQL `WITH RECURSIVE`)

```mermaid
xychart-beta
    title "Property Graph 500V/2,000E Pure Compute (ms — Lower is Better, 135x Speedup)"
    x-axis ["KoshaDB v0.9.6 (CSR+MATCH+BFS+Dijk+PR)", "PostgreSQL 17.12 (2-Hop + BFS CTE)"]
    y-axis "Pure Compute (ms)" 0 --> 5000
    bar [35.0, 4733.1]
```

| Workload (Exact Verified Output) | KoshaDB `v0.9.6` (`सदिशकोषः` / `आलेखकोषः`) | PostgreSQL `17.12` (Same Host) | Speedup |
|---|---:|---:|---:|
| **Vector `500×16d`:** `50×` Exact L2 `<->` + `50×` Exact Cosine `<=>` + Index Build + `50×` Indexed Top-10 | **`32.0 ms`** E2E (**`27.0 ms`** compute after the `5.0 ms` spawn baseline; L2²=`20,799,129`, IVFFlat `22,152,977`; `31.0–32.0 ms` over 3 runs) | **`88.34 ms`** compute (C `cube` L2 `3.82 ms` + SQL Cosine `75.81 ms` + GiST build `4.48 ms` + GiST `4.23 ms`; L2²=`20,799,129`; `77.44–89.88 ms` over 3 runs) | **`3.27×` faster compute** |
| **Graph `500V / 2,000E`:** CSR Build + `100×` 2-hop `MATCH` (`1,691`) + `50×` BFS `shortestPath` (`249`) + `50×` Dijkstra (`982`) + 10-iter PageRank | **`40.0 ms`** E2E (**`35.0 ms`** compute, which includes Dijkstra & PageRank; `39.0–40.0 ms` over 3 runs) | **`4,733.09 ms`** (`WITH RECURSIVE` `100×` 2-hop `11.19 ms` + `50×` BFS `4,721.90 ms` alone; `4,726–4,855 ms` over 3 runs) | **`135×` faster compute** |

*(PostgreSQL's vector side uses the bundled `cube` extension with a GiST index and a SQL cosine expression, because the `pgvector` extension is not installed on this host. A `pgvector` build would be expected to be faster on the cosine step, which is `86%` of PostgreSQL's time here. The graph side compares KoshaDB's compiled CSR traversal against a `WITH RECURSIVE` query with no visited set, not against Apache AGE.)*

---

## 6. Resource Efficiency & Scale Growth (`v0.3 → v0.9.6`)

```mermaid
pie showData
    title Active RAM Footprint (RSS in MB — Lower is Better)
    "KoshaDB v0.9.6 (4.67 MB)" : 4.67
    "PostgreSQL 17.12 Cluster (43.89 MB)" : 43.89
```

```mermaid
pie showData
    title Binary & Package Footprint (MB — Lower is Better)
    "KoshaDB Native Mach-O (10.8 MB)" : 10.8
    "PostgreSQL 17.12 Homebrew Bottle (76.7 MB)" : 76.7
```

```mermaid
xychart-beta
    title "KoshaDB Row Capacity Scaling Across Releases (Tuples)"
    x-axis ["v0.3", "v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.2", "v0.8.0", "v0.9.4", "v0.9.5", "v0.9.6"]
    y-axis "Max MVCC Tuples" 0 --> 35000
    bar [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768]
    line [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768]
```

---

## 7. Honest Scorecard: Where KoshaDB Wins vs. Where PostgreSQL `17.12` Leads

| Dimension | कोषDB (`KoshaDB` `v0.9.6`) | PostgreSQL `17.12` |
|---|---|---|
| **Cold Boot & Single-Process Latency** | **Wins (`10.5 ms` cold OS + CRC-32C; `7.5 ms` in the `v0.9.4` report, before Low Power Mode)** | `32.0 ms` warm client round-trip (`23.0 ms` in the `v0.9.4` report) |
| **RAM & Binary Footprint** | **Wins (`4.67 MB` RSS, `515 KB` ELF64 / `10.8 MB` Mach-O, `8.6–8.7 s` build in Low Power Mode)** | `34–44 MB` RSS, `76.7 MB` bottle, multi-minute build |
| **Embedded In-Process Throughput & Analytics** | **Wins (`2.1×–3.4×` faster end to end; `3.3M TPS` batch)**; PostgreSQL is level or ahead on the single `Q4` Top-20 query | General-purpose client/server overhead |
| **Property Graph Traversal (BFS/Dijkstra/PageRank)** | **Wins (`135×` faster via native `O(V+E)` CSR)** | `WITH RECURSIVE` explores exponential paths without visited bitset |
| **Deterministic Replay & Zero Dependencies** | **Wins (`--events` bit-exact replay; zero C/Python/OpenSSL)** | Non-deterministic multi-process server |
| **Live TCP Wire Throughput (`psql` / `pgbench`)** | `250–962 TPS` (`yantra-run` VM; wall time varies run to run) | **Wins (`1,250–17,874 TPS` native C TCP)** |
| **High Concurrency (`-c 16` to `-c 256` clients)** | Several sessions at once through `kosha-front --sessions`, taking turns (one statement or transaction at a time; `pgbench -c 8` completes, no parallel speed-up) | **Wins (`17,874 TPS` at `-c 16`, scales to `256+` clients)** |
| **Dataset Scale (`100 GB–500 GB` Disk-Bound)** | `32,768` rows in table `t` and `32,768` rows / `4 MB` across dynamic tables, all held in memory; `512` vectors, `512V/2,048E` graph | **Wins (unbounded multi-TB 8 KB `fdatasync` NVMe pages)** |
| **Full ANSI SQL Cost-Based Optimizer & Data Types** | 8 PG Types + `NULL` + `CREATE TABLE` + `JSONB ->>` + Extended Query; a fixed set of statement forms, and an error for anything else | **Wins (40+ types, arbitrary CTEs, window functions, SQL:2023)** |
| **Authentication & Session Security** | `SCRAM-SHA-256`, `.pem` tokens (HMAC or `Ed25519`), signed-proxy ringfence, dept RLS, hash-chained audit, start policy, TLS 1.3 in the server (one cipher suite, `Ed25519` certificates) or at the front end, data files encrypted at rest with a master key | **Wins on breadth (many cipher suites and key types, `SCRAM-SHA-256-PLUS`, client certificates, GSS/LDAP, mature tooling)** |

---

## 8. Roadmap Derived Directly From This Benchmark (`v0.8.x` → `v1.0 GA`)

1. **✅ Shipped in `v0.8.1` — PostgreSQL Type System & Dynamic Catalog:** Added 8 native PG Type OIDs (`BIGINT`, `BOOL`, fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB` with live `->> 'key'`, `BYTEA`), SQL `NULL`, `CREATE/DROP TABLE`, and `pg_tables`.
2. **✅ Shipped in `v0.8.2` + `v0.8.3` — Live TCP Wire Acceleration (`10.8×` fewer VM insns) & 256-Entry Inline-XOR CRC-32C:** Replaced eager startup & 10-file `COMMIT` with lazy init, dirty-page-only 256-table inline-XOR Castagnoli CRC-32C `COMMIT`, unrolled uint64 codecs (speeding up 4K native Scale C from `28.0 ms → 24.0 ms`!), zero-alloc formatters, O(1) `SELECT`/`UPDATE` fast-paths, direct-MMIO wire framing, `SET`, and full Extended Query Protocol (`'P'`/`'B'`/`'D'`/`'E'`/`'C'`/`'S'`), cutting per-txn cost to **`22,278` instructions (`~6 µs` native `arm64`)** and reaching `yantra-run`'s host I/O floor (`833 TPS`).
3. **✅ Shipped in `v0.9.0` + `v0.9.1` — Enterprise Identity With No Measurable Throughput Cost:** `SCRAM-SHA-256`, passwordless `.pem` tokens, signed-proxy IPv4 ringfencing, tenant RLS and a hash-chained audit ring added about `2%` to the 50-txn instruction count (`1.42M` → `1.45M`) and left every native workload within timer resolution of `v0.8.3`.
4. **Native Mach-O TCP Sockets & Multi-Client `pgbench -c N` (→ `v1.0`):** Adopt native Mach-O socket execution + multi-accept TCP pooling as Sassembly OS networking lands (`v1.3+`) to lift live `pgwire` TCP throughput from `~800–1,800 TPS` (VM, 500-txn runs) → `10,000+ TPS` (native `arm64`). `v0.9.5` queued clients in `kosha-front`; `v0.9.6` serves several at once (`--sessions N`, one server process per client), but they take turns, so there is still no parallel speed-up.
5. **Unbounded Multi-MB/GB Paged Storage & HNSW (→ `v1.0`):** `v0.9.5` raised the pool from `4,096` to `32,768` rows; `v0.9.6` reuses transaction ids (the old limit of `16,383` write transactions per database is gone) and lets dynamic tables grow to `32,768` rows. PostgresBench Scale 1 (`100K` accounts) and Scale 10 (`1M` accounts) still need storage that is not held whole in memory.
