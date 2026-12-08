# कोषDB (KoshaDB) `v0.9.1` vs. PostgreSQL `17.12` — PostgresBench-Style Performance Report

> **Methodology Reference:** Modeled after ClickHouse's open-source [**PostgresBench**](https://clickhouse.com/blog/postgresbench) philosophy — **100% reproducible scripts, real local PostgreSQL `17.12` + `pgbench` on matched hardware, exact result cross-verification, tail latencies (`P50`/`P95`/`P99`), and full disclosure of every architectural boundary and trade-off.**

---

## 1. Benchmark Architecture & Executive Summary

**कोषDB (`KoshaDB`) `v0.9.1`** is a unified multi-model database (**MVCC Relational + 256-Entry Inline-XOR Castagnoli CRC-32C + 8 Native PG Types + Dynamic `CREATE TABLE` + `JSONB ->>` + `pgvector` Vectors + Apache AGE Property Graphs + Hybrid GraphRAG + Extended Query `pgwire` v3.0 + `SCRAM-SHA-256` / `.pem` Auth, Tenant RLS & Hash-Chained Audit**) written **100% in pure Sanskrit Sassembly `v1.2.1` (`.t1`)** — **zero Python, zero C, zero Rust, zero OpenSSL, zero FPU/float dependencies** — compiled natively to Apple Silicon Mach-O `arm64`.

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

| Benchmark Tier (All Outputs Cross-Verified Identical) | कोषDB (`KoshaDB` `v0.9.1`) | PostgreSQL `17.12` (Same Host) | Winner & Factor |
|---|---:|---:|---|
| **Native Embedded TPC-B (`100K` 5-stmt txns, batch CRC-32C)** | **`5,000,000 TPS`** (`0.20 µs/txn`, `10K` cold=`1,000K TPS`) | `6,609 TPS` (`-c 1`) / `22,564 TPS` (`-c 16`, per-tx `fdatasync`) | **KoshaDB** (embedded in-process); **PG17** (multi-client ACID `fdatasync`) |
| **Live TCP Wire TPC-B (`50` txns, Simple Query via `psql 17.12`)** | **`294–1,000 TPS`** (`0.05–0.17 s` over 3 runs, **`1.45M` insns** — `10.5×` fewer insns than `v0.8.1`) | **`1,666.7 TPS`** (`0.03 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (KoshaDB wall time is `yantra-run` host I/O, and noisy) |
| **Live TCP Wire TPC-B (`500` txns sustained via `psql 17.12`)** | **`1,282–1,786 TPS`** (`0.28–0.39 s` over 3 runs, **`11.49M` insns = `22.3K`/txn**) | **`5,556–6,250 TPS`** (`0.08–0.09 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (awaits native Mach-O TCP in Sassembly) |
| **Live TCP Wire TPC-B (`50` txns, Extended `\bind` `PQexecParams`)** | **`625–833 TPS`** (`0.06–0.08 s` over 3 runs, **`2.11M` insns**, `'P'/'B'/'D'/'E'/'S'`) | **`2,500.0 TPS`** (`0.02 s`, native C TCP + WAL) | **PostgreSQL `17.12`** (full Extended Query parity) |
| **Relational OLTP Workload A (`20` runs: MVCC + `JOIN` + `GROUP BY` + `ORDER BY`)** | **`8.5 ms`** avg (cold OS + 256-table CRC-32C SSD; `7.5–9.5 ms` over 8 runs) | `25.0 ms` avg (warm server; `23.0–30.0 ms`) | **KoshaDB (`2.94×` faster)** |
| **Relational Scale B (`1,000` inserts + index + `10,000` PK lookups + `CHECKPOINT`)** | **`13.0 ms`** avg (`175,075,000` sum; `12.0–14.0 ms` over 8 runs) | `40.0 ms` avg (`37.0–46.0 ms`) | **KoshaDB (`3.08×` faster)** |
| **Relational Scale C (`4,000` inserts + index + `20,000` PK lookups + `CHECKPOINT`)** | **`21.0 ms`** avg (`800,150,000` sum; `20.0–23.0 ms` over 8 runs) | `47.0 ms` avg (`45.0–54.0 ms`) | **KoshaDB (`2.24×` faster)** |
| **Complex Analytical SQL `Q1–Q5` (`400` complex queries/run)** | **`15.0 ms`** E2E (**`8.0 ms`** compute) | `38.0 ms` E2E (`17.50 ms` compute) | **KoshaDB (`2.53×` E2E / `2.19×` compute)** |
| **Mixed OLTP+OLAP `Q6` (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`7.0 ms`** | `26.0 ms` | **KoshaDB (`3.71×` faster)** |
| **Vector Similarity & ANN (`500×16d`: `50×` L2 + `50×` Cos + Index + `50×` KNN)** | **`23.0 ms`** E2E (**`19.0 ms`** compute; L2²=`20,799,129`) | `59.49 ms` compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **KoshaDB (`3.13×` faster compute)** |
| **Property Graph (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijk + PR)** | **`29.0 ms`** E2E (**`25.0 ms`** compute; `1,691` / `249`) | `3,302.00 ms` (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **KoshaDB (`132×` faster compute)** |
| **Active Memory Footprint (RSS)** | **`4.16–4.66 MB`** peak RSS (`1.59 MB` footprint) | `33.86–43.80 MB` active cluster RSS | **KoshaDB (`7–10×` less RAM)** |
| **Deterministic TCP Replay (`--events`)** | **Built-in (bit-exact retired steps & SHA-256)** | Not supported | **KoshaDB (Native)** |

> [!NOTE]
> **`v0.9.2` check (`2026-12-09`):** all four tiers were re-run once on the `v0.9.2` build and every result fell inside the ranges below (Workload A/B/C `8.0` / `12.0` / `23.0 ms`; `Q1–Q5` `16.0 ms`, `Q6` `7.0 ms`; vector `23.0 ms`, graph `27.0 ms`; live wire `625` / `1,613` / `833 TPS` at `1,451,342` / `11,511,580` / `2,110,313` instructions, i.e. `+0.2%`). The tables therefore keep the `v0.9.1` medians. What `v0.9.2` did change is password hashing, which no benchmark tier exercises: a 4096-iteration `PBKDF2-HMAC-SHA256` verifier went from over `800M` instructions to `215.7M` (`0.08 s` native, `1.0 s` under `yantra-run`). Build sizes are now `339 KB` engine ELF64 (`346,909 B`), `327 KB` `pgwire` ELF64 (`334,744 B`), `14,520` source lines, `26` test groups.
>
> **How the `v0.9.1` numbers were taken (re-measured `2026-12-09`):** every tier was run `3` times (`make bench` `8` times) and the table reports the median, with the observed range where it matters. KoshaDB wall-clock figures come from `/usr/bin/time`, which resolves `10 ms` across a 10- or 20-run batch, so per-run values are quantised to `0.5–1.0 ms`; a `1 ms` difference between releases is inside that resolution. Retired-instruction counts are deterministic and identical on every run. `v0.9.0`/`v0.9.1` added authentication and audit code only; the benchmark paths run without a role catalog, so the differences from the `v0.8.3` report are run-to-run and host variation, not engine changes.

---

## 2. Test Environment & Reproducibility

Every number in this report was measured locally with zero synthetic extrapolation:

- **Host:** Apple M5 Max (`18` CPU cores, `Darwin arm64`), local Apple SSD
- **KoshaDB:** `v0.9.1` (`13` pure `.t1` engine modules, `8,959` lines + `4,956`-line `pgwire` v3.0 Simple & Extended Query server = `13,915` lines; `319 KB` ELF64 (`326,749 B`) → `7.3 MB` native Mach-O `arm64`; `303 KB` `pgwire` ELF64 (`310,344 B`); full compile `3.5–4.0 s`)
- **PostgreSQL:** Official Homebrew `PostgreSQL 17.12` + `pgbench 17.12` + `psql 17.12`, freshly initialized ephemeral cluster (`shared_buffers=256MB`, loopback `127.0.0.1`, `--auth=trust`)
- **Reproduce Everything With 5 Commands:**
  ```bash
  make test             # 24 verification groups (incl. SCRAM-SHA-256, .pem auth, ringfence, RLS, audit, live psql 17.12 Simple + Extended \bind, Vector, Cypher, GraphRAG & replay)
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
    bar [6609, 10562, 9462, 6435, 22564]
    line [6609, 10562, 9462, 6435, 22564]
```

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Scale-1 Tail Latencies (ms) — P50 vs P95 vs P99"
    x-axis ["1 Client", "8 Clients", "16 Clients"]
    y-axis "Latency (ms)" 0 --> 9
    line [0.144, 0.570, 1.143]
    line [0.171, 1.857, 5.014]
    line [0.289, 2.642, 7.621]
```
*(Bottom line = `P50`; Middle line = `P95`; Top line = `P99` — clearly showing Scale-1 single-branch lock contention raising `P99` from `0.289 ms` to `7.621 ms` at `16` clients, which disappears at Scale 10 with 10 branches where `P99` drops back to `1.544 ms` at `22,564 TPS`. Values are from the first of three runs; across the three, TPS varied by under `4%` per configuration and the `-c 1` `P99` ranged `0.178–0.289 ms`.)*

| PostgreSQL `17.12` Configuration | Dataset Size | Total Txns | Throughput (TPS) | Avg Latency | P50 Latency | P95 Latency | P99 Latency |
|---|---|---:|---:|---:|---:|---:|---:|
| `pgbench -s 1 -c 1 -j 1 -M prepared` | `100K` rows (~15 MB) | `66,106` | **`6,609.4 TPS`** | `0.151 ms` | `0.144 ms` | `0.171 ms` | `0.289 ms` |
| `pgbench -s 1 -c 8 -j 4 -M prepared` | `100K` rows (~15 MB) | `105,606` | **`10,562.3 TPS`** | `0.757 ms` | `0.570 ms` | `1.857 ms` | `2.642 ms` |
| `pgbench -s 1 -c 16 -j 8 -M prepared` | `100K` rows (1 branch lock) | `94,527` | **`9,461.5 TPS`** | `1.691 ms` | `1.143 ms` | `5.014 ms` | `7.621 ms` |
| `pgbench -s 10 -c 1 -j 1 -M prepared` | `1M` rows (~150 MB) | `64,353` | **`6,434.5 TPS`** | `0.155 ms` | `0.151 ms` | `0.176 ms` | `0.211 ms` |
| `pgbench -s 10 -c 16 -j 8 -M prepared` | `1M` rows (10 branches) | `225,486` | **`22,564.4 TPS`** | `0.709 ms` | `0.648 ms` | `1.105 ms` | `1.544 ms` |

### 3.2 KoshaDB TPC-B: `v0.8.1` → `v0.8.2` → `v0.8.3` → `v0.9.1` Instruction Trajectory

Across **`v0.8.2` + `v0.8.3`**, profiling the live `pgwire` TCP path drove retired VM instructions per 50-txn TPC-B run down by **`10.8×`** (`15.26M` → `2.60M` → **`1.42M`**) and marginal per-transaction cost down from **`231,117` → `45,522` → `22,278` instructions/txn**:
- **`v0.8.2`:** Lazy startup + `1,408 B` page reads + dirty-page-only CRC-32C `COMMIT` (10 file writes → 1) + zero-alloc `फपा१/२/३` + O(1) `SELECT ... WHERE id = N` + full Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`).
- **`v0.8.3`:** **256-entry byte-table inline-XOR Castagnoli CRC-32C** + **fully unrolled `अष्टलेखः`/`अष्टपठनम्`** (`crc32c.t1`, also cutting native `arm64` 4K Scale C from `28.0 ms → 24.0 ms`!), zero-alloc `अङ्कप्रारूपम्`, O(1) `UPDATE t SET val1 = V WHERE id = ID` fast-path, and direct-MMIO wire framing (`तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `आदेशप्रकारप्रेषणम्`, `'Q'` loop).
- **Wall clock is host I/O, not VM instructions (`v0.8.3` observation, re-checked on `v0.9.1`):** In `v0.8.3`, halving 500-txn VM instructions from `23.17M` (`v0.8.2`) → `11.44M` left wall time unchanged at `0.60 s` (`833.3 TPS`), which showed that `yantra-run`'s host-side per-byte `--record-events` logging (`115 KB` of byte events) plus 500 APFS `open/write/close` rewrites dominates live TCP wall time. The `v0.9.1` re-measurement supports the same reading from the other side: with the instruction count essentially unchanged (`11.49M`), the same 500 transactions took `0.28–0.39 s` across three runs (`1,282–1,786 TPS`), and the 50-txn run took `0.05–0.17 s`. Wall time moves by `2×–3×` between runs and sessions while the instruction count does not move at all. The `0.60 s` figure should therefore not be read as a fixed floor. On native Apple M5 Max `arm64` (`~3.5 GIPS`), `22,313` instructions/txn would execute in **`~6 µs/txn`**; that figure is an estimate from the instruction count, not a measurement.
- **`v0.9.1`:** Authentication, ringfencing, row-level security and audit were added to the `pgwire` server. The benchmark session runs without a role catalog, and the added checks raise the 50-txn run from `~1.42M` to `1,448,035` instructions (about `+2%`); marginal cost per transaction is `22,313` instructions (`v0.8.3`: `22,278`). An authenticated `SCRAM-SHA-256` login is a separate one-time cost of roughly `15–30M` instructions per session at the test iteration count and is not part of this benchmark.

```mermaid
xychart-beta
    title "Live pgwire 50-Txn TPC-B Instruction Reduction Across Releases (Millions — Lower is Better)"
    x-axis ["v0.8.1 (Eager 8-Page)", "v0.8.2 (Dirty-Page + Lazy)", "v0.8.3 (256-Table CRC + Fast-Path)", "v0.9.1 (+ Auth & Audit)"]
    y-axis "Million Retired VM Instructions" 0 --> 16
    bar [15.26, 2.60, 1.42, 1.45]
    line [15.26, 2.60, 1.42, 1.45]
```

| Execution Path | Workload | Throughput (TPS) | Avg / Tail Latency & Retired VM Steps | Peak RSS | Durability Scope |
|---|---|---:|---|---:|---|
| **KoshaDB Native `arm64` (`tpcb 10000`, 20 cold runs)** | `10,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`1,000,000 TPS`** | avg `10.0 ms` \| P50 `10.0 ms` \| P95 `10.0 ms` \| P99 `10.0 ms` (per 10K batch; one of three runs had one `20 ms` sample → avg `10.5 ms`) | **`4.66 MB`** | Batch CRC-32C checkpoint |
| **KoshaDB Native `arm64` (`tpcb 100000`, sustained)** | `100,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`5,000,000 TPS`** | `0.02 s` total (**`0.20 µs/txn`**; `0.02 s` is two ticks of the `10 ms` timer) | **`4.66 MB`** | Batch CRC-32C checkpoint |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.1` (`50` txns, baseline)** | `50` Simple Query TPC-B txns over loopback TCP | `138.9 TPS` | `0.36 s` (`15,257,169` insns, `231.1K`/txn) | `~4 MB` | Per-`COMMIT` 8-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.2` (`50` / `500` txns)** | Simple Query TPC-B txns over loopback TCP | `555.6` / `833.3 TPS` | `0.09 s` (`2.60M`) / `0.60 s` (`23.17M` = `45.5K`/txn) | `~4 MB` | Per-`COMMIT` dirty-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.3` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `500–556` / `833.3 TPS` | `0.09–0.10 s` (`1.42M`) / `0.60 s` (`11.44M` = `22.3K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.1` (`50` / `500` txns, 3 runs)** | Identical `50` / `500` Simple Query TPC-B txns | **`294–1,000` / `1,282–1,786 TPS`** | **`0.05–0.17 s`** (**`1.45M`**) / **`0.28–0.39 s`** (**`11.49M` = `22.3K`/txn, `10.5×` fewer than `v0.8.1`**) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.1` (`50` txns, Extended `\bind`, 3 runs)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`625–833 TPS`** | **`0.06–0.08 s`** (**`2.11M` insns**; `v0.8.3`: `2.08M`) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → PostgreSQL `17.12` (`50` / `500` / Ext)** | Identical `50` / `500` / Extended `\bind` via `psql -f` | **`1,666.7` / `5,556–6,250` / `2,500.0 TPS`** | `0.03 s` / `0.08–0.09 s` / `0.02 s` (native C TCP) | `33.86 MB` | Per-`COMMIT` `fdatasync` WAL |

> [!IMPORTANT]
> **Transparent Disclosure on `pgbench` Multi-Client Concurrency:** Official `pgbench 17.12` completes the `pgwire` v3.0 startup handshake directly against `kosha_pg.elf` (`pgbench (17.12, server 17.0)`), then attempts to open a second TCP connection (`client 0`). Because `yantra-run --listen` currently accepts one connection per process for deterministic event logging (`--record-events`), multi-client `pgbench -c N` concurrency (`-c 16` / `-c 256`) is an area where **PostgreSQL `17.12` decisively leads today** and is tracked on the `v1.0` roadmap.

---

## 4. Tier 2 & 3 — Relational Scale & Complex SQL Analytics (`make bench` & `make bench-complex`)

### 4.1 End-to-End Workload Latency Comparison (`ms`, Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency Comparison (ms — Lower is Better)"
    x-axis ["OLTP A (20-run)", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 65
    bar [8.5, 13.0, 21.0, 15.0, 7.0, 23.0]
    bar [25.0, 40.0, 47.0, 38.0, 26.0, 59.5]
```
*(Bar 1 = KoshaDB `v0.9.1` Native `arm64`; Bar 2 = Local PostgreSQL `17.12`. The vector pair compares KoshaDB end-to-end against PostgreSQL in-engine compute, as in the table in section 5.)*

### 4.2 Complex Analytical Queries `Q1–Q5b`: Pure Compute Breakdown (`ms`)

```mermaid
xychart-beta
    title "Complex SQL Q1-Q5b Pure Compute (ms — Lower is Better)"
    x-axis ["Q1 Hash JOIN", "Q2 GROUP BY", "Q3 B+Tree Range", "Q4 Top-20 Heap", "Q5b Subquery"]
    y-axis "Pure Compute (ms)" 0 --> 6.5
    bar [1.0, 1.0, 2.0, 3.0, 2.0]
    bar [2.83, 2.77, 3.44, 2.99, 5.47]
```
*(Bar 1 = KoshaDB `v0.9.1`, computed as total minus the `7.0 ms` reload baseline and therefore quantised to `1 ms`; Bar 2 = PostgreSQL `17.12` `clock_timestamp()`. The Binary Min-Heap introduced in `v0.7.1` brought `Q4` from `7.0 ms` down to `3.0 ms`, against PG17's `2.99 ms`.)*

### 4.3 Optimization Trajectory: `Q4` Top-20 & `Q1–Q5` Combined Across Releases

```mermaid
xychart-beta
    title "Complex Query Optimization Trajectory (ms — v0.7.0 vs v0.7.1-v0.9.1 vs PG 17.12)"
    x-axis ["Kosha v0.7.0 (Sorted Insert)", "Kosha v0.7.1-v0.9.1 (Min-Heap)", "PostgreSQL 17.12"]
    y-axis "Milliseconds (ms)" 0 --> 40
    line [7.0, 3.0, 2.99]
    line [20.0, 15.0, 38.0]
```
*(Lower line = `Q4` Top-20 pure compute; Upper line = Combined `Q1–Q5` 400-query end-to-end wall clock)*

| Query (Exact Identical Checksum Verified) | KoshaDB Pure Compute (`Total − 7.0 ms` reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`) | Speedup |
|---|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **`~1.0 ms`** | `2.83 ms` | **`~2.8×`** |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~1.0–2.0 ms`** | `2.77 ms` | **`~1.4–2.8×`** |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~1.0–2.0 ms`** | `3.44 ms` | **`~1.7–3.4×`** |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (Binary Min-Heap, `20` / `497,150`) | **`~3.0–4.0 ms`** | `2.99 ms` | **Parity to PG17 `1.3×` faster** |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `405.19 ms` *(SubPlan)* | **`~200×`** |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `5.47 ms` | **`~2.7×`** |
| **Q1–Q5 Combined (`400` queries/run, fair Q5b)** | **`8.0 ms`** (`15.0 ms` E2E, identical in all 3 runs) | `17.50 ms` (`38.0 ms` E2E) | **`2.19×` compute / `2.53×` E2E** |
| **Q6: Mixed OLTP+OLAP (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`)** | **`7.0 ms`** E2E | `26.0 ms` E2E | **`3.71×` E2E** |

*(Per-query KoshaDB compute is a difference of two timings that each resolve `1 ms`, so single queries are shown as the range seen over 3 runs. The combined `Q1–Q5` figure is the reliable one. `Q6` at `7.0 ms` equals the reload baseline at this resolution, i.e. its compute cost is under `1 ms`.)*

---

## 5. Tier 4 — Multi-Model Vector (`pgvector`) & Property Graph (Apache AGE) (`make bench-vec-graph`)

### 5.1 Vector Benchmark Breakdown (`500×16d` — Where PostgreSQL `17.12`'s `59.49 ms` Goes)

```mermaid
pie showData
    title PostgreSQL 17.12 Vector Benchmark Breakdown (59.49 ms Total vs KoshaDB 19.0 ms)
    "SQL Exact 50x Cosine (ms)" : 50.63
    "C-cube GiST Index Build (ms)" : 3.49
    "C-cube GiST 50x L2 (ms)" : 2.87
    "C-cube Exact 50x L2 (ms)" : 2.51
```

### 5.2 Property Graph Traversal (`500V / 2,000E` — Native CSR vs. SQL `WITH RECURSIVE`)

```mermaid
xychart-beta
    title "Property Graph 500V/2,000E Pure Compute (ms — Lower is Better, 132x Speedup)"
    x-axis ["KoshaDB v0.9.1 (CSR+MATCH+BFS+Dijk+PR)", "PostgreSQL 17.12 (2-Hop + BFS CTE)"]
    y-axis "Pure Compute (ms)" 0 --> 3400
    bar [25.0, 3302.0]
```

| Workload (Exact Verified Output) | KoshaDB `v0.9.1` (`सदिशकोषः` / `आलेखकोषः`) | PostgreSQL `17.12` (Same Host) | Speedup |
|---|---:|---:|---:|
| **Vector `500×16d`:** `50×` Exact L2 `<->` + `50×` Exact Cosine `<=>` + Index Build + `50×` Indexed Top-10 | **`23.0 ms`** E2E (**`19.0 ms`** compute after the `4.0 ms` spawn baseline; L2²=`20,799,129`, IVFFlat `22,152,977`; `22.0–23.0 ms` over 3 runs) | **`59.49 ms`** compute (C `cube` L2 `2.51 ms` + SQL Cosine `50.63 ms` + GiST build `3.49 ms` + GiST `2.87 ms`; L2²=`20,799,129`; `59.40–62.23 ms` over 3 runs) | **`3.13×` faster compute** |
| **Graph `500V / 2,000E`:** CSR Build + `100×` 2-hop `MATCH` (`1,691`) + `50×` BFS `shortestPath` (`249`) + `50×` Dijkstra (`982`) + 10-iter PageRank | **`29.0 ms`** E2E (**`25.0 ms`** compute, which includes Dijkstra & PageRank; `29.0–30.0 ms` over 3 runs) | **`3,302.00 ms`** (`WITH RECURSIVE` `100×` 2-hop `7.42 ms` + `50×` BFS `3,294.58 ms` alone; `3,252–3,545 ms` over 3 runs) | **`132×` faster compute** |

*(PostgreSQL's vector side uses the bundled `cube` extension with a GiST index and a SQL cosine expression, because the `pgvector` extension is not installed on this host. A `pgvector` build would be expected to be faster on the cosine step, which is `85%` of PostgreSQL's time here. The graph side compares KoshaDB's compiled CSR traversal against a `WITH RECURSIVE` query with no visited set, not against Apache AGE.)*

---

## 6. Resource Efficiency & Scale Growth (`v0.3 → v0.9.1`)

```mermaid
pie showData
    title Active RAM Footprint (RSS in MB — Lower is Better)
    "KoshaDB v0.9.1 (4.16 MB)" : 4.16
    "PostgreSQL 17.12 Cluster (43.80 MB)" : 43.80
```

```mermaid
pie showData
    title Binary & Package Footprint (MB — Lower is Better)
    "KoshaDB Native Mach-O (7.3 MB)" : 7.3
    "PostgreSQL 17.12 Homebrew Bottle (76.7 MB)" : 76.7
```

```mermaid
xychart-beta
    title "KoshaDB Row Capacity Scaling Across Releases (Tuples)"
    x-axis ["v0.3", "v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.2", "v0.8.0", "v0.9.1"]
    y-axis "Max MVCC Tuples" 0 --> 4500
    bar [64, 256, 256, 256, 1024, 4096, 4096, 4096]
    line [64, 256, 256, 256, 1024, 4096, 4096, 4096]
```

---

## 7. Honest Scorecard: Where KoshaDB Wins vs. Where PostgreSQL `17.12` Leads

| Dimension | कोषDB (`KoshaDB` `v0.9.1`) | PostgreSQL `17.12` |
|---|---|---|
| **Cold Boot & Single-Process Latency** | **Wins (`8.5 ms` cold OS + CRC-32C)** | `25.0 ms` warm client round-trip |
| **RAM & Binary Footprint** | **Wins (`4.16 MB` RSS, `319 KB` ELF64 / `7.3 MB` Mach-O, `3.5–4.0 s` build)** | `34–44 MB` RSS, `76.7 MB` bottle, multi-minute build |
| **Embedded In-Process Throughput & Analytics** | **Wins (`2.2×–3.1×` faster compute; `5M TPS` batch)** | General-purpose client/server overhead |
| **Property Graph Traversal (BFS/Dijkstra/PageRank)** | **Wins (`132×` faster via native `O(V+E)` CSR)** | `WITH RECURSIVE` explores exponential paths without visited bitset |
| **Deterministic Replay & Zero Dependencies** | **Wins (`--events` bit-exact replay; zero C/Python/OpenSSL)** | Non-deterministic multi-process server |
| **Live TCP Wire Throughput (`psql` / `pgbench`)** | `294–1,786 TPS` (`yantra-run` VM; wall time varies `2×–3×` run to run) | **Wins (`1,667–22,564 TPS` native C TCP)** |
| **High Concurrency (`-c 16` to `-c 256` clients)** | Single-accept TCP server today | **Wins (`22,564 TPS` at `-c 16`, scales to `256+` clients)** |
| **Dataset Scale (`100 GB–500 GB` Disk-Bound)** | `4,096` rows, `512` vectors, `512V/2,048E` graph | **Wins (unbounded multi-TB 8 KB `fdatasync` NVMe pages)** |
| **Full ANSI SQL Cost-Based Optimizer & Data Types** | 8 PG Types + `NULL` + `CREATE TABLE` + `JSONB ->>` + Extended Query | **Wins (40+ types, arbitrary CTEs, window functions, SQL:2023)** |
| **Authentication & Session Security** | `SCRAM-SHA-256`, `.pem` tokens, signed-proxy ringfence, dept RLS, hash-chained audit; one client per process, no TLS, account locks cannot expire (no clock) | **Wins (TLS, `pg_hba.conf`, GSSAPI/LDAP/cert auth, per-table RLS policies, multi-client)** |

---

## 8. Roadmap Derived Directly From This Benchmark (`v0.8.x` → `v1.0 GA`)

1. **✅ Shipped in `v0.8.1` — PostgreSQL Type System & Dynamic Catalog:** Added 8 native PG Type OIDs (`BIGINT`, `BOOL`, fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB` with live `->> 'key'`, `BYTEA`), SQL `NULL`, `CREATE/DROP TABLE`, and `pg_tables`.
2. **✅ Shipped in `v0.8.2` + `v0.8.3` — Live TCP Wire Acceleration (`10.8×` fewer VM insns) & 256-Entry Inline-XOR CRC-32C:** Replaced eager startup & 10-file `COMMIT` with lazy init, dirty-page-only 256-table inline-XOR Castagnoli CRC-32C `COMMIT`, unrolled uint64 codecs (speeding up 4K native Scale C from `28.0 ms → 24.0 ms`!), zero-alloc formatters, O(1) `SELECT`/`UPDATE` fast-paths, direct-MMIO wire framing, `SET`, and full Extended Query Protocol (`'P'`/`'B'`/`'D'`/`'E'`/`'C'`/`'S'`), cutting per-txn cost to **`22,278` instructions (`~6 µs` native `arm64`)** and reaching `yantra-run`'s host I/O floor (`833 TPS`).
3. **✅ Shipped in `v0.9.0` + `v0.9.1` — Enterprise Identity With No Measurable Throughput Cost:** `SCRAM-SHA-256`, passwordless `.pem` tokens, signed-proxy IPv4 ringfencing, tenant RLS and a hash-chained audit ring added about `2%` to the 50-txn instruction count (`1.42M` → `1.45M`) and left every native workload within timer resolution of `v0.8.3`.
4. **Native Mach-O TCP Sockets & Multi-Client `pgbench -c N` (→ `v1.0`):** Adopt native Mach-O socket execution + multi-accept TCP pooling as Sassembly OS networking lands (`v1.3+`) to lift live `pgwire` TCP throughput from `~1,300–1,800 TPS` (VM, 500-txn runs) → `10,000+ TPS` (native `arm64`).
5. **Unbounded Multi-MB/GB Paged Storage & HNSW (→ `v1.0`):** Scale beyond `4,096` rows to run PostgresBench Scale 1 (`100K` accounts) and Scale 10 (`1M` accounts) natively.
