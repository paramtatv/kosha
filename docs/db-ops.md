<img src="../assets/readme/banner-dbops.png" alt="DB Ops" width="100%">

# DB Ops

How to run KoshaDB day to day: building, serving, several clients, transactions and locks, errors, checks, tests and benchmarks.

## Contents
1. [Build and start](#1-build-and-start)
2. [Serving several clients](#2-serving-several-clients)
3. [Transactions, MVCC and locks](#3-transactions-mvcc-and-locks)
4. [Error codes you will see](#4-error-codes-you-will-see)
5. [SQL you can use](#5-sql-you-can-use)
6. [Capacity](#6-capacity)
7. [Checks, tests and benchmarks](#7-checks-tests-and-benchmarks)

## 1. Build and start

```bash
make build                     # CLI (kosha_t1.elf) and pgwire server (kosha_pg.elf); needs only the Sassembly package
make run                       # create the CRC-32C database in ./data
make serve-pg PGPORT=5432      # serve one session (and record it for replay)
scripts/kosha-serve --port 5432 --loop    # keep accepting sessions
```

The Sassembly machine has no clock, entropy source or file access outside its data directory. The launcher (`scripts/kosha-serve`) supplies them: it creates `.entropy` once, rewrites `.clock` every second, and hands a master key in through the machine's input window when you pass `--key-file`.

## 2. Serving several clients

```bash
scripts/kosha-serve --port 5432 --front 127.0.0.1:6432 --sessions 8     # e.g. for pgbench -c 8
```

- With `--front`, a front end (`scripts/kosha-front`) accepts clients and runs up to N sessions.
- Single `SELECT`s run side by side. Transactions overlap, single-row statements on table `t` take row locks in the front end, and each `COMMIT` is written one at a time.
- `--serial-transactions` restores the older one-transaction-at-a-time behaviour.
- TLS can be passed through to several sessions with `--engine-tls --sessions N`.
- **Flushing to the disk (`--durable`, since v0.9.14):** with `--sessions`, a statement is answered only after what it wrote has been flushed. `fsync` is the default and, like PostgreSQL's default on macOS, does not empty the drive's own cache. Use `--durable full` for commits that survive a power loss: since v0.9.15 each commit makes one `F_FULLFSYNC` (and two `F_BARRIERFSYNC` that keep its writes in order); it costs about 2.5× on one-row writes at one client (see the v0.9.15 CHANGELOG). Every answer, reads included, waits until the commits it could have seen are flushed. `off` flushes nothing. A server process without `--sessions`, the CLI and TLS pass-through sessions do not flush yet.
- **Statements checked by the front end (since v0.9.16):** with `--sessions`, `ABORT`, `END` and `START TRANSACTION` are sent on as `ROLLBACK`, `COMMIT` and `BEGIN`. `RESET`, `SHOW`, `current_setting()`, `version()`, `current_schema()`, `current_database()` and `now()` are answered by the front end. `BEGIN` with options, `COMMIT`/`ROLLBACK` with `AND CHAIN`, `ROLLBACK TO SAVEPOINT`, `RELEASE`, `CHECKPOINT`, `REINDEX` and other statements that start with A, B, C or R and that the server does not support are refused with `0A000`; inside a transaction a refusal fails it, as in PostgreSQL (`25P02` until `ROLLBACK`). **Without the front end (a direct connection, the CLI, TLS pass-through) the server still picks these statements by their first letter:** for example `RELEASE` or `RESET` inside a transaction rolls it back, and `CHECKPOINT` commits it.
- **Cancel and `statement_timeout` (since v0.9.16):** a cancel request from the client (Ctrl-C in `psql`) or `statement_timeout` (`SET`, or `options=-c statement_timeout=…` at login) ends a wait for a row lock or for the turn with `57014`. A statement already running in the server is not stopped.

## 3. Transactions, MVCC and locks

- **MVCC and snapshot isolation:** each statement sees a consistent snapshot; readers do not block writers.
- **Row locks and deadlocks:** a wait-for-graph detector (`src/locks.t1`) finds cycles and aborts one transaction. Since v0.9.9, `UPDATE t SET val1 = val1 + n` takes its row lock at once; in an 8-session transfer test this cut deadlocks from 2,802 to 260 and raised commits from 54.2/s to 185.9/s.
- **Commits:** every commit goes through one journal, `कोषदैनिकी`, so all the files it changes are written together ([Disaster recovery](disaster-recovery.md)).
- **Recovery:** 3-pass ARIES (analysis, redo, undo) in `src/kosha.t1`.

## 4. Error codes you will see

KoshaDB uses PostgreSQL's SQLSTATE codes, so client retry logic carries over:

| Code | Meaning | What to do |
|---|---|---|
| `40P01` | deadlock detected | retry the transaction |
| `55P03` | lock not available (timeout) | retry later |
| `40001` | serialization failure | retry the transaction |
| `42501` | insufficient privilege (RBAC) | check the role's grants |
| `XX001` | damaged data: a page, tag or manifest failed its check | stop and restore; see [Disaster recovery](disaster-recovery.md) |
| `22003` | numeric value out of range | fix the value |

## 5. SQL you can use

- **Types:** `BIGINT`/`INT8`, `INTEGER`/`INT`/`INT4` (kept as `BIGINT`: values past the `integer` range are accepted, and clients are told `bigint`), `BOOLEAN`, `NUMERIC`/`DECIMAL` (four decimals, rounded; 14 digits before the point), `TEXT`/`VARCHAR` without a length, `TIMESTAMP` without a precision, `DATE` (kept as `TIMESTAMP`: shown as `2026-01-01 00:00:00`, a time given with it is kept, so `WHERE d = '2026-01-01'` finds only midnight), `UUID`, `JSONB` and `JSON` (both keep the text as written, spacing and duplicate keys included, and are sent as `jsonb`; `->>` takes the last of duplicate keys), `BYTEA`, and `NULL`, with real PostgreSQL type OIDs.
- **Types refused (since v0.9.17, under `kosha-front --sessions`):** the server keeps no size and reads a type by its first letters, so these would not be kept as declared and are refused with `0A000`, naming the type to use: `SMALLINT`/`INT2`, `SERIAL` and its kin (no sequences), `VARCHAR(n)`, `CHAR`/`CHAR(n)`, `NUMERIC(p,s)`, `REAL`/`FLOAT`/`DOUBLE PRECISION` (would be rounded to four decimals), `TIME`, `TIMESTAMPTZ`, `TIMESTAMP(p)`, arrays and any other name. So are `CREATE TABLE IF NOT EXISTS` (it made a table named `if`), `CREATE TEMP`/`UNLOGGED TABLE` and `CREATE TABLE … AS` / `(LIKE …)`, and every `ALTER` other than `ALTER TABLE <name> DEPT <n>`, `ALTER VECTOR | NODE <id> DEPT <n>` and `ALTER ROLE <name> LOCK | UNLOCK | PASSWORD '…'` (the server answered the others, such as `ADD COLUMN` or `ALTER USER … WITH PASSWORD`, without doing anything). **A direct connection, the CLI and TLS pass-through still accept them as before.**
- **Tables:** `CREATE TABLE`/`DROP TABLE` with `PRIMARY KEY`, `UNIQUE` (hash index) and `NOT NULL`; multi-row and column-list `INSERT`, `INSERT … DEFAULT VALUES`, `UPDATE`, `DELETE` and `RETURNING`.
- **Queries:** `WHERE` with `AND`/`OR`/`NOT`/`IN`/`BETWEEN`/`LIKE`/`ILIKE`, expressions and `COALESCE`/`LOWER`/`UPPER`/`LENGTH`, `DISTINCT`, `GROUP BY`, `HAVING`, aggregates, `ORDER BY`/`LIMIT`/`OFFSET`, one inner join, and `->>` on JSONB.
- **Protocol:** simple and extended query (Parse, Bind, Describe, Execute, Close, Sync) with up to 16 parameters, parameter types from Parse, common casts and psql `\gdesc`.

The [full reference](reference.md) and [CHANGELOG.md](../CHANGELOG.md) list everything, with the exact limits of each release.

## 6. Capacity

| Store | Capacity |
|---|---|
| Relational pool (table `t`) | 32,768 MVCC rows in 64 pages, held in memory |
| Dynamic tables | 32,768 rows / 4 MB in total |
| Vectors | 512 vectors × 32 dimensions |
| Graph | 512 vertices, 2,048 edges |
| Text | 8 KB UTF-8 values |

These sizes suit stores that sit close to the application: one per agent, tenant, device or feature.

## 7. Checks, tests and benchmarks

```bash
make cli ARGS="tables-check"      # inspect the dynamic-table store
make cli ARGS="tables-repair"     # salvage a damaged dynamic-table store
make test                         # all 70 test groups
make postgresbench                # TPC-B: KoshaDB and PostgreSQL 17.12 pgbench
make bench                        # relational workloads A, B (1K) and C (4K)
make bench-complex                # analytical and mixed queries Q1–Q6
make bench-vec-graph              # vector 500×16d and graph 500V/2,000E
```

<img src="../assets/readme/benchmarks.png" alt="Benchmarks" width="100%">

Results, methods and the full comparison with PostgreSQL 17.12, including where PostgreSQL leads, are in [BENCHMARKS.md](../BENCHMARKS.md).

---
[Guides](README.md) · [README](../README.md) · [Full reference](reference.md)
