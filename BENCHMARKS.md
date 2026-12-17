# कोषDB (KoshaDB) `v0.9.29` (measured on `v0.9.28` and `v0.9.10`) vs. PostgreSQL `17.12` — PostgresBench-Style Performance Report

> **Read this first (`v0.9.29`):**
> - **`v0.9.29` was not re-run as a whole.** Its one engine change (the CLI grows its page arrays once) lowers the CLI's memory and instruction counts; output and files are unchanged. Its figures for the embedded TPC-B are in the notes of section 1.1. The other wall times of section 1.1 are `v0.9.28`'s.
> - **Section 1.1 is new: every tier re-run on `v0.9.28` (`2026-12-15`).** The rest of section 1, and sections 3.1, 3.2, 4, 5, 6 and 7, are still the `v0.9.10` report (`2026-12-11`). Section 3.3 was added with `v0.9.14` to `v0.9.27` (`2026-12-12` and `2026-12-13`); its PostgreSQL figures were measured then, with `initdb` defaults.
> - **PostgreSQL was not tuned.** Only Tier 1 (`tests/postgresbench.sh`) starts it with `shared_buffers=256MB`. Tiers 2 to 4 (`tests/bench.sh`, `tests/bench_complex.sh`, `tests/bench_vec_graph.sh`) and section 3.3 use `initdb`'s defaults.
> - **Only PostgreSQL was measured.** No other database, MySQL included, appears in any script in this repository.
> - **Workloads B and C are not lookup timings.** Each figure is one timed batch: inserts, an index build, primary-key lookups and a checkpoint together (section 4).
> - **The `VACUUM` in Workload A and `Q6` is the embedded engine's.** KoshaDB runs both workloads in the CLI image, in process. The `pgwire` server has no `VACUUM`: it answers `VACUUM` with `statement not supported`. Its own `DELETE`s and `UPDATE`s leave no dead rows; dead rows from the CLI's transactions are removed by the CLI command `vacuum` (see [docs/reference.md](docs/reference.md)). PostgreSQL runs `VACUUM` in Workload A and `VACUUM FULL` in `Q6`.

> **Methodology Reference:** Modeled after ClickHouse's open-source [**PostgresBench**](https://clickhouse.com/blog/postgresbench) philosophy — **100% reproducible scripts, real local PostgreSQL `17.12` + `pgbench` on matched hardware, exact result cross-verification, tail latencies (`P50`/`P95`/`P99`), and full disclosure of every architectural boundary and trade-off.**

---

## 1. Benchmark Architecture & Executive Summary

**कोषDB (`KoshaDB`) `v0.9.10`** is a unified multi-model database (**MVCC Relational + 256-Entry Inline-XOR Castagnoli CRC-32C + 8 Native PG Types + Dynamic `CREATE TABLE` + `JSONB ->>` + `pgvector` Vectors + Apache AGE Property Graphs + Hybrid GraphRAG + Extended Query `pgwire` v3.0 + `SCRAM-SHA-256` / `.pem` / `Ed25519` Auth, Tenant RLS & Hash-Chained Audit**) written **100% in pure Sanskrit Sassembly `v1.2.1` (`.t1`)** — **zero Python, zero C, zero Rust, zero OpenSSL, zero FPU/float dependencies** — compiled natively to Apple Silicon Mach-O `arm64`.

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

### 1.1 Re-measured on `v0.9.28` (`2026-12-15`)

Every tier was run `3` times on the `v0.9.28` build, one tier at a time, on the same Apple M5 Max, on AC power with `powermode 0`; medians, with the range where it matters. The load average was `5.4` at the start (`15.5` over the minute before, from a test run that had just finished). PostgreSQL `17.12` as in section 2: `shared_buffers=256MB` for Tier 1 only, `initdb` defaults for Tiers 2 to 4. Every result was cross-checked as before.

| Tier | KoshaDB `v0.9.28` | PostgreSQL `17.12` | Ratio | `v0.9.10` ratio |
|---|---:|---:|---|---|
| Workload A (`20` runs) | `9.5 ms` | `23.5 ms` | KoshaDB `2.47×` | `2.39×` |
| Workload B, one timed batch (`1,000` inserts + index + `10,000` lookups + checkpoint) | `29.0 ms` (`v0.9.10`: `16.0`) | `41.0 ms` | KoshaDB `1.41×` | `2.88×` |
| Workload C, one timed batch (`4,000` inserts + index + `20,000` lookups + checkpoint) | `37.0 ms` (`v0.9.10`: `26.0`) | `46.0 ms` | KoshaDB `1.24×` | `1.96×` |
| `Q1–Q5` (`400` queries per run), compute / end to end | `8.0` / `18.0 ms` | `17.50` / `36.0 ms` | KoshaDB `2.19×` / `2.00×` | `2.01×` / `2.28×` |
| `Q6` (KoshaDB in-process vacuum, PostgreSQL `VACUUM FULL`) | `8.0 ms` | `23.0 ms` | KoshaDB `2.88×` | `3.22×` |
| Vector `500×16d`, compute | `18.0 ms` (`22.0` end to end) | `58.98 ms` | KoshaDB `3.28×` | `3.20×` |
| Graph `500V/2,000E`, compute | `23.0 ms` (`27.0` end to end) | `3,224.54 ms` (`WITH RECURSIVE`, no visited set) | KoshaDB `140×` | `136×` |
| Embedded TPC-B, `tpcb 100000` / `tpcb 10000` cold | `3.33M TPS` (`0.03 s`) / `20.0 ms` per run (`500K TPS`) | — | — | `5.0M` / `1.0M TPS` |
| Live wire TPC-B, `50` txns Simple / `500` txns / `50` Extended (`yantra-run`) | `556` / `794` / `455 TPS` (`278–556`, `758–848`, `385–556`); `2,015,877` / `17,613,459` / `3,133,743` VM instructions | `2,500` / `6,250` / `2,500 TPS` | PostgreSQL | PostgreSQL |
| `pgbench -M prepared`: s1 c1 / s1 c8 / s1 c16 / s10 c1 / s10 c16 | — | `7,001` / `10,709` / `9,493` / `6,825` / `22,877 TPS` | — | — |
| Memory: KoshaDB CLI peak RSS (`make bench`), embedded TPC-B peak RSS; PostgreSQL benchmark cluster | `6.39 MB`, `13.58 MB` | `65.25 MB` (`make bench`), `61.53 MB` (`make postgresbench`) | KoshaDB `10.2×` less (CLI) | `11.0–12.3×` |

What changed since `v0.9.10`:
- **Workloads B and C are slower.** Since `v0.9.23` the CLI places rows on page `id mod 64`, as the server does since `v0.9.21`, so a commit rewrites about 1/64 of the table. A fresh table of `1,000` rows is now `64` page files of about 660 octets instead of `8` of 5,040, and each run of these workloads starts from an empty directory. Creating a small file costs about `0.15 ms` on this host and deleting one about `0.06 ms` (measured outside KoshaDB); the benchmark's own `rm -rf` between runs is inside the timed loop. Together that is about `12 ms` of the `13 ms` added to Workload B. `v0.9.23` also made the index sort slow on this layout (`v0.9.27`: B `31.0 ms`, C `44.0 ms`); `v0.9.28` fixes the sort (CHANGELOG).
- **The embedded TPC-B is slower and larger** (`3.33M` against `5.0M TPS` sustained, `13.58` against `5.31–5.62 MB` peak RSS). Looked into for `v0.9.29`: the transactions cost what they cost before (`7.12M` VM instructions for `10,000` on `v0.9.22` and `v0.9.28`); the difference is fixed per run and comes from `v0.9.23`'s `64`-page layout. The CLI grew its arrays one page at a time, `56` copies (`v0.9.29` grows them once: `13.58` → `8.64 MB`, `33.1M` → `28.5M` instructions for `tpcb 10000`, wall time unchanged within noise). The final checkpoint creates `64` page files instead of `8`, about `15 ms` more per run on this host (about `0.30 ms` per page file, nearly all of it the file write itself), and is not changed. These figures time that fixed part more than the transactions: `100,000` transactions take only `7–17 ms` more than `10,000` in these runs.
- **The live wire sessions cost more VM instructions:** `+20.4%` for `50` Simple Query transactions (`1,673,881` in `v0.9.10`), `+19.3%` for `500`, `+14.4%` Extended. Their wall time did not change beyond its usual spread.
- **PostgreSQL measured `4–9%` faster** than on the `v0.9.10` day in `pgbench`, and `3–21%` faster in Tiers 2 and 3.

### 1.2 The `v0.9.10` report (`2026-12-11`)

| Benchmark Tier (All Outputs Cross-Verified Identical) | कोषDB (`KoshaDB` `v0.9.10`) | PostgreSQL `17.12` (Same Host) | Winner & Factor |
|---|---:|---:|---|
| **Native Embedded TPC-B (`100K` 5-stmt txns, batch CRC-32C)** | **`5,000,000 TPS`** (`0.20 µs/txn`, timer-quantised, all 3 runs; `10K` cold=`909K–1,000K TPS`, median `1,000K`) | `6,399 TPS` (`-c 1`) / `21,465 TPS` (`-c 16`, per-tx `fdatasync`) | **KoshaDB** (embedded in-process); **PG17** (multi-client ACID `fdatasync`) |
| **Live TCP Wire TPC-B (`50` txns, Simple Query via `psql 17.12`)** | **`263–556 TPS`** (`0.09–0.19 s` over 3 runs, median `294`; **`1.67M` insns**; `1.64M` in `v0.9.8`, `+1.95%`; `+0.07%` against `v0.9.9`) | **`1,667 TPS`** (`0.03 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (KoshaDB wall time is `yantra-run` host I/O, and noisy) |
| **Live TCP Wire TPC-B (`500` txns sustained via `psql 17.12`)** | **`714–820 TPS`** (`0.61–0.70 s` over 3 runs, median `725`; **`14.76M` insns = `29.1K`/txn**; `28.4K` in `v0.9.8`, `+2.3%` per session) | **`5,556 TPS`** (`0.09 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (awaits native Mach-O TCP in Sassembly) |
| **Live TCP Wire TPC-B (`50` txns, Extended `\bind` `PQexecParams`)** | **`250–278 TPS`** (`0.18–0.20 s` over 3 runs, median `263`; **`2.75M` insns**; `2.77M` in `v0.9.9`, `−0.8%`; `2.67M` in `v0.9.8`, `+2.7%`; `2.39M` in `v0.9.6`, `+14.8%`) | **`2,500 TPS`** (`0.02 s` in all 3 runs, native C TCP + WAL) | **PostgreSQL `17.12`** (full Extended Query parity) |
| **Relational OLTP Workload A (`20` runs: MVCC + `JOIN` + `GROUP BY` + `ORDER BY`)** | **`11.5 ms`** avg (cold OS + 256-table CRC-32C SSD; `11.0–11.5 ms` over 3 runs) | `27.5 ms` avg (warm server; `27.0–28.5 ms`) | **KoshaDB (`2.39×` faster)** |
| **Relational Scale B, one timed batch (`1,000` inserts + index build + `10,000` PK lookups + `CHECKPOINT`; not a lookup timing)** | **`16.0 ms`** avg (`175,075,000` sum; `16.0 ms` in all 3 runs) | `46.0 ms` avg (`45.0–46.0 ms`) | **KoshaDB (`2.88×` faster)** |
| **Relational Scale C, one timed batch (`4,000` inserts + index build + `20,000` PK lookups + `CHECKPOINT`; not a lookup timing)** | **`26.0 ms`** avg (`800,150,000` sum; `25.0–26.0 ms` over 3 runs) | `51.0 ms` avg (`51.0–52.0 ms`) | **KoshaDB (`1.96×` faster)** |
| **Complex Analytical SQL `Q1–Q5` (`400` complex queries/run)** | **`18.0 ms`** E2E (**`9.0 ms`** compute) | `41.0 ms` E2E (`18.10 ms` compute) | **KoshaDB (`2.28×` E2E / `2.01×` compute)** |
| **Mixed OLTP+OLAP `Q6` (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`; KoshaDB's in-process vacuum against PostgreSQL's `VACUUM FULL`)** | **`9.0 ms`** | `29.0 ms` | **KoshaDB (`3.22×` faster)** |
| **Vector Similarity & ANN (`500×16d`: `50×` L2 + `50×` Cos + Index + `50×` KNN)** | **`24.0 ms`** E2E (**`19.0 ms`** compute; L2²=`20,799,129`) | `60.75 ms` compute (C `cube` + SQL Cos + GiST, because `pgvector` is not installed on this host; L2²=`20,799,129`) | **KoshaDB (`3.20×` faster compute)** |
| **Property Graph (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijk + PR)** | **`30.0 ms`** E2E (**`25.0 ms`** compute; `1,691` / `249`) | `3,396.00 ms` (plain SQL `WITH RECURSIVE` with no visited set, not Apache AGE: 2-hop `7.49 ms` + BFS `3,388.63 ms`; `1,691` / `249`) | **KoshaDB (`136×` faster compute)** |
| **Active Memory Footprint (RSS)** | **`5.31–5.62 MB`** peak RSS (`1.67 MB` footprint) | `61.81 MB` (`make postgresbench`) / `65.53 MB` (`make bench`) benchmark cluster RSS: postmaster and its children, counted this way since `v0.9.10` | **KoshaDB (`11.0–12.3×` less RAM)** |
| **Deterministic TCP Replay (`--events`)** | **Built-in (bit-exact retired steps & SHA-256)** | Not supported | **KoshaDB (Native)** |

> [!NOTE]
> **How the `v0.9.10` numbers were taken (measured `2026-12-11`):** every tier was run `3` times on the merged `v0.9.10` build, one tier at a time, and the tables report the median, with the observed range where it matters. **The host was on AC power with `powermode 0` (Low Power Mode off)** before and after the runs; the load average was `2.8` before and `3.9` after. **KoshaDB's wall-clock figures are `1.0–2.0 ms` above the `v0.9.9` report** (Workload A `10.0` → `11.5 ms`, B `14.0` → `16.0`, C `25.0` → `26.0`, the complex tier's spawn-and-reload baseline `8.0` → `9.0`, graph `28.0` → `30.0`) **while the native instruction counts did not move** (table below, all three images measured the same day). PostgreSQL's own figures moved in the same direction (A `25.0` → `27.5 ms`, B `45.0` → `46.0`, C `50.0` → `51.0`, `Q1–Q5` `39.0` → `41.0`, `Q6` `25.0` → `29.0`; `pgbench` `-s 10 -c 16` `22,724` → `21,465 TPS`), so the ratios moved less than the KoshaDB times: A `2.50×` → `2.39×`, B `3.21×` → `2.88×`, C `2.00×` → `1.96×`. The cause of the KoshaDB step was not measured; the native Mach-O is printed as `12M` by the scripts (`11,822,720` octets in `v0.9.9`; the exact `v0.9.10` size was not recorded). **The live `pgwire` sessions cost about what they cost in `v0.9.9`, and still more than in `v0.9.8`**: replaying the same recorded sessions on the three images the same day (identical output md5), 50 Simple Query transactions `1,641,853` / `1,672,759` / `1,673,881` (`+1.95%` against `v0.9.8`, `+0.07%` against `v0.9.9`), Extended Query `2,673,054` / `2,761,426` / `2,738,132` (`+2.4%`, `−0.8%`), a mixed 20-statement session `1,911,735` / `1,929,947` / `1,931,482` (`+1.0%`, `+0.08%`); see section 3.2. **PostgreSQL RSS is now counted for the benchmark's own cluster only** (the postmaster in `pgdata/postmaster.pid` and its children). Earlier reports summed every process whose command line contained `postgres:`, which also takes in any other PostgreSQL on the machine. The new figures (`61.81 MB` in `make postgresbench`, `65.53 MB` in `make bench`) are higher than the `44.62–44.70 MB` of the `v0.9.9` report, but not because of the new count: with no other PostgreSQL running, both counts cover the same processes (on a test cluster the old sum was `68,144 KB` and the new `61,456 KB`; the old sum also matched the measuring shell and `awk`). PostgreSQL's resident memory varies between days of measurement; the cause was not looked into further, and the "less RAM" ratio moves with it. KoshaDB wall-clock figures come from `/usr/bin/time`, which resolves `10 ms` across a 10- or 20-run batch, so per-run values are quantised to `0.5–1.0 ms`. PostgreSQL `pgbench` figures in section 3.1 are medians of the three runs, per column.

**Deterministic retired-instruction counts** (`yantra-run` steps of the native CLI image), `v0.9.8`, `v0.9.9` and `v0.9.10` images measured the same day the same way:

| Run | `v0.9.8` | `v0.9.9` | `v0.9.10` | Change against `v0.9.9` |
|---|---:|---:|---:|---:|
| Default run | `2,573,903` | `2,573,928` | `2,573,937` | `0.0%` |
| `bench-ops` (after a default run) | `28,791,778` | `28,113,303` | `28,111,512` | `0.0%` |
| `bench-ops 4000` | `103,128,598` | `100,461,123` | `100,457,496` | `0.0%` |
| `xbench 0` (complex load) | `63,078,586` | `63,078,671` | `63,075,023` | `0.0%` |
| `vbench` | `127,961,902` | `127,961,987` | `127,960,175` | `0.0%` |
| `gbench` | `163,377,105` | `163,377,190` | `163,375,378` | `0.0%` |
| `tpcb 10000` | `31,422,925` | `30,744,450` | `30,740,823` | `0.0%` (`−2.2%` against `v0.9.8`) |

*(Every `v0.9.10` count is within `0.01%` of `v0.9.9`. These plain workloads do not use the keyed journal of this release. **Keyed writes:** a write with a master key costs `1.90` times a plain write on the released `v0.9.9` build (CLI `insert` on 6,000 rows `162,434,629` plain against `309,238,837` keyed); with the sealed `KOSHAJS2` journal of `v0.9.10` the same command costs `1.71` times (`162,458,628` against `277,482,616`, measured on the keyed-journal work's own build, not on the merged build).)*

---

## 2. Test Environment & Reproducibility

Every number in this report was measured locally with zero synthetic extrapolation:

- **Host:** Apple M5 Max (`18` CPU cores, `Darwin arm64`), local Apple SSD; on AC power with `powermode 0` for the `v0.9.7` to `v0.9.10` runs (on battery in Low Power Mode for the `v0.9.5` and `v0.9.6` reports)
- **KoshaDB:** `v0.9.10` (`16` pure `.t1` engine modules, `18,754` lines, + the `5,861`-line TLS 1.3 module, the `6,344`-line dynamic-table SQL module and the `14,139`-line `pgwire` v3.0 Simple & Extended Query server = `45,098` lines; `547 KB` ELF64 (`559,677 B`) → native Mach-O `arm64` printed as `12M` by the scripts (`11,822,720 B` in `v0.9.9`); `984 KB` `pgwire` ELF64 (`1,007,936 B`; the toolchain accepts `1,047,213 B`); CLI compile `6.18–6.32 s` over 3 runs, median `6.26 s`, against `5.78–5.85 s` for `v0.9.9`)
- **PostgreSQL:** Official Homebrew `PostgreSQL 17.12` + `pgbench 17.12` + `psql 17.12`, freshly initialized ephemeral cluster (loopback `127.0.0.1`, `--auth=trust`). Tier 1 (`tests/postgresbench.sh`) starts it with `shared_buffers=256MB` and `max_connections=100`; Tiers 2 to 4 use `initdb`'s defaults. No setting was tuned for these workloads
- **Reproduce Everything With 5 Commands:**
  ```bash
  make test             # 76 verification groups (incl. SCRAM-SHA-256, .pem & Ed25519 auth, launcher, TLS in the server (AES-256-GCM, name constraints) and the front end and passed through to several sessions, damaged and missing pages, role statements in transactions, durability, overlapping transactions across sessions, files at rest, crash points and the commit journal, 32K pool and dynamic tables, extended protocol, unsupported statements, ringfence, RLS, audit, live psql 17.12 Simple + Extended \bind, Vector, Cypher, GraphRAG & replay)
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
    title "PostgreSQL 17.12 pgbench Throughput Across Scale & Concurrency (TPS, median of 3 runs, v0.9.10 report)"
    x-axis ["s1 c1", "s1 c8", "s1 c16", "s10 c1", "s10 c16"]
    y-axis "Transactions Per Second (TPS)" 0 --> 25000
    bar [6399, 10317, 9159, 6288, 21465]
    line [6399, 10317, 9159, 6288, 21465]
```

```mermaid
xychart-beta
    title "PostgreSQL 17.12 pgbench Scale-1 Tail Latencies (ms) — P50 vs P95 vs P99"
    x-axis ["1 Client", "8 Clients", "16 Clients"]
    y-axis "Latency (ms)" 0 --> 12
    line [0.148, 0.587, 1.179]
    line [0.188, 1.934, 5.249]
    line [0.277, 2.752, 7.834]
```
*(Bottom line = `P50`; Middle line = `P95`; Top line = `P99` — Scale-1 single-branch lock contention raises `P99` from `0.277 ms` to `7.834 ms` at `16` clients; at Scale 10 with 10 branches `P99` is back at `1.652 ms` at `21,465 TPS`. Every figure in the chart and the table is the median of three runs, taken per column. TPS over the three runs: s1 c1 `6,385.1–6,455.0`, s1 c8 `10,221.5–10,332.1`, s1 c16 `9,121.5–9,237.9`, s10 c1 `6,283.9–6,288.7`, s10 c16 `21,404.0–21,610.6`. The `v0.9.9` report's TPS medians were `6,857.4` / `10,855.7` / `9,783.2` / `6,659.9` / `22,724.4`; PostgreSQL `pgbench` throughput was `5–7%` lower on the `v0.9.10` day.)*

| PostgreSQL `17.12` Configuration (`v0.9.10` report, median of 3 runs) | Dataset Size | Total Txns | Throughput (TPS) | Avg Latency | P50 Latency | P95 Latency | P99 Latency |
|---|---|---:|---:|---:|---:|---:|---:|
| `pgbench -s 1 -c 1 -j 1 -M prepared` | `100K` rows (~15 MB) | `64,041` | **`6,399.4 TPS`** | `0.156 ms` | `0.148 ms` | `0.188 ms` | `0.277 ms` |
| `pgbench -s 1 -c 8 -j 4 -M prepared` | `100K` rows (~15 MB) | `103,191` | **`10,317.4 TPS`** | `0.775 ms` | `0.587 ms` | `1.934 ms` | `2.752 ms` |
| `pgbench -s 1 -c 16 -j 8 -M prepared` | `100K` rows (1 branch lock) | `91,547` | **`9,159.2 TPS`** | `1.747 ms` | `1.179 ms` | `5.249 ms` | `7.834 ms` |
| `pgbench -s 10 -c 1 -j 1 -M prepared` | `1M` rows (~150 MB) | `62,894` | **`6,287.6 TPS`** | `0.159 ms` | `0.152 ms` | `0.188 ms` | `0.270 ms` |
| `pgbench -s 10 -c 16 -j 8 -M prepared` | `1M` rows (10 branches) | `214,473` | **`21,465.1 TPS`** | `0.745 ms` | `0.680 ms` | `1.181 ms` | `1.652 ms` |

### 3.2 KoshaDB TPC-B: `v0.8.1` → `v0.8.2` → `v0.8.3` → `v0.9.1` → `v0.9.5` → `v0.9.6` → `v0.9.7` → `v0.9.8` → `v0.9.9` → `v0.9.10` Instruction Trajectory

Across **`v0.8.2` + `v0.8.3`**, profiling the live `pgwire` TCP path drove retired VM instructions per 50-txn TPC-B run down by **`10.8×`** (`15.26M` → `2.60M` → **`1.42M`**) and marginal per-transaction cost down from **`231,117` → `45,522` → `22,278` instructions/txn**:
- **`v0.8.2`:** Lazy startup + `1,408 B` page reads + dirty-page-only CRC-32C `COMMIT` (10 file writes → 1) + zero-alloc `फपा१/२/३` + O(1) `SELECT ... WHERE id = N` + full Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`).
- **`v0.8.3`:** **256-entry byte-table inline-XOR Castagnoli CRC-32C** + **fully unrolled `अष्टलेखः`/`अष्टपठनम्`** (`crc32c.t1`, also cutting native `arm64` 4K Scale C from `28.0 ms → 24.0 ms`!), zero-alloc `अङ्कप्रारूपम्`, O(1) `UPDATE t SET val1 = V WHERE id = ID` fast-path, and direct-MMIO wire framing (`तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `आदेशप्रकारप्रेषणम्`, `'Q'` loop).
- **Wall clock is host I/O, not VM instructions (`v0.8.3` observation, re-checked on `v0.9.1`):** In `v0.8.3`, halving 500-txn VM instructions from `23.17M` (`v0.8.2`) → `11.44M` left wall time unchanged at `0.60 s` (`833.3 TPS`), which showed that `yantra-run`'s host-side per-byte `--record-events` logging (`115 KB` of byte events) plus 500 APFS `open/write/close` rewrites dominates live TCP wall time. The `v0.9.1` re-measurement supports the same reading from the other side: with the instruction count essentially unchanged (`11.49M`), the same 500 transactions took `0.28–0.39 s` across three runs (`1,282–1,786 TPS`), and the 50-txn run took `0.05–0.17 s`. Wall time moves by `2×–3×` between runs and sessions while the instruction count does not move at all. The `0.60 s` figure should therefore not be read as a fixed floor. On native Apple M5 Max `arm64` (`~3.5 GIPS`), `22,313` instructions/txn would execute in **`~6 µs/txn`**; that figure is an estimate from the instruction count, not a measurement.
- **`v0.9.1`:** Authentication, ringfencing, row-level security and audit were added to the `pgwire` server. The benchmark session runs without a role catalog, and the added checks raise the 50-txn run from `~1.42M` to `1,448,035` instructions (about `+2%`); marginal cost per transaction is `22,313` instructions (`v0.8.3`: `22,278`). An authenticated `SCRAM-SHA-256` login is a separate one-time cost of roughly `15–30M` instructions per session at the test iteration count and is not part of this benchmark.
- **`v0.9.4`:** The 50-txn run costs `1,451,342` instructions, the 500-txn run `11,511,580` (`22,356` per marginal transaction) and the Extended Query run `2,110,313`, the same counts as `v0.9.2`: the tenant checks added in `v0.9.4` sit on the vector and graph paths, which this workload does not use.
- **`v0.9.5`:** The 50-txn run costs `1,463,081` instructions, the 500-txn run `11,604,767` (`22,537` per marginal transaction) and the Extended Query run `2,122,050`, about `0.8%` more than `v0.9.4`. The increase was not profiled; the code added on this path is the start-policy check at session start and the bookkeeping for the larger page pool and transaction table. A database that stays within the first `8` pages and `128` transaction ids does not allocate the larger structures. Wall time for these runs (`0.14–0.20 s` for 50, `0.48–0.60 s` for 500) was taken in Low Power Mode and is `yantra-run` host I/O, as described above.
- **`v0.9.6`:** The 50-txn run costs `1,838,865` instructions, the 500-txn run `16,417,551` (`32,397` per marginal transaction, `+44%`) and the Extended Query run `2,391,832`. This is the first release in which the live path got more expensive by more than `1%`, and it is deliberate. Measured per statement on a 100-statement session against the `v0.9.5` server: a point `SELECT` `6.9K` → `10.1K` instructions, `UPDATE … WHERE id = n` `12.5K` → `17.7K`, `INSERT` `38.8K` → `43.9K`, `BEGIN`/`COMMIT` `1.5K` → `2.1K` each. The added work is (1) checking that a statement is one of the forms the server implements before running it (before, `DELETE FROM nosuch WHERE id = 101` deleted from table `t`), (2) keeping the whole query string so that a string with several statements runs all of them, and (3) a test on each socket read and write for whether the session is inside TLS. A first version of these changes cost `2,310,236` / `21,205,322` instructions; recognising the three common write forms by template, a character-class table and inlining the plain-socket write brought it to the figures above. Opening a large table got cheaper in the same release (a point lookup session on a full `32,768`-row table: `154,112,867` → `77,391,357` instructions).
- **`v0.9.7`:** The 50-txn run costs `1,761,619` instructions, the 500-txn run `15,700,405` (`30,975` per marginal transaction) and the Extended Query run `2,810,699`. Two things pull in opposite directions. The four everyday statements (`BEGIN`, `COMMIT`, `UPDATE t SET val1 = n WHERE id = n`, `SELECT * FROM t WHERE id = n`) are now recognised while the query text is read and run directly, with the same role and row checks; measured on its own that brought the runs to `1,556,625` and `13,691,361` (a point `SELECT` `10,063` → `8,785` instructions, the `UPDATE` `17,449` → `13,679`). Against that, a commit that changes more than one file now writes a journal first so that it is all-or-nothing (a transfer of two `UPDATE`s and an `INSERT`: `287,062` → `330,732` instructions on its own), `INSERT` checks for an existing id, and sessions keep the bookkeeping for failed transaction blocks and shared row changes. The Extended Query run does not use the fast path and is `18%` above `v0.9.6`. A point-lookup session on a full `32,768`-row table costs `2,560,676` instructions instead of `77,385,803`, because pages are loaded only when a statement needs them.
- **`v0.9.8`:** The 50-txn run costs `1,641,853` instructions (`−6.8%`), the 500-txn run `14,431,339` (`−8.1%`; `28,421` per marginal transaction) and the Extended Query run `2,673,023` (`−4.9%`). Replaying the same recorded sessions on the `v0.9.7` and `v0.9.8` images gives the same changes with identical output. The saving is in the commit: page and manifest buffers are handed to the one journal that now covers every store, without the `v0.9.7` page-image copy and CRC (measured on that work's own tree: 50 transactions `1,761,619` → `1,630,202`). Against it, the server checks the manifest CRC when it loads (about `4,800` instructions for an `88`-octet manifest), and the Extended Query path puts each bound parameter in as a value. The Extended Query run is still `11.8%` above `v0.9.6`: the `v0.9.7` increases in Describe of a `SELECT` (`+3,975` per message) and Execute of an `UPDATE` (`+3,896`) were not recovered. The server image is now built without the routines it cannot reach; that step alone left all three session counts unchanged. A point-lookup session on a full `32,768`-row dynamic table costs `76,875,673` instructions (`134.6M` in `v0.9.7`), and on a 6,000-row table `t` with a master key `9,987,307`.
- **`v0.9.9`: the sessions cost more than in `v0.9.8`.** The 50-txn run costs `1,672,759` instructions (`+1.9%`), the 500-txn run `14,745,608` (`+2.2%`; `29,051` per marginal transaction against `28,421`) and the Extended Query run `2,769,808` (`+3.6%`), `15.8%` above `v0.9.6`'s `2,391,832`. Replaying the same recorded sessions on the `v0.9.8` and `v0.9.9` images the same day gives identical output (md5) and the same direction: 50 transactions `1,641,853` → `1,672,759` (`+1.9%`), Extended Query `2,673,054` → `2,761,426` (`+3.3%`), a mixed 20-statement session `1,911,735` → `1,929,947` (`+1.0%`). The release has one saving on this path: Describe of a prepared `SELECT` on table `t` no longer puts the bound values into the text to look for a dynamic table (about `2,150` instructions per Describe against `5,020`); on the performance work's own build that brought the Extended Query run to `2,522,157`. The other parts merged into `v0.9.9` add more than it saves: typed parameters and the rule that Execute sends a RowDescription only after a Describe (about `+0.6K` to `+2.2K` per statement), the row-change and lazy-state report and the manifest-flag path under the front end, and the journalled one-file commit (`27,290` → `27,676` instructions per commit in a plain 50-transaction session). A Describe still costs more than `v0.9.6`'s `491` instructions.
- **`v0.9.10`: about the same as `v0.9.9`, still above `v0.9.8`.** The 50-txn run costs `1,673,881` instructions (`+0.07%` against `v0.9.9`, `+1.95%` against `v0.9.8`), the 500-txn run `14,757,080` (`+0.08%`, `+2.3%`; `29,074` per marginal transaction) and the Extended Query run `2,746,514` (`−0.8%`, `+2.7%`; `14.8%` above `v0.9.6`). Replaying the same recorded sessions on the `v0.9.8`, `v0.9.9` and `v0.9.10` images the same day gives identical output (md5): 50 transactions `1,641,853` / `1,672,759` / `1,673,881`, Extended Query `2,673,054` / `2,761,426` / `2,738,132`, the mixed 20-statement session `1,911,735` / `1,929,947` / `1,931,482`. The performance work ran the `UPDATE … SET val1 = n` fast path before the `val1 ± n` parser, guarded two per-message calls inline, tested the plain socket first and shortened the one-file `COMMIT`; on that work's own build the Extended Query session was `2.0%` below `v0.9.8`. In the merged build the other parts' additions on the per-message path (not profiled one by one) took most of that back, and one of the guarded calls belonged to the Describe capture path, which the merge removed because a Describe no longer runs the statement. About `+350` instructions per `COMMIT` remain from the `v0.9.9` one-file journal.

```mermaid
xychart-beta
    title "Live pgwire 50-Txn TPC-B Instruction Reduction Across Releases (Millions — Lower is Better)"
    x-axis ["v0.8.1 (Eager 8-Page)", "v0.8.2 (Dirty-Page + Lazy)", "v0.8.3 (256-Table CRC + Fast-Path)", "v0.9.1-v0.9.5 (+ Auth & Audit)", "v0.9.6 (+ Statement Checks)", "v0.9.7 (+ Fast Path & Journal)", "v0.9.8 (Journal Without Copies)", "v0.9.9 (+ Every Commit Journalled & Typed Parameters)", "v0.9.10 (Describe Without Running)"]
    y-axis "Million Retired VM Instructions" 0 --> 16
    bar [15.26, 2.60, 1.42, 1.46, 1.84, 1.76, 1.64, 1.67, 1.67]
    line [15.26, 2.60, 1.42, 1.46, 1.84, 1.76, 1.64, 1.67, 1.67]
```

| Execution Path | Workload | Throughput (TPS) | Avg / Tail Latency & Retired VM Steps | Peak RSS | Durability Scope |
|---|---|---:|---|---:|---|
| **KoshaDB Native `arm64` (`tpcb 10000`, 20 cold runs, `v0.9.10`)** | `10,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`909,091–1,000,000 TPS`** (median `1,000,000`) | avg `10.0–11.0 ms` \| P50 `10.0 ms` \| P95 `10.0 ms` \| P99 `10.0–30.0 ms` (per 10K batch over three runs; medians `10.0` / `10.0` / `10.0` / `10.0 ms`) | **`5.62 MB`** | Batch CRC-32C checkpoint |
| **KoshaDB Native `arm64` (`tpcb 100000`, sustained, `v0.9.10`)** | `100,000` 5-stmt TPC-B txns + 8-page CRC-32C flush | **`5,000,000 TPS`** | `0.02 s` total (**`0.20 µs/txn`**; `0.02 s` is two ticks of the `10 ms` timer, the same in all three runs; `0.03 s` in the `v0.9.7` report) | **`5.62 MB`** | Batch CRC-32C checkpoint |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.1` (`50` txns, baseline)** | `50` Simple Query TPC-B txns over loopback TCP | `138.9 TPS` | `0.36 s` (`15,257,169` insns, `231.1K`/txn) | `~4 MB` | Per-`COMMIT` 8-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.2` (`50` / `500` txns)** | Simple Query TPC-B txns over loopback TCP | `555.6` / `833.3 TPS` | `0.09 s` (`2.60M`) / `0.60 s` (`23.17M` = `45.5K`/txn) | `~4 MB` | Per-`COMMIT` dirty-page CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.8.3` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `500–556` / `833.3 TPS` | `0.09–0.10 s` (`1.42M`) / `0.60 s` (`11.44M` = `22.3K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.5` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `250–357` / `833–1,042 TPS` | `0.14–0.20 s` (`1.46M`) / `0.48–0.60 s` (`11.60M` = `22.5K`/txn) | `~4 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.6` (`50` / `500` txns, as reported then, Low Power Mode)** | Identical `50` / `500` Simple Query TPC-B txns | `250–313` / `877–962 TPS` | `0.16–0.20 s` (`1.84M`) / `0.52–0.57 s` (`16.42M` = `32.4K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `313–833` / `1,316–1,724 TPS` | `0.06–0.16 s` (`1.76M`) / `0.29–0.38 s` (`15.70M` = `31.0K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, journal for multi-file commits |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.7` (`50` txns, Extended `\bind`, as reported then)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | `278–714 TPS` | `0.07–0.18 s` (`2.81M` insns; `v0.9.6`: `2.39M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.8` (`50` / `500` txns, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | `278–625` / `1,087–1,136 TPS` | `0.08–0.18 s` (`1.64M`) / `0.44–0.46 s` (`14.43M` = `28.4K`/txn) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, one journal for every multi-file commit |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.8` (`50` txns, Extended `\bind`, as reported then)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | `250–313 TPS` | `0.16–0.20 s` (`2.67M` insns; `v0.9.7`: `2.81M`, `v0.9.6`: `2.39M`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, one journal for every multi-file commit |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.9` (`50` / `500` txns, 3 runs, as reported then)** | Identical `50` / `500` Simple Query TPC-B txns | **`263–278` / `725–862 TPS`** | **`0.18–0.19 s`** (**`1.67M`**, `+1.9%`) / **`0.58–0.69 s`** (**`14.75M` = `29.1K`/txn, `+2.2%`; `8.0×` fewer than `v0.8.1`**) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.9` (`50` txns, Extended `\bind`, 3 runs, as reported then)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`294–556 TPS`** | **`0.09–0.17 s`** (**`2.77M` insns**, `+3.6%`; `v0.9.8`: `2.67M`, `v0.9.6`: `2.39M`, `+15.8%`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.10` (`50` / `500` txns, 3 runs)** | Identical `50` / `500` Simple Query TPC-B txns | **`263–556` / `714–820 TPS`** (medians `294` / `725`) | **`0.09–0.19 s`** (**`1.67M`**, `+0.07%` against `v0.9.9`) / **`0.61–0.70 s`** (**`14.76M` = `29.1K`/txn, `+0.08%`; `7.9×` fewer than `v0.8.1`**) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → KoshaDB `v0.9.10` (`50` txns, Extended `\bind`, 3 runs)** | `50` Extended Query (`PQexecParams` `'P'/'B'/'D'/'E'/'S'`) txns | **`250–278 TPS`** (median `263`) | **`0.18–0.20 s`** (**`2.75M` insns**, `−0.8%` against `v0.9.9`; `v0.9.8`: `2.67M`, `+2.7%`; `v0.9.6`: `2.39M`, `+14.8%`) | `~5 MB` | Per-`COMMIT` 256-table CRC-32C flush, every commit through the journal |
| **Live TCP `psql 17.12` → PostgreSQL `17.12` (`50` / `500` / Ext, `v0.9.10` report)** | Identical `50` / `500` / Extended `\bind` via `psql -f` | **`1,667` / `5,556` / `2,500 TPS`** (same in all 3 runs) | `0.03 s` / `0.09 s` / `0.02 s` (native C TCP) | `33.69 MB` (earlier report and earlier RSS count; not re-measured) | Per-`COMMIT` `fdatasync` WAL |

> [!IMPORTANT]
> **Transparent Disclosure on `pgbench` Multi-Client Concurrency:** `yantra-run --listen` accepts one connection per process, and `pgbench` always opens a second one, so `pgbench` cannot be pointed at `kosha_pg.elf` directly. It runs through the front end: `scripts/kosha-serve --front HOST:PORT --sessions N` starts one server process per client. Since `v0.9.7` single `SELECT`s from different sessions run side by side. Since `v0.9.8` transactions overlap as well: single-row statements on table `t` take row locks in the front end, and only `COMMIT`/`ROLLBACK` (the file write) runs one at a time; `--serial-transactions` restores the `v0.9.7` behaviour. Since `v0.9.9` `UPDATE t SET val1 = val1 ± n WHERE id = k` takes the row's lock at once, reads of other stores run beside transactions, and the server's TLS can be passed through to several sessions (every request then takes the turn alone). Since `v0.9.10` inserts of overlapping transactions into a nearly full page no longer get `40001`, `val2 = val2 ± n` is a single-row write, and the front end keeps 160 page epochs of row changes. **The table below is the `v0.9.8` report's and was not re-measured on the `v0.9.9` or `v0.9.10` build** (`pgbench` and the transfer checker through `--sessions` were run only on the sessions work's own build; see the `v0.9.9` CHANGELOG). It was not measured on the `v0.9.8` build either: it comes from the transactions work's own tree (3 runs, AC power, `powermode 0`, load average `2.9–4.4` from other work on the machine), with `v0.9.7` re-measured the same day; that day `v0.9.7` gave `106–110 TPS` for one TPC-B-like client against `135–140` in its own report, so the machine was slower. The last three rows were measured on the merge branch with that work applied, before the last merge fixes. These are not the `pgbench` TPC-B of the table above (that needs `100K` accounts in four tables), so PostgreSQL's `-c 8` / `-c 16` figures still have no like-for-like KoshaDB counterpart.

| `pgbench` through `kosha-front --sessions 16`, 1,011-row table `t` (TPS, all 3 runs) | Clients | `v0.9.7` (same day) | New code, `--serial-transactions` | New code, overlap (default) |
|---|---:|---:|---:|---:|
| Point `SELECT` | 8 / 16 | `5,499–5,911` / `5,311–5,395` | `6,056–6,108` / `5,402–5,422` | `5,764–6,087` / `5,197–5,419` |
| Four `SELECT`s and one `UPDATE` | 8 / 16 | `130–135` / `92–96` | `259–267` / `244–249` | `260–261` / `245–248` |
| TPC-B-like on table `t` (one hot row in every transaction) | 1 / 8 / 16 | `106–110` / `34` / `33` | `107–110` / `61–62` / `58` | `94–98` / `68–69` / `61` |
| TPC-B-like without the hot row | 8 / 16 | `68–69` / `64` | `127–129` / `120–121` | `151` / `147–150` |
| Merge branch: TPC-B-like | 8 | — | `61.9–62.9` | `68.3–68.8` |
| Merge branch: TPC-B-like without the hot row | 8 | — | `129.9–130.9` | `151.9–152.3` |
| Merge branch: point `SELECT` | 8 | — | `5,933–6,016` | `6,001–6,029` |

*(The hot row serialises the TPC-B-like transactions, so overlap gains `5–11%` there; without it the gain is `18–24%` over serial mode. At one client overlap is about `10%` below serial mode, because every `BEGIN` after a `COMMIT` takes a turn; in `v0.9.9` such a `BEGIN` takes no turn, and the CHANGELOG gives the remaining gap as `6–9%`. A transfer checker ran 7 runs (`436 s`) on the merge branch with 0 failures; with a master key it saw 7 serialization failures (`40001`) in 1,156 commits, which a client must retry, as with PostgreSQL. 100 and 250 simultaneous `psql` clients were all served in `4.6–5.1 s` and `11.3–12.4 s`, as in `v0.9.7`.)*

### 3.3 Writes Flushed to the Disk (`kosha-front --durable`, `v0.9.14` to `v0.9.21`, measured `2026-12-12`)

**Added with `v0.9.15`; the rest of this report is the `v0.9.10` report and was not re-measured.** `pgbench -n -T 10`, 3 runs each (medians, range in brackets), through `kosha-front --sessions 8`, on table `t` filled with ids 1–1,000 (each run checks that an `UPDATE` reports `UPDATE 1`; a new data directory has ids 101–103 only, and the cost table first published with `v0.9.14` was measured on such a directory, where almost every `UPDATE` wrote nothing). PostgreSQL `17.12`, `initdb` defaults, the same scripts on a 1,011-row table, the same day. AC power, `powermode 0`; load average `3.2–6.4` for the `v0.9.14` columns and PostgreSQL, up to `8.2` for the `v0.9.15` columns.

- `upd`: `UPDATE t SET val1 = val1 + 1 WHERE id = :a` (autocommit).
- `txn`: `BEGIN`, an `UPDATE`, a `SELECT`, an `UPDATE` of another row, `COMMIT`.
- `sel`: a point `SELECT`.
- `off` flushes nothing; `fsync` (the default) is `fsync()`, which on macOS does not empty the drive's cache (nor does PostgreSQL's default); `full` survives a power loss: `v0.9.14` made three `F_FULLFSYNC` per commit, `v0.9.15` makes two `F_BARRIERFSYNC` (order only) and one `F_FULLFSYNC`.

| TPS | `off` (`v0.9.14`) | `fsync` `v0.9.14` / `v0.9.15` | `full` `v0.9.14` | `full` `v0.9.15` | PostgreSQL default | PostgreSQL `fsync_writethrough` |
|---|---:|---:|---:|---:|---:|---:|
| `upd`, 1 client | `401` (`400–421`) | `349` / `334` | `69` | **`131`** (`130–131`) | `19,528` | `286` |
| `upd`, 8 clients | `339` (`338–352`) | `317` / `290` | `61` | **`153`** (`152–154`) | `69,801` | `1,246` |
| `txn`, 1 client | `168` (`167–168`) | `160` / `145` | `56` | **`91`** (`88–92`) | `7,814` | `250` |
| `txn`, 8 clients | `190` (`182–192`) | `185` / `163` | `62` | **`126`** (`124–129`) | `26,115` | `1,243` |
| `sel`, 1 / 8 clients | `2,602` / `5,193` | `2,658` / `5,366` · `2,204` / `4,710` | `2,657` / `5,376` | `2,601` / `4,761` | `41,156` / `143,459` | `40,618` / `142,050` |

*(**Writes are limited by the server, not by the flush:** with `off` a one-row `UPDATE` runs at about `400 TPS`, about 50× below PostgreSQL's default. **`full` in `v0.9.15` is about 2× below PostgreSQL with `fsync_writethrough` at one client and about 8× below at 8 clients:** PostgreSQL flushes the commits of several sessions together (a commit appends to its WAL), while KoshaDB writes pages in place inside each commit and orders them with barriers, and on macOS a barrier waits for an `F_FULLFSYNC` under way, so each commit gets its own (`14,283` commits, `14,283` full flushes at 8 clients). The `v0.9.15` `fsync` figures are `4–18%` below `v0.9.14`'s; the machine was busier, and reads now wait for the commits they see to be flushed; the two were not separated.)*

**`v0.9.16` front end against `v0.9.15` (measured `2026-12-12`).** `v0.9.16` checks every `Query` and `Parse` in the front end and answers some statements itself; the server image is unchanged. Same scripts and table, `--durable fsync`, `--sessions 8`, the two front ends taking turns (3 rounds, a new copy of the data directory each time; load average `5.9–8.0`). Medians, range in brackets:

| TPS | `v0.9.15` | `v0.9.16` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `328` (`317–345`) | `327` (`323–340`) | `−0.4%` |
| `upd`, 8 clients | `303` (`288–324`) | `309` (`298–310`) | `+1.8%` |
| `txn`, 1 client | `149` (`147–153`) | `155` (`151–156`) | `+3.8%` |
| `txn`, 8 clients | `179` (`171–179`) | `179` (`176–180`) | `0.0%` |
| `sel`, 1 client | `2,621` (`2,341–2,656`) | `2,550` (`2,526–2,725`) | `−2.7%` |
| `sel`, 8 clients | `5,302` (`4,884–5,318`) | `5,627` (`5,617–6,396`) | `+6.1%` |

*(The write and one-client figures differ by less than the spread of the runs. Reads at 8 clients were higher with `v0.9.16` in each of the three rounds (`+6%` median); `v0.9.16` only adds work per message, so this is not explained and is read as no slowdown, not as a gain. `--durable full` was not re-measured for `v0.9.16`.)*

**`v0.9.21` against `v0.9.20` (measured `2026-12-12`).** `v0.9.21` places new rows of table `t` on 64 pages instead of 8, so a commit rewrites about 1/64 of the table. Its front end compares by content only the files changed within a few ticks of the measured file clock (10 ms here), not all files changed in the last 2 s. Same scripts, `--durable off`, `--sessions 8`; each version filled ids 1–1,000 through its own server and ran with its own front end; 3 rounds, taking turns, load average 5–6.

| TPS | `v0.9.20` | `v0.9.21` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `415` (`412–427`) | `653` (`602–655`) | `+57%` |
| `upd`, 8 clients | `355` (`334–355`) | `500` (`478–514`) | `+41%` |
| `txn`, 1 client | `169` (`166–174`) | `269` (`257–276`) | `+59%` |
| `txn`, 8 clients | `195` (`193–200`) | `346` (`335–348`) | `+77%` |

*(The 64 pages alone, with the `v0.9.20` front end, were slower for one-row `UPDATE`s (`378` against `430` TPS at one client): that front end opened and checksummed every page file written in the last 2 s at every turn. Directories written before `v0.9.21` keep their rows on pages 0–7 and the `v0.9.20` cost for those rows; from `v0.9.22` a row moves to its 64-page place at its first `UPDATE` (see below). `--durable fsync` and `full` were not measured again; a commit still writes one page file.)*

**`v0.9.22`: rows of an old directory move when updated (measured `2026-12-12`).** A directory filled by the CLI (rows on page `id mod 8`). The first `UPDATE` of a row moves it to page `id mod 64`: `706K` VM instructions against `480K` without the move (two pages and the manifest are written). Later `UPDATE`s of that row: `90K` against `483K`. After every row has been updated once, `pgbench` through `kosha-front --sessions 8 --durable off` runs `upd` at `654` TPS (1 client) and `512` (8 clients), the same as a directory filled by `v0.9.21`. Under 8 sessions the sum stayed exact (`upd` 5,400 transactions, sum `+5,400`; `txn` 3,759 transactions, sum unchanged; 0 failed).

**`v0.9.23`: the CLI places rows by `id mod 64` (measured `2026-12-13`).** VM instructions for one CLI command on a directory of 1,000 rows. A page file is read without first zeroing its 20,600-octet buffer one octet at a time (about `0.6M` per file). `find` over 64 pages `60.5M` → `19.6M`; over 8 pages `21.0M` → `15.9M`. `insert` and `update` `30–32M` (the `v0.9.22` CLI on its own 8-page layout: `34–35M`). In the server, a `BETWEEN` of fewer than 64 keys loads only the pages whose key-mod-64 mask meets the range: `BETWEEN 4990 AND 5010` on 6,000 rows `21.25M` → `7.7M`. A directory filled by this CLI has the layout of one filled by the `v0.9.21` server.

`pgbench` TPS, `v0.9.22` against `v0.9.23` (measured `2026-12-13`): one 64-page directory (a new CLI directory, ids 1–1,000 inserted through the server), a fresh copy for each run; `kosha-front --sessions 8 --durable off`, `-T 10`, 3 rounds taking turns, medians with range in brackets; load average `5.2–6.4`. Every run checked `UPDATE 1`; the sum rose by exactly the number of `upd` transactions; 0 failed.

| TPS | `v0.9.22` | `v0.9.23` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `688` (`675–694`) | `694` (`691–695`) | `+0.9%` |
| `upd`, 8 clients | `528` (`527–530`) | `520` (`517–522`) | `−1.5%` |
| `txn`, 1 client | `280` (`278–283`) | `278` (`278–281`) | `−0.7%` |
| `txn`, 8 clients | `364` (`363–365`) | `362` (`357–363`) | `−0.5%` |
| `sel`, 1 client | `2,604` (`2,566–2,608`) | `2,590` (`2,583–2,622`) | `−0.5%` |
| `sel`, 8 clients | `5,798` (`5,733–5,822`) | `5,880` (`5,839–5,894`) | `+1.4%` |

*(No change beyond the spread of the runs: `v0.9.23` does not touch the commit path or point reads. One-row `UPDATE`s are still slower at 8 clients than at 1, because commits are applied one at a time and each changed page is re-read by the other sessions. The `--durable` modes were not measured again.)*

**`v0.9.24`: the front end trusts the server's write report (measured `2026-12-13`).** Where one-row `UPDATE` time went at one client (`v0.9.23`, 1.50 ms): the front end's look at the data files after each write `0.39 ms`, its other work `0.16 ms`; in the server, VM code `0.35 ms`, file writes `0.29 ms` and socket output (one system call per octet) `0.20 ms`; the rest in `pgbench` and the kernel. `v0.9.24` replaces the look with the server's report of the pages it wrote. Same front end with `--full-looks` (the old look) and without, a fresh copy of one 64-page directory of 1,000 rows for each run, `--sessions 8 --durable off`, `-T 10`, 3 rounds taking turns, medians with range in brackets; load average `4.2–5.3`. Every run kept the sum exact (`upd`: `+1` per transaction; `txn`: unchanged); 0 failed; 22,098 of 22,151 looks were the new one, 0 page reloads.

| TPS | `--full-looks` (as `v0.9.23`) | `v0.9.24` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `716` (`690–719`) | `918` (`912–929`) | `+28.2%` |
| `upd`, 8 clients | `544` (`541–553`) | `642` (`633–647`) | `+18.0%` |
| `txn`, 1 client | `298` (`292–298`) | `320` (`319–321`) | `+7.5%` |
| `txn`, 8 clients | `372` (`372–375`) | `423` (`420–428`) | `+13.7%` |
| `sel`, 1 client | `2,694` (`2,688–2,695`) | `2,706` (`2,633–2,724`) | `+0.5%` |
| `sel`, 8 clients | `6,594` (`6,393–6,608`) | `6,719` (`6,535–6,720`) | `+1.9%` |

*(Reads were never looked after, so they do not change. These rounds ran on a machine less loaded than the `v0.9.23` table above (load `5.2–6.4` there), which is why the old look's numbers are higher than that table's. `--durable fsync` and `full` were not measured.)*

**`v0.9.25`: commits leave their journal under `--durable off` (measured `2026-12-13`).** A one-page commit through the front end wrote the journal, the page and an emptied journal; it now leaves the journal: two file writes instead of three. Traced over 200 one-row `UPDATE`s, the server's time in journal file calls (opens and writes) fell from `35.5 ms` to `19.0 ms` (`178` → `95 µs` per update). `v0.9.24` (server and front end) against `v0.9.25`, a fresh copy of one 64-page directory of 1,000 rows for each run, `--sessions 8 --durable off`, `-T 10`, 3 rounds taking turns, medians with range in brackets; load average `3.2–6.0`. Every run kept the sum exact; 0 failed. The last `v0.9.25` run had 0 page and full reloads and no process stopped inside a write turn.

| TPS | `v0.9.24` | `v0.9.25` | Change |
|---|---:|---:|---:|
| `upd`, 1 client | `903` (`883–932`) | `1,002` (`975–1,028`) | `+11.0%` |
| `upd`, 8 clients | `653` (`648–666`) | `689` (`673–703`) | `+5.5%` |
| `txn`, 1 client | `317` (`317–330`) | `330` (`330–342`) | `+4.1%` |
| `txn`, 8 clients | `419` (`411–428`) | `435` (`417–445`) | `+4.0%` |
| `sel`, 1 client | `2,710` (`2,696–2,728`) | `2,656` (`2,621–2,720`) | `−2.0%` |
| `sel`, 8 clients | `6,521` (`6,484–6,917`) | `6,628` (`6,454–6,690`) | `+1.6%` |

*(Reads do not touch the journal; their change is within the spread of the runs. `--durable fsync` and `full` still empty the journal after each commit and were not measured again.)*

**`v0.9.26`: prepared statements after an error (measured `2026-12-13`).** The front end now keeps the names each request Parses until its answer, to hold them as "other" when the answer has an error. `v0.9.25` against `v0.9.26`, a fresh copy of one 64-page directory of 1,000 rows for each run, `--sessions 8 --durable off`, `-T 10`, 3 rounds taking turns, simple and extended protocol, medians with range in brackets; load average `5.2–7.8`. Every run kept the sum exact; 0 failed. The last `v0.9.26` run had 0 page and full reloads.

| TPS | Protocol | `v0.9.25` | `v0.9.26` | Change |
|---|---|---:|---:|---:|
| `upd`, 1 client | simple | `902` (`876–985`) | `984` (`923–996`) | `+9.1%` |
| `upd`, 1 client | extended | `901` (`871–924`) | `929` (`917–947`) | `+3.1%` |
| `upd`, 8 clients | simple | `687` (`587–693`) | `694` (`626–696`) | `+1.0%` |
| `upd`, 8 clients | extended | `668` (`584–677`) | `669` (`642–672`) | `+0.1%` |
| `txn`, 1 client | simple | `332` (`292–338`) | `335` (`328–339`) | `+1.0%` |
| `txn`, 1 client | extended | `295` (`273–298`) | `296` (`296–298`) | `+0.4%` |
| `txn`, 8 clients | simple | `426` (`406–434`) | `439` (`430–441`) | `+3.0%` |
| `txn`, 8 clients | extended | `402` (`391–412`) | `418` (`414–420`) | `+4.0%` |
| `sel`, 1 client | simple | `2,550` (`2,444–2,653`) | `2,696` (`2,662–2,704`) | `+5.7%` |
| `sel`, 1 client | extended | `2,187` (`2,051–2,335`) | `2,334` (`2,284–2,378`) | `+6.7%` |
| `sel`, 8 clients | simple | `5,879` (`4,993–6,454`) | `6,577` (`5,786–6,793`) | `+11.9%` |
| `sel`, 8 clients | extended | `5,165` (`4,487–5,699`) | `5,817` (`4,337–6,201`) | `+12.6%` |

*(The change only adds work, so it does not make anything faster: the gains are the load of the machine, which was high and uneven during these rounds, and the ranges overlap in most rows. What the table shows is that `v0.9.26` costs nothing measurable.)*

**`v0.9.27`: the statement an Execute runs (measured `2026-12-13`).** The front end now notes every message of an extended batch (its copy of the server's current statement and bound values) and classifies a request by its Executes. `v0.9.26` against `v0.9.27`, a fresh copy of one 64-page directory of 1,000 rows for each run, `--sessions 8 --durable off`, `-T 10`, 3 rounds taking turns, simple, extended and prepared protocol (`-M prepared` sends Bind of a named statement, Execute, Sync), medians with range in brackets; load average `6.3–9.1`. Every run kept the sum exact; 0 failed. The last `v0.9.27` run had 0 page and full reloads.

| TPS | Protocol | `v0.9.26` | `v0.9.27` | Change |
|---|---|---:|---:|---:|
| `upd`, 1 client | simple | `1,002` (`1,001–1,023`) | `1,008` (`996–1,018`) | `+0.6%` |
| `upd`, 1 client | extended | `929` (`925–950`) | `950` (`912–953`) | `+2.3%` |
| `upd`, 1 client | prepared | `982` (`976–996`) | `1,002` (`1,001–1,009`) | `+2.1%` |
| `upd`, 8 clients | simple | `693` (`684–706`) | `693` (`688–695`) | `+0.1%` |
| `upd`, 8 clients | extended | `663` (`648–679`) | `673` (`672–677`) | `+1.6%` |
| `upd`, 8 clients | prepared | `687` (`678–693`) | `696` (`692–696`) | `+1.2%` |
| `txn`, 1 client | simple | `336` (`325–337`) | `334` (`333–335`) | `−0.5%` |
| `txn`, 1 client | extended | `299` (`296–299`) | `299` (`292–301`) | `−0.1%` |
| `txn`, 1 client | prepared | `310` (`301–313`) | `310` (`309–313`) | `+0.2%` |
| `txn`, 8 clients | simple | `437` (`423–445`) | `438` (`436–442`) | `+0.2%` |
| `txn`, 8 clients | extended | `416` (`393–419`) | `413` (`413–415`) | `−0.6%` |
| `txn`, 8 clients | prepared | `424` (`393–427`) | `423` (`422–423`) | `−0.2%` |
| `sel`, 1 client | simple | `2,690` (`2,667–2,694`) | `2,691` (`2,646–2,720`) | `+0.0%` |
| `sel`, 1 client | extended | `2,353` (`2,334–2,362`) | `2,367` (`2,333–2,369`) | `+0.6%` |
| `sel`, 1 client | prepared | `2,433` (`2,411–2,464`) | `2,445` (`2,439–2,477`) | `+0.5%` |
| `sel`, 8 clients | simple | `6,680` (`6,449–6,704`) | `6,638` (`6,632–6,652`) | `−0.6%` |
| `sel`, 8 clients | extended | `5,880` (`5,831–6,123`) | `6,078` (`6,019–6,208`) | `+3.4%` |
| `sel`, 8 clients | prepared | `5,845` (`5,533–5,970`) | `5,785` (`5,767–5,889`) | `−1.0%` |

*(Every change is inside the spread of the runs: the change costs nothing measurable.)*

**Power-loss sweep (Test 70, `tools/crash/powerloss.py`):** at every flush the front end keeps a copy of the data directory; every mixture of old and new files a power loss between two flushes can leave must open and show table `t` as at one of the two flushes. On the `v0.9.15` build: `23` flushes, `24` states checked, `0` failed. The control run, which drops the journal flush as if the server did not wait for it, must find torn states: `66` states, `16` failed (`15` of `58` on the `v0.9.14` development build). A write cut short inside a file is not modelled; it is left to the pages' CRC-32C and the journal's sums.

---

## 4. Tier 2 & 3 — Relational Scale & Complex SQL Analytics (`make bench` & `make bench-complex`)

### 4.1 End-to-End Workload Latency Comparison (`ms`, Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency Comparison (ms — Lower is Better)"
    x-axis ["OLTP A (20-run)", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 95
    bar [11.5, 16.0, 26.0, 18.0, 9.0, 24.0]
    bar [27.5, 46.0, 51.0, 41.0, 29.0, 60.8]
```
*(Bar 1 = KoshaDB `v0.9.10` Native `arm64`; Bar 2 = Local PostgreSQL `17.12`; both on AC power, `powermode 0`, median of 3 runs. The vector pair compares KoshaDB end-to-end against PostgreSQL in-engine compute, as in the table in section 5.)*

### 4.2 Complex Analytical Queries `Q1–Q5b`: Pure Compute Breakdown (`ms`)

```mermaid
xychart-beta
    title "Complex SQL Q1-Q5b Pure Compute (ms — Lower is Better)"
    x-axis ["Q1 Hash JOIN", "Q2 GROUP BY", "Q3 B+Tree Range", "Q4 Top-20 Heap", "Q5b Subquery"]
    y-axis "Pure Compute (ms)" 0 --> 9
    bar [0.5, 1.0, 1.0, 3.0, 2.0]
    bar [3.11, 2.76, 3.48, 3.04, 5.58]
```
*(Bar 1 = KoshaDB, computed as total minus the `9.0 ms` reload baseline and therefore quantised to `1 ms` (`Q1` is under `1 ms` and drawn at `0.5`; `Q5` is drawn at its median, `2.0`); Bar 2 = PostgreSQL `17.12` `clock_timestamp()`, median of 3 runs; both on AC power. On `Q4` the two are level, `3.04 ms` against about `3 ms`.)*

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

| Query (Exact Identical Checksum Verified) | KoshaDB Pure Compute (`Total − 9.0 ms` reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`, median of 3) | Speedup |
|---|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **under `1.0 ms`** | `3.11 ms` | **`~3×` or more** |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~1.0 ms`** | `2.76 ms` | **`~2.8×`** |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~1.0–2.0 ms`** | `3.48 ms` | **`~1.7–3.5×`** |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (Binary Min-Heap, `20` / `497,150`) | **`~3.0 ms`** | `3.04 ms` | **Level** |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `410.49 ms` *(SubPlan)* | **`~205–410×`** |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `5.58 ms` | **`~2.8–5.6×`** |
| **Q1–Q5 Combined (`400` queries/run, fair Q5b)** | **`9.0 ms`** (`18.0 ms` E2E; `17.0–18.0 ms` over 3 runs) | `18.10 ms` (`18.01–18.65 ms`, the sum of `Q1`–`Q4` and `Q5b`; `41.0 ms` E2E, `41.0–42.0 ms`) | **`2.01×` compute / `2.28×` E2E** (`1.94×` / `2.29×` in `v0.9.9`) |
| **Q6: Mixed OLTP+OLAP (`200` `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`; KoshaDB's in-process vacuum, PostgreSQL `VACUUM FULL`)** | **`9.0 ms`** E2E (`8.0–9.0 ms` over 3 runs) | `29.0 ms` E2E (`28.0–30.0 ms`) | **`3.22×` E2E** |

*(Per-query KoshaDB compute is a difference of two timings that each resolve `1 ms`, so single queries are shown as the range seen over 3 runs, and the five ranges do not add up to the combined figure. The combined `Q1–Q5` figure is the reliable one; its compute is `9.0 ms` as in `v0.9.9` (reload baseline `9.0 ms` in all 3 runs, `8.0 ms` in `v0.9.9`). `Q6` at `9.0 ms` equals the reload baseline at this resolution, i.e. its compute cost is under `1 ms`.)*

---

## 5. Tier 4 — Multi-Model Vector (`pgvector`) & Property Graph (Apache AGE) (`make bench-vec-graph`)

### 5.1 Vector Benchmark Breakdown (`500×16d` — Where PostgreSQL `17.12`'s Time Goes)

```mermaid
pie showData
    title PostgreSQL 17.12 Vector Benchmark Breakdown (v0.9.10 report, medians of 3 runs, 60.75 ms Total vs KoshaDB 19.0 ms)
    "SQL Exact 50x Cosine (ms)" : 51.23
    "C-cube GiST Index Build (ms)" : 4.02
    "C-cube GiST 50x L2 (ms)" : 2.89
    "C-cube Exact 50x L2 (ms)" : 2.55
```

### 5.2 Property Graph Traversal (`500V / 2,000E` — Native CSR vs. SQL `WITH RECURSIVE`)

```mermaid
xychart-beta
    title "Property Graph 500V/2,000E Pure Compute (ms — Lower is Better, 136x Speedup)"
    x-axis ["KoshaDB v0.9.10 (CSR+MATCH+BFS+Dijk+PR)", "PostgreSQL 17.12 (2-Hop + BFS CTE)"]
    y-axis "Pure Compute (ms)" 0 --> 5000
    bar [25.0, 3396.0]
```

| Workload (Exact Verified Output) | KoshaDB `v0.9.10` (`सदिशकोषः` / `आलेखकोषः`) | PostgreSQL `17.12` (Same Host) | Speedup |
|---|---:|---:|---:|
| **Vector `500×16d`:** `50×` Exact L2 `<->` + `50×` Exact Cosine `<=>` + Index Build + `50×` Indexed Top-10 | **`24.0 ms`** E2E (**`19.0 ms`** compute after the `5.0 ms` spawn baseline, `5.0 ms` in all 3 runs; L2²=`20,799,129`, IVFFlat `22,152,977`; `24.0–25.0 ms` over 3 runs) | **`60.75 ms`** compute (C `cube` L2 + SQL Cosine + GiST build + GiST; split in section 5.1; L2²=`20,799,129`; `60.29–60.75 ms` over 3 runs) | **`3.20×` faster compute** (`3.32×` in `v0.9.9`) |
| **Graph `500V / 2,000E`:** CSR Build + `100×` 2-hop `MATCH` (`1,691`) + `50×` BFS `shortestPath` (`249`) + `50×` Dijkstra (`982`) + 10-iter PageRank | **`30.0 ms`** E2E (**`25.0 ms`** compute after the `5.0 ms` spawn baseline, which includes Dijkstra & PageRank; `29.0–30.0 ms` over 3 runs) | **`3,396.00 ms`** (`WITH RECURSIVE` `100×` 2-hop `7.49 ms` + `50×` BFS `3,388.63 ms`; `3,330.47–3,430.57 ms` over 3 runs) | **`136×` faster compute** (`142×` in `v0.9.9`) |

*(PostgreSQL's vector side uses the bundled `cube` extension with a GiST index and a SQL cosine expression, because the `pgvector` extension is not installed on this host. A `pgvector` build would be expected to be faster on the cosine step, which is `84%` of PostgreSQL's time here. The graph side compares KoshaDB's compiled CSR traversal against a `WITH RECURSIVE` query with no visited set, not against Apache AGE.)*

---

## 6. Resource Efficiency & Scale Growth (`v0.3 → v0.9.10`)

```mermaid
pie showData
    title Active RAM Footprint (RSS in MB — Lower is Better; PostgreSQL counted for the benchmark cluster only)
    "KoshaDB v0.9.10 (5.31 MB)" : 5.31
    "PostgreSQL 17.12 Benchmark Cluster (61.81 MB)" : 61.81
```

```mermaid
pie showData
    title Binary & Package Footprint (MB — Lower is Better)
    "KoshaDB Native Mach-O (12M as printed)" : 12
    "PostgreSQL 17.12 Homebrew Bottle (76.7 MB)" : 76.7
```

```mermaid
xychart-beta
    title "KoshaDB Row Capacity Scaling Across Releases (Tuples)"
    x-axis ["v0.3", "v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.2", "v0.8.0", "v0.9.4", "v0.9.5", "v0.9.6", "v0.9.7", "v0.9.8", "v0.9.9", "v0.9.10"]
    y-axis "Max MVCC Tuples" 0 --> 35000
    bar [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768, 32768, 32768, 32768]
    line [64, 256, 256, 256, 1024, 4096, 4096, 4096, 32768, 32768, 32768, 32768, 32768, 32768]
```

---

## 7. Honest Scorecard: Where KoshaDB Wins vs. Where PostgreSQL `17.12` Leads

| Dimension | कोषDB (`KoshaDB` `v0.9.10`) | PostgreSQL `17.12` |
|---|---|---|
| **Cold Boot & Single-Process Latency** | **Wins (`11.5 ms` cold OS + CRC-32C; `10.0 ms` in `v0.9.9`, `9.5 ms` in `v0.9.8`, `9.0 ms` in `v0.9.7`, `7.5 ms` in the `v0.9.4` report, all on mains)** | `27.5 ms` warm client round-trip (`25.0 ms` in `v0.9.9`, `26.0 ms` in `v0.9.8`, `24.0 ms` in `v0.9.7`, `23.0 ms` in the `v0.9.4` report) |
| **RAM & Binary Footprint** | **Wins (`5.31 MB` RSS, `547 KB` ELF64 / `12M` Mach-O, `6.18–6.32 s` build)** | `61.81–65.53 MB` RSS for the benchmark cluster (counted for that cluster only since `v0.9.10`), `76.7 MB` bottle, multi-minute build |
| **Embedded In-Process Throughput & Analytics** | **Wins (`2.0×–3.2×` faster end to end; `5.0M TPS` batch)**; PostgreSQL is level on the single `Q4` Top-20 query | General-purpose client/server overhead |
| **Property Graph Traversal (BFS/Dijkstra/PageRank)** | **Wins (`136×` faster via native `O(V+E)` CSR)** against SQL `WITH RECURSIVE` with no visited set (not Apache AGE, which was not measured) | `WITH RECURSIVE` explores exponential paths without visited bitset |
| **Deterministic Replay & Zero Dependencies** | **Wins (`--events` bit-exact replay; zero C/Python/OpenSSL)** | Non-deterministic multi-process server |
| **Live TCP Wire Throughput (`psql` / `pgbench`)** | `250–820 TPS` for one client (`yantra-run` VM; wall time varies run to run; the sessions cost `2.0–2.7%` more instructions than in `v0.9.8`) | **Wins (`1,667–21,465 TPS` native C TCP)** |
| **High Concurrency (`-c 16` to `-c 256` clients)** | Several sessions through `kosha-front --sessions`: single `SELECT`s run side by side (about `6,000 TPS` at 8 clients) and transactions overlap with row locks, each `COMMIT` written one at a time (about `68 TPS` TPC-B-like, `152 TPS` without a hot row, at 8 clients); measured on the `v0.9.8` merge branch, not on this build (section 3); `val1 = val1 ± n` takes the row lock at once since `v0.9.9`, `val2 = val2 ± n` since `v0.9.10` | **Wins (`21,465 TPS` at `-c 16`, scales to `256+` clients)** |
| **Commits That Survive a Power Loss** (section 3.3, `v0.9.15`) | `131 TPS` one-row writes at one client, `153` at 8 (`kosha-front --durable full`, each commit flushed alone); a server process without `--sessions`, the CLI and TLS pass-through sessions flush nothing | **Wins (`286` / `1,246 TPS` with `fsync_writethrough`; group commit)** |
| **Dataset Scale (`100 GB–500 GB` Disk-Bound)** | `32,768` rows in table `t` and `32,768` rows / `4 MB` across dynamic tables, all held in memory; `512` vectors, `512V/2,048E` graph | **Wins (unbounded multi-TB 8 KB `fdatasync` NVMe pages)** |
| **Full ANSI SQL Cost-Based Optimizer & Data Types** | 8 PG Types + `NULL` + `CREATE TABLE` with keys and a hash index, `INSERT` (multi-row, column list, `DEFAULT VALUES`)/`UPDATE`/`DELETE` with `RETURNING`, expressions, `WHERE` with `LIKE`/`ILIKE` and `->>`, `ORDER BY`, `DISTINCT`, `GROUP BY`, `HAVING`, aggregates and one inner join + `JSONB` compared by value + Extended Query with up to 16 typed parameters, ParameterDescription, casts and `\gdesc`; a fixed set of statement forms, and an error for anything else | **Wins (40+ types, arbitrary CTEs, window functions, SQL:2023)** |
| **Authentication & Session Security** | `SCRAM-SHA-256` and `-PLUS`, `.pem` tokens (HMAC or `Ed25519`), signed-proxy ringfence, dept RLS, hash-chained audit, start policy, TLS 1.3 in the server (three cipher suites, `Ed25519` or ECDSA P-256 certificates, client certificates with up to two intermediate CAs, name constraints and a revocation list) or at the front end, every engine file encrypted at rest with rollback detection (also of missing or emptied files and, with `--anchor`, of a whole directory put back) and a master key that can be rotated; damaged and missing pages refused before any answer | **Wins on breadth (more cipher suites and key types, CRL/OCSP, GSS/LDAP, mature tooling)** |

---

## 8. Roadmap Derived Directly From This Benchmark (`v0.8.x` → `v1.0 GA`)

1. **✅ Shipped in `v0.8.1` — PostgreSQL Type System & Dynamic Catalog:** Added 8 native PG Type OIDs (`BIGINT`, `BOOL`, fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB` with live `->> 'key'`, `BYTEA`), SQL `NULL`, `CREATE/DROP TABLE`, and `pg_tables`.
2. **✅ Shipped in `v0.8.2` + `v0.8.3` — Live TCP Wire Acceleration (`10.8×` fewer VM insns) & 256-Entry Inline-XOR CRC-32C:** Replaced eager startup & 10-file `COMMIT` with lazy init, dirty-page-only 256-table inline-XOR Castagnoli CRC-32C `COMMIT`, unrolled uint64 codecs (speeding up 4K native Scale C from `28.0 ms → 24.0 ms`!), zero-alloc formatters, O(1) `SELECT`/`UPDATE` fast-paths, direct-MMIO wire framing, `SET`, and full Extended Query Protocol (`'P'`/`'B'`/`'D'`/`'E'`/`'C'`/`'S'`), cutting per-txn cost to **`22,278` instructions (`~6 µs` native `arm64`)** and reaching `yantra-run`'s host I/O floor (`833 TPS`).
3. **✅ Shipped in `v0.9.0` + `v0.9.1` — Enterprise Identity With No Measurable Throughput Cost:** `SCRAM-SHA-256`, passwordless `.pem` tokens, signed-proxy IPv4 ringfencing, tenant RLS and a hash-chained audit ring added about `2%` to the 50-txn instruction count (`1.42M` → `1.45M`) and left every native workload within timer resolution of `v0.8.3`.
4. **Native Mach-O TCP Sockets & Multi-Client `pgbench -c N` (→ `v1.0`):** Adopt native Mach-O socket execution + multi-accept TCP pooling as Sassembly OS networking lands (`v1.3+`) to lift live `pgwire` TCP throughput from `~800–1,800 TPS` (VM, 500-txn runs) → `10,000+ TPS` (native `arm64`). `v0.9.5` queued clients in `kosha-front`; `v0.9.6` serves several at once (`--sessions N`, one server process per client); `v0.9.7` lets single `SELECT`s run side by side; `v0.9.8` lets transactions overlap with row locks in the front end, while each `COMMIT` is still written one at a time; `v0.9.9` lets `val1 = val1 ± n` take the row lock at once and passes the server's TLS through to several sessions; `v0.9.10` removes the `40001` on inserts of overlapping transactions into a nearly full page.
5. **Unbounded Multi-MB/GB Paged Storage & HNSW (→ `v1.0`):** `v0.9.5` raised the pool from `4,096` to `32,768` rows; `v0.9.6` reuses transaction ids (the old limit of `16,383` write transactions per database is gone) and lets dynamic tables grow to `32,768` rows; `v0.9.7` loads the pages of table `t` only when a statement needs them; `v0.9.8` does so also under `--sessions`, with a master key, and for tables of `1,024` rows or more without overflow pages; `v0.9.9` keeps loading lazily inside overlapping transactions and adds a hash index for dynamic-table keys; `v0.9.10` refuses a missing page file instead of reading it as empty. PostgresBench Scale 1 (`100K` accounts) and Scale 10 (`1M` accounts) still need storage that is not held whole in memory.
