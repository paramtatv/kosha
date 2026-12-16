> This is the full technical reference that used to be the README. Start at the [README](../README.md) for the overview.

# कोषDB (KoshaDB) v0.9.29 — Unified Relational + `pgvector` + Apache AGE + Hybrid GraphRAG + Enterprise Auth (`SCRAM-SHA-256`, `Ed25519` `.pem` Keys, IPv4 Ringfencing, Tenant RLS & ChaCha20 TDE) in 100% Pure Sanskrit (Sassembly `v1.2.1`)

**कोषDB (`KoshaDB`)** is a **100% pure Sassembly** multi-model database engine combining **MVCC Relational Tables with Dynamic `CREATE TABLE`/`DROP TABLE` & 8 PostgreSQL Data Types (`सारणीकोषः`)**, **`pgvector`-compatible Vector Similarity & `IVFFlat` ANN (`सदिश-कोषः`)**, **Apache AGE-compatible Property Graphs & `cypher()` (`आलेख-कोषः`)**, and **Native Hybrid GraphRAG** — served live over official **`psql 17.12`** TCP (`pgwire` v3.0) with **zero Python, zero C, zero Rust runtime, zero OpenSSL, zero FPU/float dependencies** in the engine and server. (The optional host-side front end `scripts/kosha-front`, which serves several clients at once, signs client addresses and can terminate TLS, is a Python script that uses Python's `ssl` module. Since `v0.9.6` the server can also speak TLS 1.3 itself, in pure `.t1`.)

With **v0.9.29**, KoshaDB spans **16 pure `.t1` engine modules, a pure `.t1` TLS 1.3 module, a dynamic-table SQL module + 1 live `pgwire` v3.0 TCP server** (`45,617` total lines compiled natively on **[Sassembly `v1.2.1`](https://github.com/paramtatv/sassembly)**):
- **New in `v0.9.29` (see [CHANGELOG.md](../CHANGELOG.md)):** the CLI grows its row and index arrays to all 64 pages the first time a row goes to page 8 or above. It grew them one page at a time, and rows placed by `id mod 64` reach page 63 by the 64th row, so every array was copied 56 times. `tpcb 10000` costs `28.5M` VM instructions instead of `33.1M` and peaks at `8.64 MB` instead of `13.58 MB`; `find` on a filled 1,000-row table `13.7M` instead of `18.4M`. Output and files are unchanged. The embedded TPC-B's remaining wall-time gap to `v0.9.22` is the checkpoint creating `64` page files instead of `8`.
- **New in `v0.9.24`:** after a write turn, `kosha-front --sessions` takes the pages of table `t` that changed from the server's own report instead of listing every data file and reading the recently written ones again; it still looks at the directory, the journal and the other stores' files. `pgbench` one-row `UPDATE`s `+28%` TPS at one client (`716` → `918`) and `+18%` at 8 (`544` → `642`); transactions `+8%` / `+14%`. `--full-looks` keeps the old way.
- **New in `v0.9.23`:** the CLI places rows of table `t` on page `id mod 64`, as the server has since `v0.9.21`, and reads a page file faster (`find` on 1,000 rows over 64 pages `60.5M` → `19.6M` VM instructions). The server skips pages whose key-mod-64 mask cannot hold a short `BETWEEN` range (`21.3M` → `7.7M` in the test), gives tables under 1,024 rows no page-summary file, and no longer fails an open transaction with `40001` when another session commits to a table with no rows on pages 0–7.
- **New in `v0.9.22`:** rows of directories written before `v0.9.21` move to page `id mod 64` when the server first updates them. The first `UPDATE` of such a row costs `706K` VM instructions (`480K` before); later `UPDATE`s of it `90K` (`483K` before). A directory whose rows have all been updated runs at the TPS of one filled by `v0.9.21`.
- **New in `v0.9.21`:** the server places new rows of table `t` on 64 pages (`id mod 64`) instead of 8, so a commit rewrites a page of about 1/64 of the table: one-row `UPDATE` `483K` → `136K` VM instructions on 1,000 rows. `kosha-front` measures the file clock and re-reads only files changed in the last few ticks (10 ms on APFS) instead of the last 2 s. `pgbench` through the front end: `+41–57%` TPS for one-row `UPDATE`s, `+59–77%` for transactions. Existing rows stay on their pages.
- **New in `v0.9.20` (see [CHANGELOG.md](../CHANGELOG.md)):** the build copies also give short names to globals that other modules name qualified (`मण्डलॱनाम`), renaming each qualified use with the global; the image is the same octets. The server image limit moves to about 1,020,700 octets, which leaves about `5.6K` octets of room.
- **New in `v0.9.19` (see [CHANGELOG.md](../CHANGELOG.md)):** the build copies the server is built from give globals that no other module names short names as well, as `v0.9.11` did for routines, parameters and locals. The image is the same octets. `sassembly-build` now refuses the server image at about 1,020,000 octets instead of about 1,018,200, which leaves about `4.9K` octets of room for the commit changes to come.
- **New in `v0.9.18` (see [CHANGELOG.md](../CHANGELOG.md)):** a commit on table `t` finds the rows of the page it rewrites in one pass over the table instead of two: about `9%` fewer VM instructions per one-row write (`530K` → `483K` on 1,000 rows). Measured with it: a commit costs about 485 instructions per row of the table, because it rewrites and checksums the whole page (an eighth of the table) that holds the changed row.
- **New in `v0.9.17` (see [CHANGELOG.md](../CHANGELOG.md)):** under `kosha-front --sessions`, column types the server would not keep as declared are refused with `0A000`, naming the type to use (`SMALLINT`, `SERIAL`, `VARCHAR(n)`, `CHAR(n)`, `NUMERIC(p,s)`, `REAL` / `DOUBLE PRECISION`, `TIME`, `TIMESTAMPTZ`, arrays, unknown names); so are `CREATE TABLE IF NOT EXISTS` / `TEMP` / `UNLOGGED` / `AS` / `LIKE` and every `ALTER` the server does not implement (it answered `ALTER TABLE … ADD COLUMN` with `SET` and did nothing). Before, these were accepted and the declared size, range or kind was silently not kept.
- **New in `v0.9.16` (see [CHANGELOG.md](../CHANGELOG.md)):** under `kosha-front --sessions`, statements the server picked by their first letter are checked first: `ABORT`, `END` and `START TRANSACTION` become `ROLLBACK`, `COMMIT` and `BEGIN`; `RESET` is answered by the front end; other `A`/`B`/`C`/`R` forms the server would have misread (`ROLLBACK TO SAVEPOINT`, `RELEASE`, `CHECKPOINT`, `REINDEX`, `BEGIN ISOLATION LEVEL …`) are refused with `0A000`, and a refusal inside a transaction fails it (`25P02`). Before, such a statement could silently roll back or commit the open transaction. The front end also answers `SHOW`, `current_setting()`, `version()`, `current_schema()`, `current_database()` and `now()`, sends the usual `ParameterStatus` at login, and ends a wait for a row lock or the turn with `57014` on a cancel request or `statement_timeout`.
- **New in `v0.9.15` (see [CHANGELOG.md](../CHANGELOG.md)):** `--durable full` makes one `F_FULLFSYNC` per commit instead of three (the flushes inside a commit only keep its writes in order, with `F_BARRIERFSYNC`): one-row writes at one client `69` → `131 TPS`, at 8 clients `61` → `153` (PostgreSQL with `fsync_writethrough`: `286` and `1,246`). No answer, a read included, is passed on before the commits it could have seen are flushed (before, a read could show a commit that was not yet on the disk). Commits of several sessions are not flushed together on macOS: a barrier waits for an `F_FULLFSYNC` under way.
- **`v0.9.14`:** commits on the disk before they are answered, under `kosha-front --sessions`: the front end flushes the commit journal and the files the server wrote, and passes on a write's answer only after that. `--durable fsync` (the default, as PostgreSQL's default), `full` (`F_FULLFSYNC`, survives a power loss on macOS; about 6× the cost of a one-row write at one client; about 4× below PostgreSQL with `fsync_writethrough` at one client and 20× below at 8 clients, where PostgreSQL groups its commits) or `off`. A power-loss sweep (Test 70) checks every mixture of flushed and unflushed files. A server process without `--sessions`, the CLI and TLS pass-through sessions do not flush yet: they need a flush call in the Sassembly runtime.
- **New in `v0.9.13` (see [CHANGELOG.md](../CHANGELOG.md)):** `CREATE ROLE` and `DROP ROLE` as in PostgreSQL: a dropped role's slot is used again with nothing of the old role left in it (`CREATE ROLE` after 16 roles had ever existed answered success and made nothing), `54000` when 16 roles exist, `42710` for an existing name, `55006` for dropping the session's own role; `DROP ROLE` switches off the ring-fence rules that name the role. Known limit found: a `COMMIT` is not flushed to the disk (the Sassembly runtime has no `fsync`), so it survives a process crash but not a power loss.
- **New in `v0.9.12` (see [CHANGELOG.md](../CHANGELOG.md)):** `make build` needs no Python: the build step (`tools/build/shake.py`) is now a Sassembly program, `tools/build/shake.t1`, and writes the same copies octet for octet.
- **New in `v0.9.11` (a small release; see [CHANGELOG.md](../CHANGELOG.md)):**
  - **Room in the server image:** `sassembly-build` counts the names it keeps as well as the code, and refused the server above about 1,009,500 octets. The build copies now give module-private routines, parameters and locals short names (the sources keep theirs); the image is the same octets with or without them, and the limit moves to about 1,016,900 octets (measured at about 1,018,200 in `v0.9.18`). Since `v0.9.19` globals that no other module names get short names too, which moves it to about 1,020,000, and since `v0.9.20` their qualified uses (`मण्डलॱनाम`) too, about 1,020,700.
  - **Describe answers with its Execute's error** (`42703`, `42P01`, `0A000`, `42501`) instead of NoData, still without running the statement. `DROP ROLE` answers `DROP ROLE`, `42704` for a missing role, and takes `IF EXISTS`.
  - **Sessions:** `UPDATE t SET val2 = n`, `val1 = val2 ± n` and `val2 = val1 ± n` inside overlapping transactions. A login with a weak password verifier is reported to the operator.
  - **Build and benchmarks:** `shake.py` refuses a missing, duplicate or digit-named module instead of leaving it out silently; `KOSHA_BENCH_PORT_BASE` moves the benchmark ports.
  - **Known fault:** after 16 role slots have ever been used, `CREATE ROLE` answers success but creates nothing (listed under Known limits; fixed in `v0.9.13`).
- **New in `v0.9.10` (see [CHANGELOG.md](../CHANGELOG.md) for the limits of each):**
  - **No answer before a `FATAL`:** a statement that meets a damaged page, a failed tag or a missing page file sends only `FATAL XX001`, no rows and no tag (`v0.9.9` sent, for example, `INSERT 0 1` first). Without a key, a page file that the manifest says holds rows and that is missing or shorter than 40 octets is refused by the server and the CLI; `v0.9.9` read it as an empty page and lost its rows at the next write.
  - **Role statements inside transactions:** `CREATE`/`ALTER`/`DROP ROLE` and `CREATE RINGFENCE RULE` inside `BEGIN … COMMIT|ROLLBACK` follow the transaction; the catalog is saved in the same commit as the rows (`v0.9.9`: `25001`).
  - **Sessions:** inserts of overlapping transactions into a nearly full page no longer get `40001` (8 clients, 2 inserts per transaction: `15–22` → `0` per 1,200 transactions); a manifest of any size up to 131,200 octets is re-read alone; `UPDATE t SET val2 = val2 ± n`; the front end keeps 160 page epochs of row changes (16 clients: page reloads `20–28` → `0`).
  - **Extended protocol:** a Describe never runs the statement (no audit record, lock or page load); ParameterDescription carries the real count and types; more casts (`::double precision`, `::varchar(n)`, `::numeric(p,s)`, `::jsonb`, `::timestamp`, `::uuid`, `::bytea`, …); a leading `+` and `smallint`/`integer`/`bigint` ranges (`22003`); an untyped `name = $n` parameter is text; `\gdesc` with `E'…'` names, 15 columns and more type names.
  - **Table `t`:** `JOIN` with `GROUP BY val2`/`HAVING`, aggregates and `ORDER BY val1 DESC [LIMIT n]`.
  - **Dynamic tables:** expressions in the select list, `WHERE` and `RETURNING` (`+ - * /`, `||`, `COALESCE`, `LOWER`, `UPPER`, `LENGTH`, `->>`), `ILIKE`, `->>` in `WHERE`, `INSERT … DEFAULT VALUES`, `DISTINCT` with `GROUP BY` and aggregates; JSONB compared by value (`1.0 = 1`) in keys, lookups, `GROUP BY`, `DISTINCT` and joins; SQLSTATEs `42803`, `42701` and `22P05` as in PostgreSQL; a scan with `WHERE` back to `12.68M` instructions per 32,768 rows (`16.65M` in `v0.9.9`).
  - **TLS in the server:** `TLS_AES_256_GCM_SHA384`; name constraints (`directoryName`, `dNSName`, `rfc822Name`) of intermediate CAs and of the anchor; the TLS module shares the SHA-256 and SHA-512 code of the other modules; a dudect-style timing test (`tools/tls/dudect.py`) found no timing difference at a resolution of about `2–17 µs`.
  - **Keyed writes:** a keyed multi-file commit writes a sealed journal (`KOSHAJS2`) and encrypts each image once: CLI `insert` on 6,000 rows `1.90×` → `1.71×` the plain instructions. `v0.9.9` drops a non-empty `KOSHAJS2` journal, so start a directory once with `v0.9.10` before going back.
  - **Cost:** the `pgwire` sessions cost about the same as in `v0.9.9` (Simple Query `+0.07%`, Extended Query `−0.8%`) and are still above `v0.9.8` (`+1.95%` and `+2.4%`). Server image `1,007,936` octets (`971,808` in `v0.9.9`; the toolchain accepts `1,047,213`), CLI image `559,677` (`553,685`).
- **New in `v0.9.9`:**
  - **Damaged pages are refused:** a row page whose format word or CRC-32C fails stops the process (`FATAL XX001`) instead of being read as an empty page; on `v0.9.8` one flipped bit hid 368 committed rows and the next `INSERT` overwrote them. In keyed directories a recorded file that is missing, emptied or replaced by a plain file is refused too.
  - **Every commit goes through the journal** (`कोषदैनिकी`), including one-file commits and the role catalog, ring-fence rules and audit log; with a key the journal holds the encrypted image, so it is encrypted once.
  - **Sessions:** `UPDATE t SET val1 = val1 + n` (or `- n`) takes the row lock at once (transfer checker, 8 sessions: `40P01` `2,802` → `260`, commits `54.2/s` → `185.9/s`); lazy loading continues inside overlapping transactions; reads of other stores run beside transactions; a manifest rewrite no longer makes the other sessions reload everything or causes `40001`.
  - **TLS pass-through with `--sessions`** (`kosha-serve --front … --engine-tls --sessions N`); every request takes the turn alone.
  - **P-256 in the server's TLS:** a session with a P-256 client certificate under a P-256 CA costs `79.6M` instructions instead of `184.9M`.
  - **Dynamic tables:** a hash index for `PRIMARY KEY` and `UNIQUE` (2,000 inserts with two `UNIQUE` keys: `548.0M` → `111.2M` instructions), `DISTINCT`, `HAVING`, `LIKE`, multi-row and column-list `INSERT`, `RETURNING`; JSONB `=` compares values.
  - **Extended protocol:** 16 parameters and `2,048` octets of values, parameter types from Parse, casts such as `::int` and `::text`, psql `\gdesc`; Execute sends a RowDescription only after a Describe, as PostgreSQL does.
  - **Encryption at rest:** `kosha audit-head` prints the write number and `kosha-serve --anchor` records it, so a directory put back from a copy older than the last anchor stops `kosha-serve` at start with an alert (exit status 3 unless `--force`).
  - **Cost:** the `pgwire` sessions cost `1.9–3.6%` more instructions than `v0.9.8` (the Extended Query session is `15.8%` above `v0.9.6`). Server image `971,808` octets (`898,224` in `v0.9.8`), CLI image `553,685` (`588,085`).
- **New in `v0.9.8`:**
  - **Transactions overlap under `--sessions`:** single-row statements on table `t` take row locks in the front end (deadlock `40P01`, lock timeout `55P03`) and only `COMMIT`/`ROLLBACK` runs one at a time; `--serial-transactions` keeps the `v0.9.7` behaviour. A TPC-B-like run at 8 clients went from `34` to `68–69 TPS` against `v0.9.7` measured the same day (on that work's own tree).
  - **Bound parameters are values:** a parameter can no longer change the statement it is bound into; the `Execute` messages before one `Sync` are one transaction; the server checks the manifest CRC and refuses a damaged one.
  - **One commit journal for every store** (`कोषदैनिकी`): text, vector, graph, dynamic-table, index and department files change together with the rows; the crash sweeps also damage the journal itself.
  - **Dynamic tables:** `PRIMARY KEY`, `UNIQUE`, `NOT NULL`, `OR`/`NOT`/`IN`/`BETWEEN`, `ORDER BY`/`LIMIT`/`OFFSET`, `GROUP BY` and aggregates, one inner join, checked `TIMESTAMP`/`UUID`/`JSONB`/`BYTEA` values; opening a full store costs `76.9M` instructions instead of `134.6M`.
  - **Lazy page loading** also under `--sessions`, with a master key, and for tables of `1,024` rows or more without overflow pages: a keyed 6,000-row point lookup cost `10.0M` instructions on the `v0.9.8` build (`165.3M` before, measured on the lazy-loading work's tree).
  - **TLS in the server:** `TLS_AES_128_GCM_SHA256`, client certificates with P-256 keys and up to two intermediate CAs, RSA-2048 CAs, key-usage checks and a revocation list (`--tls-client-crl`); idle pass-through sessions are kept alive.
  - **Files at rest:** keyed writes cost `1.9×` the plain instructions instead of `2.5×` (published as `1.7×`, which was measured on the encryption work's own build; corrected in `v0.9.9`); a file put back from an older copy is refused; `kosha-serve --rekey`, `--decrypt`, `--encrypt`; `--weak-change` lets a role with a weak verifier in only to set a new password.
  - **Server image** built without the routines the server cannot reach: `898,224` octets (`877,000` in `v0.9.7`); the toolchain's limit is 1 MiB.
- **Enterprise Identity, Ringfencing, `SCRAM-SHA-256` & Passwordless `.pem` Access (`src/crypto.t1`, `src/auth_catalog.t1`, `src/security.t1` — ZERO OpenSSL!):**
  - **100% Pure `.t1` Cryptography (`src/crypto.t1`):** FIPS 180-4 `SHA-256`, RFC 2104 `HMAC-SHA256`, RFC 2898 `PBKDF2-HMAC-SHA256`, constant-time compare (`समकालतुलना`), RFC 4648 `Base64`, and `.pem` armor encoder/parser.
  - **Real Official `psql 17.12` `SCRAM-SHA-256` (RFC 7677):** Mutual `ClientProof` + `ServerSignature` verification with salted `StoredKey`/`ServerKey` only (**zero plaintext passwords on disk**) a per-login server nonce (a recorded login cannot be replayed), 4096-iteration `PBKDF2` verifiers with install-specific salts, and 5-failure lockout that expires after 900 s when the launcher provides a clock (`make serve-pg` writes `.clock`; without one the lock stays until `ALTER ROLE ... UNLOCK` or offline `auth-unlock <user>`, and the last admin is never locked).
  - **Passwordless `.pem` Private-Key Access (`keygen`, `keygen-ed`, `auth-token`, `./scripts/kosha-psql --key bot.pem`):** Single-use signed `.pem` tokens with versioned key rotation/revocation (static passwords rejected on `PEM-KEY` roles). `keygen` makes a shared `HMAC-SHA256` key (the server stores the same secret); **`keygen-ed` makes an RFC 8032 `Ed25519` key pair in pure `.t1` (`src/ed25519.t1`, with its own `SHA-512`) and the server stores only the public key**, so a copy of the role catalog cannot be used to log in. `keygen <user> <secret>` and `tde-init <secret>` need a secret of at least 32 octets, e.g. `"$(head -c 32 /dev/urandom | xxd -p -c 64)"`.
  - **4-Layer Ringfencing:** Ordered IPv4 CIDR `pg_hba` rules (`CREATE RINGFENCE RULE 10 alice 10.0.0.0/8 SCRAM;`) evaluated against `127.0.0.1` or an address signed by a trusted proxy with a single-use sequence number (`auth-proxy-init`, `auth-proxy-sign <user> <ip> <seq>`; a client cannot name its own address), live per-query RBAC (`42501`), Tenant Row-Level Security (`DEPT N` isolation across `SELECT`, `INSERT`, `UPDATE`, and fast-paths; `ALTER TABLE <name> DEPT <n>` for dynamic tables), and ChaCha20 `.pem` master key TDE (`kosha_master.pem`) + keyed hash-chained `pg_audit_log` (`audit-verify [<entries> <hex>]` against a head recorded with `audit-head`, `audit-reseal`).
  - **Backward-Compatible:** Loopback `127.0.0.1` remains in zero-overhead `trust` mode until `auth-init` or `CREATE ROLE` is initialized.
- **256-Entry Inline-XOR Castagnoli CRC-32C & Ultra-Lean Live TCP `pgwire` v3.0 (`v0.8.2` + `v0.8.3`):**
  - **256-entry byte-table inline-XOR CRC-32C + unrolled uint64 codecs (`src/crc32c.t1`)**, **dirty-page-only `COMMIT`** (10 OS writes → 1), **lazy startup + `1,408 B` page reads**, **zero-alloc formatters**, **O(1) `SELECT` & `UPDATE` fast-paths**, and **direct-MMIO wire framing** — cutting 50-txn Live TCP TPC-B retired instructions by **`10.8×`** (`15.26M` → **`1.42M`**, only **`22,278` marginal insns/txn = `~6 µs` on native `arm64`**) and accelerating native `arm64` 4K Scale C from `28.0 ms` → **`24.0 ms`** (**`2.04×` faster than PG `17.12`**)!
  - **PostgreSQL Extended Query Protocol (`'P'` Parse, `'B'` Bind, `'D'` Describe, `'E'` Execute with `$1..$16` binding since `v0.9.9` (`$1..$4` before), `'C'` Close, `'S'` Sync) + `SET ...`** — certified directly against official `psql 17.12` (`\bind` / `PQexecParams`) with bit-exact `--events` deterministic replay!
- **PostgreSQL Type System & Dynamic `CREATE TABLE` Catalog (`src/schema_catalog.t1` — `सारणीकोषः`):**
  - Dynamic `pg_class` / `pg_attribute` catalog (`CREATE TABLE`, `DROP TABLE`, `SELECT * FROM pg_tables;`) persisted to `कोषसारणयः` with Castagnoli CRC-32C.
  - **8 Native PostgreSQL Data Types + SQL `NULL`** with genuine `pgwire` Type OIDs: signed **`BIGINT`/`INT` (`OID 20`; `INTEGER` is kept as `BIGINT`)**, **`BOOLEAN` (`OID 16`)**, exact fixed-point **`NUMERIC`/`DECIMAL` (`OID 1700`, scale 4, zero float drift)**, UTF-8 **`TEXT`/`VARCHAR` (`OID 25`)**, **`TIMESTAMP`/`DATE` (`OID 1114`; `DATE` is kept as `TIMESTAMP`)**, **`UUID` (`OID 2950`)**, **`JSONB`/`JSON` (`OID 3802`, text kept as written, with live `->> 'key'` extraction!)**, and **`BYTEA` (`OID 17`)**.
- **`pgvector`-Compatible Vector Engine (`src/vector_store.t1` — `सदिशकोषः`):** Up to `512` quantized `int16` vectors × `32` dimensions (zero-FPU offset-binary arithmetic), `<->` (L2 Squared), `<=>` (Cosine Distance `0.0000`–`2.0000` via deterministic integer Newton-Raphson `वर्गमूलम्`), `<#>` (Negative Inner Product), **`O(N log K)` Binary Max-Heap Top-K KNN**, and **`IVFFlat` ANN Index** (K-Means + CSR posting lists + `probes`), persisted to `कोषसदिशः` with Castagnoli CRC-32C.
- **Apache AGE-Compatible Property Graph Engine (`src/graph_store.t1` — `आलेखकोषः`):** Up to `512` labeled vertices & `2,048` directed labeled weighted edges, **`O(V + E)` CSR Adjacency Index**, bounded multi-hop **`MATCH (a)-[:LABEL*1..H]->(b)`**, unweighted **BFS `shortestPath`**, weighted **Dijkstra Binary Min-Heap shortest path**, and fixed-point **PageRank**, persisted to `कोषआलेखः` with Castagnoli CRC-32C.
- **Native Hybrid GraphRAG + Live Official `psql 17.12` SQL (`src/pgwire.t1` → `build/kosha_pg.elf`, `986 KB`):** Official **`psql 17.12`** executes live Simple & Extended Query (`\bind`) SQL, `CREATE TABLE` / `DROP TABLE`, `INSERT INTO vecs`, `ORDER BY emb <-> / <=> '[...]' LIMIT K`, `cypher('g', $$ CREATE / MATCH / shortestPath / weightedShortestPath $$)`, `graphrag('[...]', k, hops)` streaming UTF-8 Devanagari/ASCII text from `पाठकोषः`, PLUS full relational `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT`, and ACID `BEGIN`/`COMMIT`/`ROLLBACK` — with bit-exact offline deterministic replay (`--events`)!
- **Full Enterprise Relational Core (`32,768` MVCC rows in 64 pages, `8 KB` UTF-8 `TEXT`):** Table-Driven Castagnoli CRC-32C, Active-Page Bitmap, `O(N log N)` Shell-Sort B+Tree, Binary Min-Heap Top-K, RBAC + RLS + RFC 8439 ChaCha20 TDE, 3-node Raft failover + split-brain fencing, Replica WAL, `PITR`, `pg_stat`, Snapshot Isolation (`SI`), Row-Level Locks + WFG DFS Deadlock Detector, and 3-Pass ARIES Crash Recovery.

---

## System Architecture (Multi-Model Engine & Zero-Copy Ecosystem)

```mermaid
flowchart TD
    PSQL["Official psql 17.12 Client (TCP pgwire v3.0)"] --> PGW["src/pgwire.t1 (पोजालम्) - Dynamic SQL, pgvector, cypher(), GraphRAG & ACID TX"]
    CLI["Native arm64 CLI (build/kosha_t1.elf)"] --> CORE["src/kosha.t1 (कोषः) - 64-Page MVCC Pool (32,768 rows) & 3-Pass ARIES"]
    PGW --> CORE
    CORE --> BTREE["src/btree.t1 (वृक्षः) - Shell-Sort B+Tree, Hash JOIN & GROUP BY"]
    CORE --> VEC["src/vector_store.t1 (सदिशकोषः) - Quantized Vectors, Min-Heap KNN & IVFFlat"]
    CORE --> GRP["src/graph_store.t1 (आलेखकोषः) - CSR Adjacency, MATCH, BFS, Dijkstra & PageRank"]
    CORE --> TXT["src/text_store.t1 (पाठकोषः) - 8 KB UTF-8 Devanagari & ASCII Store"]
    CORE --> SCH["src/schema_catalog.t1 (सारणीकोषः) - CREATE TABLE, 8 PG Types & JSONB ->>"]
    CORE --> ENT["Enterprise Layer - locks.t1 (SI/WFG), security.t1 (RBAC/ChaCha20), ha_raft.t1 (Raft)"]
    PGW --> VEC
    PGW --> GRP
    PGW --> TXT
    PGW --> SCH
    CORE --> CRC["src/crc32c.t1 (परीक्षकः) - Branchless 16-Entry Castagnoli CRC-32C"]
    VEC --> DISK1["कोषसदिशः (CRC-32C SSD)"]
    GRP --> DISK2["कोषआलेखः (CRC-32C SSD)"]
    TXT --> DISK3["कोषपाठः (CRC-32C SSD)"]
    SCH --> DISK5["कोषसारणयः (CRC-32C SSD)"]
    CRC --> DISK4["कोषसूची + कोषपृष्ठम्0..7 + कोषअग्रलेखः (CRC-32C SSD)"]
    CORE --> JRN["कोषदैनिकी (commit journal: every commit is written here first)"]
    DISK4 -. "Zero-Copy Bridge" .-> PRAVAHA["Pravaha HTTP/1.1 Server (src/kosha_bridge.t1)"]
```

### Live `psql 17.12` Hybrid GraphRAG & Deterministic Replay Sequence

```mermaid
sequenceDiagram
    participant P as psql 17.12 Client
    participant W as kosha_pg.elf (pgwire v3.0)
    participant V as सदिशकोषः (pgvector)
    participant G as आलेखकोषः (Apache AGE)
    participant T as पाठकोषः (UTF-8 TEXT)
    participant L as yantra-run (--record-events)

    P->>W: SSLRequest -> 'N' -> StartupMessage (v3.0)
    W-->>P: AuthenticationOk ('R') + ParameterStatus ('S') + ReadyForQuery ('Z')
    P->>W: Simple Query ('Q'): SELECT * FROM graphrag('[10,20,30,40]', 1, 2)
    W->>V: Exact Cosine (<=>) Binary Max-Heap Top-1 Seed
    V-->>W: Seed Vertex vid=101 (dist=0.0000)
    W->>G: Bounded 2-Hop CSR BFS from vid=101
    G-->>W: Context Subgraph (vid=102 hop=1, vid=103 hop=1)
    W->>T: Lookup UTF-8 Devanagari labels (101, 102, 103)
    T-->>W: पाणिनिः, अष्टाध्यायी, आर्यभटः
    W-->>P: RowDescription ('T') + 3 DataRows ('D') + CommandComplete ('C') + ReadyForQuery ('Z')
    W-->>L: Record deterministic wire event log (bit-exact offline replay via --events)
```

---

## Live Official `psql 17.12` Session: Dynamic `CREATE TABLE` (8 PG Types + `JSONB ->>`) + `pgvector` + Apache AGE + GraphRAG

```text
$ psql "host=127.0.0.1 port=5432 user=paramtatv dbname=kosha sslmode=disable" \
    -c "CREATE TABLE accounts (id BIGINT PRIMARY KEY, active BOOLEAN, balance NUMERIC(12,4), owner TEXT, created_at TIMESTAMP, uid UUID, meta JSONB, sig BYTEA);" \
    -c "INSERT INTO accounts VALUES (1, true, 12345.6789, 'पाणिनिः', '2026-12-08 22:15:00', '550e8400-e29b-41d4-a716-446655440000', '{\"role\":\"architect\",\"tier\":1}', '\\xdeadbeef');" \
    -c "INSERT INTO accounts VALUES (-42, false, -99.5, 'Aryabhata', '2026-12-08 22:20:00', NULL, '{\"role\":\"mathematician\",\"tier\":2}', '\\x010203');" \
    -c "SELECT * FROM accounts;" \
    -c "SELECT id, meta->>'role' FROM accounts;"

CREATE TABLE
INSERT 0 1
INSERT 0 1
 id  | active |  balance   |   owner   |     created_at      |                 uid                  |               meta                |    sig     
-----+--------+------------+-----------+---------------------+--------------------------------------+-----------------------------------+------------
   1 | t      | 12345.6789 | पाणिनिः    | 2026-12-08 22:15:00 | 550e8400-e29b-41d4-a716-446655440000 | {"role":"architect","tier":1}     | \xdeadbeef
 -42 | f      |   -99.5000 | Aryabhata | 2026-12-08 22:20:00 |                                      | {"role":"mathematician","tier":2} | \x010203
(2 rows)

 id  |      val      
-----+---------------
   1 | architect
 -42 | mathematician
(2 rows)
```

```text
$ psql "host=127.0.0.1 port=5432 user=paramtatv dbname=kosha sslmode=disable" \
    -c "INSERT INTO vecs VALUES (101, '[10, 20, 30, 40]');" \
    -c "INSERT INTO vecs VALUES (102, '[12, 19, 31, 38]');" \
    -c "INSERT INTO vecs VALUES (103, '[-30, -20, 5, 10]');" \
    -c "SELECT id, dist FROM vecs ORDER BY emb <=> '[11, 20, 30, 39]' LIMIT 3;" \
    -c "SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ CREATE (102)-[:KNOWS {w: 4}]->(103) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ CREATE (101)-[:CITES {w: 15}]->(103) $$) AS (e agtype);" \
    -c "SELECT * FROM cypher('g', $$ MATCH p = shortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);" \
    -c "SELECT * FROM cypher('g', $$ MATCH p = weightedShortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p $$) AS (p agtype);" \
    -c "SELECT * FROM graphrag('[10, 20, 30, 40]', 1, 2);"

 id  |  dist  
-----+--------
 101 | 0.0000
 102 | 0.0000
 103 | 1.0950
(3 rows)

 hops |   path   
------+----------
    1 | 101->103
(1 row)

 hops |     path      
------+---------------
    7 | 101->102->103
(1 row)

 id  | val1 |               name                
-----+------+-----------------------------------
 101 |    0 | पाणिनिः
 102 |    1 | अष्टाध्यायी
 103 |    1 | आर्यभटः
(3 rows)
```

---

## Visual Performance & Architecture Overview

### 1. Head-to-Head Latency: KoshaDB `v0.9.10` vs. PostgreSQL `17.12` (Lower is Better)

```mermaid
xychart-beta
    title "End-to-End Latency (ms) — KoshaDB v0.9.10 (Bar 1) vs PostgreSQL 17.12 (Bar 2), mains power, median of 3 runs"
    x-axis ["OLTP A", "1K Scale B", "4K Scale C", "Complex Q1-Q5", "Mixed Q6", "Vector 500x16d"]
    y-axis "Milliseconds (ms)" 0 --> 95
    bar [11.5, 16.0, 26.0, 18.0, 9.0, 24.0]
    bar [27.5, 46.0, 51.0, 41.0, 29.0, 60.8]
```

### 2. Performance Across Releases: Cold OLTP Latency vs. PostgreSQL `17.12` Baseline

Even as KoshaDB grew **128× in row capacity** (`256 → 32,768` tuples) and added RBAC/ChaCha20, 3-Node Raft, UTF-8 `TEXT`, `pgvector`, and Apache AGE, cold end-to-end latency remained at **`7.5–13.0 ms`** (vs. PostgreSQL `17.12`'s `23.0–32.0 ms`). The `v0.9.5` and `v0.9.6` points were measured in Low Power Mode, which slowed both engines by about `1.4×`; `v0.9.7` to `v0.9.10` are on mains power. `v0.9.8`'s `9.5 ms` was taken on a day when PostgreSQL measured `26.0 ms` against `24.0 ms` in the `v0.9.7` runs; `v0.9.9`'s `10.0 ms` on a day when PostgreSQL measured `25.0 ms`; `v0.9.10`'s `11.5 ms` on a day when PostgreSQL measured `27.5 ms` (median of 3 runs; the native instruction counts are within `0.01%` of `v0.9.9`, and the cause of the step was not measured). A `0.5 ms` step is one tick of the timer's resolution for a 20-run batch; in 41 interleaved runs on the performance work's own build, Workload A start-up did not move (median `7.86 ms` against `7.91 ms` for `v0.9.8`). The step from `v0.9.4`'s `7.5 ms` is not in the instruction count (it moved by under `1%`); it was traced to process start-up: the native binary grew from `7,810,304` to `12,351,104` octets by `v0.9.7`, and a default run makes 9 refused reads and 9 writes against 2 and 8:

```mermaid
xychart-beta
    title "Release-by-Release Cold OLTP Latency (ms) — KoshaDB vs PostgreSQL 17.12"
    x-axis ["v0.4", "v0.5", "v0.6", "v0.7.0", "v0.7.1", "v0.7.2", "v0.8.0", "v0.9.1", "v0.9.4", "v0.9.5 (Low Power)", "v0.9.6 (Low Power)", "v0.9.7", "v0.9.8", "v0.9.9", "v0.9.10"]
    y-axis "Avg Latency (ms)" 0 --> 35
    line [11.0, 11.0, 13.0, 10.0, 13.0, 11.5, 10.5, 8.5, 7.5, 10.0, 10.5, 9.0, 9.5, 10.0, 11.5]
    line [25.0, 25.0, 25.0, 25.0, 25.0, 25.0, 25.0, 25.0, 23.0, 30.0, 32.0, 24.0, 26.0, 25.0, 27.5]
```
*(Lower line = KoshaDB Native `arm64`; Upper reference line = Local PostgreSQL `17.12` as measured alongside each report, `23.0–32.0 ms`)*

### 3. Codebase Composition (`45,617` Lines of 100% Pure Sassembly `.t1`) & RAM Footprint

```mermaid
pie showData
    title KoshaDB v0.9.29 Pure Sassembly Codebase by Module (Lines)
    "pgwire.t1 (SQL/SCRAM/PEM/Ringfence/Sessions)" : 14398
    "dyn_sql.t1 (Dynamic-Table SQL/Hash Index/Expressions)" : 6351
    "tls13.t1 (TLS 1.3/x25519/P-256/AES-GCM/X.509)" : 5861
    "security.t1 (RBAC/RLS/Files at Rest/Journal)" : 3562
    "kosha.t1 (MVCC/ARIES/CLI/TPC-B)" : 3389
    "auth_catalog.t1 (Roles/HBA/Audit/Policy)" : 2132
    "schema_catalog.t1 (CREATE TABLE/8 Types)" : 1857
    "tde_admin.t1 (tde-* Commands, CLI only)" : 1413
    "ed25519.t1 (Ed25519/SHA-512/SHA-384)" : 1288
    "crypto.t1 (SHA256/PBKDF2/Poly1305/PEM)" : 877
    "btree.t1 (B+Tree/JOIN/GROUP BY)" : 847
    "dyn_admin.t1 (tables-check/repair, CLI only)" : 818
    "graph_store.t1 (Apache AGE Graph)" : 797
    "vector_store.t1 (pgvector/IVFFlat)" : 756
    "complex_bench.t1 (Q1-Q5/Min-Heap)" : 384
    "locks.t1 (SI & WFG Deadlocks)" : 375
    "text_store.t1 (8KB UTF-8 TEXT)" : 186
    "ha_raft.t1 (3-Node Raft HA)" : 176
    "crc32c.t1 (256-Table CRC-32C)" : 150
```

Since `v0.9.10` the benchmark scripts count only the benchmark's own PostgreSQL cluster (its postmaster and that process's children); earlier reports summed every process whose command line contained `postgres:`, which also caught any other PostgreSQL on the machine. With no other PostgreSQL running both counts cover the same processes, so the new count is not why the figure below is higher than the `44.67 MB` of the `v0.9.9` report: PostgreSQL's resident memory varies between days of measurement (`33`–`67 MB` across the last two reports), and the "less RAM" ratio moves with it:

```mermaid
pie showData
    title Active Memory Footprint (RSS in MB — 11.6x Smaller than PG17)
    "KoshaDB v0.9.10 Native (5.31 MB)" : 5.31
    "PostgreSQL 17.12 Benchmark Cluster (61.81 MB)" : 61.81
```

---

## Head-to-Head Benchmark: KoshaDB `v0.9.10` vs. Local PostgreSQL `17.12`

> 📊 **Full PostgresBench-Style Performance Report (modeled after [ClickHouse PostgresBench](https://clickhouse.com/blog/postgresbench), with official `pgbench 17.12` TPS, P50/P95/P99 tail latency curves, `v0.8.1 → v0.9.10` live TCP instruction trajectory, Vector, Graph & honest trade-off scorecard):** See **[BENCHMARKS.md](../BENCHMARKS.md)** (`make postgresbench`).

> **These figures are from `v0.9.10`.** Every tier was re-run on `v0.9.28` ([BENCHMARKS.md](../BENCHMARKS.md), section 1.1): Workload A `9.5` against PostgreSQL's `23.5 ms`, B `29.0` against `41.0`, C `37.0` against `46.0`, `Q1–Q5` `18.0` against `36.0` end to end, `Q6` `8.0` against `23.0`. B and C are slower than in `v0.9.10` because a fresh table is now `64` page files (`v0.9.23`). PostgreSQL was not tuned: `shared_buffers=256MB` is set for the `pgbench` tier only, and the other tiers use `initdb`'s defaults. Only PostgreSQL was measured; no other database, MySQL included. Workloads B and C each time one batch (inserts, an index build, lookups and a checkpoint), not lookups alone.

The figures below were measured on `v0.9.10` (median of 3 runs per tier, `2026-12-11`; see [BENCHMARKS.md](../BENCHMARKS.md)) **on AC power with `powermode 0` (Low Power Mode off)**, load average `2.8–4.0`. KoshaDB's wall-clock figures are `1.0–2.0 ms` above the `v0.9.9` report (Workload A `10.0` → `11.5 ms`, B `14.0` → `16.0`, C `25.0` → `26.0`) while its native instruction counts, `v0.9.8`, `v0.9.9` and `v0.9.10` images measured the same day, are within `0.01%` of `v0.9.9`; PostgreSQL's own figures moved the same way (A `25.0` → `27.5 ms`, B `45.0` → `46.0`, C `50.0` → `51.0`), and the cause of the step was not measured. **Over `pgwire` the sessions cost about what they cost in `v0.9.9` and still more than in `v0.9.8`:** replayed sessions, Simple Query (50 transactions) `+0.07%` against `v0.9.9` and `+1.95%` against `v0.9.8`, Extended Query `−0.8%` and `+2.4%`. The PostgreSQL RSS is now counted for the benchmark's own cluster only (see the chart above). Measured head-to-head on the **exact same Apple M5 Max (Darwin `arm64`)** via `make postgresbench`, `make bench`, `make bench-complex`, and `make bench-vec-graph` against a dedicated ephemeral local **PostgreSQL `17.12`** cluster (zero SQLite — 100% locally measured & exact output cross-verified):

| Metric / Workload (Verified Identical Output) | कोषDB (`KoshaDB` `v0.9.10` Native `arm64`) | PostgreSQL `17.12` (Same Host) | Speedup / Delta |
|---|---|---|---|
| **Binary / Install Footprint** | **`547 KB` ELF64 → `12M` Mach-O** (as printed by the scripts; `986 KB` `pgwire`, which includes TLS 1.3) | **`76.7 MB`** Homebrew bottle (`3,837` files) | **`~6.4×` smaller** |
| **From-Source Full Compile** | **`6.18–6.32 s`** (`18,754` lines, 16 `.t1` engine modules via Stage 1) | `~2–6 minutes` (C multi-core build) | **`~20–60×` faster** |
| **Workload A: 2-Table MVCC + Rollback + `VACUUM` + `JOIN` + `GROUP BY` + `ORDER BY`** | **`11.5 ms`** avg (`0.22–0.23 s` / 20 cold OS runs) | **`27.5 ms`** avg (`0.54–0.57 s` / 20 runs) | **`2.39×` faster** |
| **Workload B, one timed batch: `1,000` Inserts + Index Build + `10,000` PK Lookups + `CHECKPOINT` (not a lookup timing)** | **`16.0 ms`** avg (`175,075,000` sum) | **`46.0 ms`** avg | **`2.88×` faster** |
| **Workload C, one timed batch: `4,000` Inserts + Index Build + `20,000` PK Lookups + `CHECKPOINT` (not a lookup timing)** | **`26.0 ms`** avg (`800,150,000` sum) | **`51.0 ms`** avg | **`1.96×` faster** |
| **Vector Bench (`500×16d`: `50×` L2 + `50×` Cosine + Index Build + `50×` Indexed KNN)** | **`24.0 ms`** total (**`19.0 ms`** compute; L2²=`20,799,129`) | **`60.75 ms`** compute (C `cube` + SQL Cos + GiST; L2²=`20,799,129`) | **`3.20×` faster compute** |
| **Graph Bench (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijkstra + PageRank)** | **`30.0 ms`** total (**`25.0 ms`** compute; `1,691` / `249`) | **`3,396.00 ms`** (`WITH RECURSIVE` 2-hop + BFS alone; `1,691` / `249`) | **`136×` faster compute** |
| **Live TCP Wire TPC-B (`50` / `500` / Extended `\bind` via official `psql 17.12`)** | **`263–556` / `714–820` / `250–278 TPS`** over 3 runs (medians `294` / `725` / `263`; **`29.1K` insns/txn = `7.9×` fewer than `v0.8.1`**; `28.4K` in `v0.9.8`) | **`1,667` / `5,556` / `2,500 TPS`** (`21,465 TPS` `pgbench -c 16`) | **PG17 leads native C TCP & concurrency** |
| **Active Memory Footprint (RSS)** | **`5.31 MB`** peak RSS (`1.67 MB` footprint) | **`61.81 MB`** benchmark cluster RSS (postmaster and its children; PostgreSQL's RSS varies between days) | **`11.6×` less RAM** (this run) |
| **Deterministic TCP Replay** | **Built-in (`--events`, bit-exact SQL + Vector + Graph replay)** | Not supported | Native |

### Complex Analytical & Mixed OLTP/OLAP Query Benchmark (`make bench-complex`, 1,000 rows × 5 depts)
Every query below is cross-checked for **exact identical integer output** against local **PostgreSQL `17.12`** on the same Apple M5 Max (`tests/bench_complex.sh`; `v0.9.10`, median of 3 runs):

| Complex Query Workload (Verified Identical Output) | KoshaDB Pure Compute (`Total − 9.0 ms` cold reload) | PostgreSQL `17.12` In-Engine (`clock_timestamp()`) | KoshaDB End-to-End (Cold OS + CRC-32C) | PostgreSQL `17.12` End-to-End (Warm Server) |
|---|---:|---:|---:|---:|
| **Q1 (`50×`): Hash `JOIN` + `WHERE` + Aggregate** (`401` / `8,516,605`) | **under `1.0 ms`** | `3.11 ms` | `9.0 ms` | — |
| **Q2 (`50×`): `GROUP BY` + `HAVING AVG >= 17500` + Multi-Agg** (`3` / `10,513,500`) | **`~1.0 ms`** | `2.76 ms` | `10.0 ms` | — |
| **Q3 (`200×`): B+Tree Range `BETWEEN 200 AND 700` + Filter** (`201` / `3,366,000`) | **`~1.0–2.0 ms`** | `3.48 ms` | `10.0 ms` | — |
| **Q4 (`50×`): Top-20 `ORDER BY val1 DESC LIMIT 20`** (`20` / `497,150`) | `~3.0 ms` *(Binary Min-Heap)* | **`3.04 ms`** *(binary heap; level)* | `12.0 ms` | — |
| **Q5a (`50×`): Correlated Above-Dept-Avg Subquery** (literal SQL, `500` / `10,628,750`) | **`~1.0–2.0 ms`** *(hash-decorrelated)* | `410.49 ms` *(SubPlan)* | `11.0 ms` | — |
| **Q5b (`50×`): Decorrelated Above-Dept-Avg CTE/`JOIN`** (fair match, `500` / `10,628,750`) | **`~1.0–2.0 ms`** | `5.58 ms` | `11.0 ms` | — |
| **Q1–Q5 Combined (`400` complex queries / run, decorrelated Q5b)** | **`9.0 ms`** (**`2.01×` faster**) | `18.10 ms` | **`18.0 ms`** | **`41.0 ms`** (**`2.28×` faster**) |
| **Q6: Mixed OLTP+OLAP (`200` MVCC `UPDATE` + `100` `DELETE` + `VACUUM` + `JOIN`; KoshaDB's in-process vacuum, PostgreSQL `VACUUM FULL`)** | — | — | **`9.0 ms`** | **`29.0 ms`** (**`3.22×` faster**) |

### Reproducing All 76 Test Groups & Head-to-Head PostgreSQL `17.12` Benchmarks
```bash
make test            # Runs all 76 test groups: SCRAM/.pem/Ed25519 auth, ringfence, RLS, audit, launcher, TLS (server and front end, passed through to several sessions; AES-256-GCM and name constraints), damaged and missing pages, role statements in transactions, CREATE and DROP ROLE as in PostgreSQL, durability, commits flushed before they are answered (a power-loss sweep), overlapping transactions across sessions, files at rest, crash points and the commit journal, unsupported statements, dynamic tables, extended protocol with bound parameters, Relational, 8 PG Types, 32K Pool, pgvector, Apache AGE, GraphRAG, replay & a check for assertions that set -e ignores
make postgresbench   # Runs PostgresBench-style TPC-B suite (KoshaDB native + PG17 pgbench -c 1/-c 8/-c 16 + live Simple & Extended TCP)
make bench           # Spins up ephemeral local PostgreSQL 17.12 and runs Workloads A, B (1K) & C (4K) head-to-head
make bench-complex   # Runs all 6 verified complex analytical & OLTP/OLAP queries (Q1-Q6) vs PostgreSQL 17.12
make bench-vec-graph # Runs 500x16d Vector (L2/Cosine/IVFFlat) & 500V/2000E Graph (MATCH/BFS/Dijkstra/PageRank) vs PG 17.12
```

### Architectural Scope & Fairness Note
- **No `VACUUM` over `pgwire`:** the server answers `VACUUM` (with or without a table name) with `ERROR: statement not supported`. It does not need one for its own writes: a `DELETE` or `UPDATE` through the server removes or rewrites the row in place and leaves no dead row (checked on `v0.9.27`: after three `DELETE`s and one `UPDATE` through the server, a vacuum removed `0` rows). Dead rows come only from the CLI image's own MVCC transactions. The CLI command `vacuum` removes them: stop the server, then run `YANTRA_FILES=./data sassembly-run build/kosha_t1.elf vacuum`. It drops rows no transaction can still see, rebuilds the index and writes a checkpoint, then prints `शोधनम्` and the number of rows removed. Dynamic `CREATE TABLE` tables have no vacuum command; the server compacts their store itself when a write needs room. The `VACUUM` in Workload A and `Q6` above is the CLI image's in-process vacuum.
- **Compiled Operators vs. Live Dynamic SQL:** `kosha_pg.elf` dynamically parses and executes runtime Simple & Extended Query (`\bind`) SQL, dynamic `CREATE TABLE` (8 PG types + `NULL` + `JSONB ->>`), `JOIN`, `GROUP BY`, `pgvector`, Apache AGE `cypher()`, `graphrag()`, and ACID `BEGIN`/`COMMIT`/`ROLLBACK` over official `psql 17.12`, while `make bench-complex` and `make bench-vec-graph` compare KoshaDB's compiled `.t1` operators against PostgreSQL `17.12` in-engine execution.
- **Where PostgreSQL 17 Still Leads Today (Full Breakdown in [BENCHMARKS.md](../BENCHMARKS.md)):** PostgreSQL 17 handles multi-TB disk-bound tables (`100 GB–500 GB` PostgresBench scale), 40+ data types, full SQL:2023 cost-based planning, and high multi-client TCP concurrency (`21,465 TPS` at `-c 16` in this report, scaling to `256+` clients). KoshaDB `v0.9.10` caps at `32,768` MVCC rows in table `t` and `32,768` rows / `4 MB` across dynamic `CREATE TABLE` tables (all held in memory; a fixed set of statement forms; a hash index for keys, built in each process's memory), `256` UTF-8 `TEXT` entries (`8 KB`), `512` vectors (`32` dims), and `512V/2,048E` graphs, and runs its live `pgwire` TCP server as a single-accept `yantra-run` VM process: one client per process; `scripts/kosha-front --sessions N` serves several clients by running one process each, with single `SELECT`s side by side and transactions overlapping under row locks, each `COMMIT` written one at a time (`250–820 TPS` over live TCP for a single client in this report; wall time there is host I/O and varies run to run).

---

## Postgres + `pgvector` + Apache AGE → KoshaDB `v0.8.0` Mapping

| Ecosystem Concept | KoshaDB `v0.8.0` (Sanskrit `.t1`) | Module |
|---|---|---|
| **Dynamic `CREATE TABLE` + 8 PG Types + `JSONB ->>`** | `सारणीकोषः` (`सारणीसृष्टिः`, `स्तम्भयोजनम्`, `जसननिष्कर्षणम्`) | `pg_class`/`pg_attribute` catalog, `BIGINT`/`BOOL`/`NUMERIC`/`TEXT`/`TIMESTAMP`/`UUID`/`JSONB`/`BYTEA` + `NULL` (`src/schema_catalog.t1`) |
| **`pgvector` (`<->`, `<=>`, `<#>`, `IVFFlat`)** | `सदिशकोषः` (`सदिशखोजः`, `गुच्छनिर्माणम्`, `गुच्छखोजः`, `वर्गमूलम्`) | 512×32 quantized vectors, Binary Max-Heap KNN & IVFFlat (`src/vector_store.t1`) |
| **Apache AGE (`cypher()`, CSR, `MATCH`, `shortestPath`)** | `आलेखकोषः` (`संलग्नतानिर्माणम्`, `आलेखखोजः`, `लघुपथः`, `भारलघुपथः`, `पृष्ठक्रमगणना`) | 512V/2,048E property graph, BFS, Dijkstra & PageRank (`src/graph_store.t1`) |
| **Dynamic-SQL + Vector + Graph `pgwire` v3.0 (`psql 17.12`)** | `पोजालम्` (SQL + `JOIN`/`GROUP BY` + `vecs` + `cypher()` + `graphrag()` + ACID TX) | Live TCP server + deterministic replay (`src/pgwire.t1`) |
| **Variable-Length UTF-8 `TEXT` Store (`8 KB`)** | `पाठकोषः` (`पाठस्थापनम्`, `पाठदर्शनम्`, `कोषपाठः` + CRC-32C) | 256-entry UTF-8 Devanagari & ASCII store (`src/text_store.t1`) |
| **Table-Driven Castagnoli `pg_crc32c`** | `परीक्षकःॱचक्रपरीक्षा` (16-entry nibble table, `0x82F63B78`) | Branchless per-page, catalog, index, text & WAL CRC-32C (`src/crc32c.t1`) |
| **Binary Min-Heap Top-K & Analytical Queries** | `जटिलपरीक्षा` (`प्रश्न१`..`प्रश्न५`, `O(N log K)` Min-Heap) | Hash `JOIN`, `GROUP BY HAVING`, Range, Top-K & Subquery (`src/complex_bench.t1`) |
| **RBAC, Row-Level Security & ChaCha20 TDE** | `सुरक्षा` (`भूमिकाधिकारः`, `पङ्क्तिअधिकारः`, `पृष्ठगुप्तीकरणम्`) | RBAC, RLS & RFC 8439 ChaCha20 (`src/security.t1`) |
| **HA Raft Failover, Replica WAL & PITR** | `स्थायित्वम्` (`नेतृत्वचयनम्`, `बहुमतलेखनम्`, `कालयात्रा`) | 3-node Raft quorum, split-brain fencing & PITR (`src/ha_raft.t1`) |
| **Snapshot Isolation & Deadlock Detector** | `संवरणम्` (`स्नैपशॉटग्रहणम्`, `तालाग्रहणम्`, `चक्रअन्वेषणम्`) | SI First-Committer-Wins + WFG DFS cycle abort (`src/locks.t1`) |
| **`O(N log N)` B+Tree, Range, Hash `JOIN`, `GROUP BY`** | `वृक्षः` (`सूचीक्रमः`, `वृक्षमौनअन्वेषणम्`, `संयोगअन्वेषणम्`) | 32,768-row primary/secondary index, Hash `JOIN` & `GROUP BY` (`src/btree.t1`) |
| **64-Page Buffer Pool (8 home + 56 overflow), Active-Page Bitmap & ARIES** | `पृष्ठसञ्चयः` + `पुनर्प्राप्तिः` + `कोषस्थितिदर्शनम्` | 32,768 MVCC tuples, 3-Pass ARIES recovery, `tpcb` & `pg_stat` (`src/kosha.t1`) |

---

## Quickstart (Sassembly `v1.2.1` Native + Live `psql` Server)

```bash
make build                                # Compile kosha_t1.elf (16 modules) & kosha_pg.elf (pgwire v3.0 + TLS 1.3; needs only the Sassembly package)
make run                                  # Initialize 8-page CRC-32C DB in ./data
make cli ARGS="tset 101 पाणिनि"            # Store variable-length UTF-8 Devanagari TEXT with CRC-32C
make cli ARGS="vset 101 10,20,30,40"      # Store quantized vector embedding (`कोषसदिशः` CRC-32C)
make cli ARGS="gedge 101 102 1 3"         # Create weighted property graph edge (`कोषआलेखः` CRC-32C)
make cli ARGS="graphrag 1 2 10,20,30,40"  # Run Hybrid GraphRAG (Vector -> Graph -> UTF-8 TEXT)
make serve-pg PGPORT=5432                 # Terminal 1: start live pgwire v3.0 TCP server
# The same launcher with the master key and the audit anchor kept outside ./data (see scripts/kosha-serve --help):
#   scripts/kosha-serve --port 5432 --key-file ~/kosha-keys/master.pem --anchor ~/kosha-keys/audit.anchor --strict --loop
# TLS 1.3 in the server itself (Ed25519 or ECDSA P-256 certificate; needs ./data/.entropy or a master key):
#   make cli ARGS="auth-init paramtatv '<password>'"     # once: a role with a password (channel binding needs a password login)
#   scripts/kosha-front --make-cert ~/kosha-keys/tls --cert-type ecdsa
#   scripts/kosha-serve --port 5432 --tls-cert ~/kosha-keys/tls/kosha-front.crt --tls-key ~/kosha-keys/tls/kosha-front.key
#   psql "host=localhost port=5432 user=paramtatv dbname=kosha sslmode=verify-full sslrootcert=$HOME/kosha-keys/tls/kosha-front.crt channel_binding=require"
#   (add --tls-client-ca CA.crt [--tls-client-crl REVOKED] [--tls-require-client-cert] for client certificates; add --front 0.0.0.0:6432 --engine-tls
#    --sign-address to pass the server's TLS through the front end for remote clients, and --sessions N for several of them;
#    with TLS passed through, every request takes the turn alone)
# Several clients at once (single SELECTs side by side; transactions overlap with row locks, each COMMIT is
# written one at a time; --serial-transactions for the v0.9.7 behaviour), e.g. for pgbench -c 8:
#   scripts/kosha-serve --port 5432 --front 127.0.0.1:6432 --sessions 8
#   (each statement is answered after its writes are flushed; add --durable full for commits that survive a power loss on macOS)
# Change the master key, or go back to plain files (offline; see CHANGELOG.md):
#   scripts/kosha-serve --key-file ~/kosha-keys/master.pem --rekey ~/kosha-keys/new.pem   # key kept outside ./data
#   make cli ARGS="tde-rekey"      # new key from kosha_master.new.pem, or a secret of 32+ octets as the argument
#   make cli ARGS="tde-decrypt"
# Inspect or salvage a damaged dynamic-table store:
#   make cli ARGS="tables-check" ; make cli ARGS="tables-repair"
# With TLS at the front end and signed client addresses on port 6432 (scripts/kosha-front):
#   scripts/kosha-front --make-cert ~/kosha-keys/tls && make cli ARGS="auth-proxy-init"   # once: certificate + proxy key
#   scripts/kosha-serve --port 5432 --front 0.0.0.0:6432 --tls-cert ~/kosha-keys/tls/kosha-front.crt \
#       --tls-key ~/kosha-keys/tls/kosha-front.key --require-tls --sign-address
#   psql "host=127.0.0.1 port=6432 user=paramtatv dbname=kosha sslmode=require"
# An Ed25519 key for a role (the server keeps only the public key), then a passwordless login with it:
#   make cli ARGS="keygen-ed bot - 2 1" && scripts/kosha-psql --key bot.pem -U bot -h 127.0.0.1 -p 5432 -d kosha
psql -h 127.0.0.1 -p 5432 -U paramtatv -d kosha -c "SELECT * FROM graphrag('[10,20,30,40]', 1, 2);"
make replay-pg                            # Deterministically replay the live psql session offline!
make test && make postgresbench           # Run all 76 test groups & PostgresBench-style benchmark vs PG 17.12
```

---

## Roadmap: `v0.8.x` → Enterprise GA (`v1.0`) → Agentic Era (`v1.5+`)

- [x] **v0.2 — Native `v1.2.1` Compilation & Single-File SSD Persistence**
- [x] **v0.3 — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES & B-Tree CLI**
- [x] **v0.4 — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & SQL Runner**
- [x] **v0.5 — Live Binary `pgwire` v3.0 TCP Server + Deterministic Replay, Snapshot Isolation (`SI`), Row-Level Locks & WFG Deadlock Detector**
- [x] **v0.6 — Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20), 3-Node Raft Failover + Split-Brain Fencing, Replica WAL, PITR & `pg_stat`**
- [x] **v0.7.0 — Official `psql 17.12` Certification, Table-Driven Castagnoli CRC-32C (4× faster), Active-Page Bitmap, `O(N log N)` Shell-Sort B+Tree, 1,024-Row Pool & Head-to-Head PostgreSQL 17.12 Benchmarks**
- [x] **v0.7.1 — Binary Min-Heap `O(N log K)` Top-K Sort (Q4 parity with PG 17.12), Variable-Length UTF-8 `TEXT` Column Store (`पाठकोषः`), & Dynamic Runtime SQL + Live Durable DML over Official `psql 17.12` TCP**
- [x] **v0.7.2 — 4× Scaled 4,096-Row Pool (`8 × 512`) & 8 KB UTF-8 `TEXT` Store, plus Live Multi-Table Hash `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT` & ACID `BEGIN`/`COMMIT`/`ROLLBACK` over Official `psql 17.12`**
- [x] **v0.8.0 — Unified Relational + `pgvector` (`सदिशकोषः`: `<->`, `<=>`, `<#>`, Binary Max-Heap KNN, `IVFFlat`) + Apache AGE Property Graph (`आलेखकोषः`: CSR, `cypher()`, `MATCH`, BFS `shortestPath`, Dijkstra, PageRank) + Native Hybrid GraphRAG over Official `psql 17.12`**
- [x] **v0.8.1 — PostgreSQL Type System (`BIGINT`, `BOOL`, exact fixed-point `NUMERIC`, `TEXT`, `TIMESTAMP`, `UUID`, `JSONB ->>`, `BYTEA`, SQL `NULL`) & Dynamic `CREATE TABLE` / `DROP TABLE` / `pg_tables` Catalog (`सारणीकोषः`)**
- [x] **v0.8.2 — Live TCP Wire TPC-B Acceleration (`4×–6×` TPS, `5.87×` fewer VM instructions via Dirty-Page CRC-32C `COMMIT`, Lazy Startup, Zero-Alloc Formatters & O(1) `WHERE id = N` Fast-Path) + Full PostgreSQL Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'` `\bind`) & `SET`**
- [x] **v0.8.3 — 256-Entry Inline-XOR Castagnoli CRC-32C + Unrolled `अष्टलेखः`/`अष्टपठनम्` (`15.0 ms` 1K `3.00×` & `24.0 ms` 4K `2.04×` vs PG 17.12), O(1) `UPDATE` Fast-Path, Zero-Alloc Decimal Formatter & Direct-MMIO Wire Framing (`22,278` insns/txn — `10.8×` fewer than `v0.8.1`, reaching `yantra-run`'s host I/O floor!)**
- [x] **v0.9.0 — Enterprise Identity, Roles (`CREATE/ALTER/DROP ROLE`, `pg_roles`), IPv4 CIDR Ringfencing (`CREATE RINGFENCE RULE`), Live `psql 17.12` `SCRAM-SHA-256` (zero plaintext passwords), Passwordless `.pem` Key Auth (`keygen`, `./scripts/kosha-psql --key`), Tenant RLS + RBAC (`42501`), `kosha_master.pem` ChaCha20 TDE, and Hash-Chained `pg_audit_log` — 100% Pure `.t1`, ZERO OpenSSL!**
- [x] **v0.9.1 — Security hardening of the v0.9.0 perimeter:** proxy-signed ringfence addresses, per-login `SCRAM` server nonce, single-use `.pem` tokens, keys derived from a caller-supplied secret, tenant RLS on every `UPDATE` path, keyword-position statement parsing, wrap-safe audit chain, and lockout that cannot take out the last admin. See [CHANGELOG.md](../CHANGELOG.md).
- [x] **v0.9.2 — Closing the v0.9.1 known limits:** default-strength (4096-iteration) verifiers that finish (`PBKDF2` cut from over 800M to 216M instructions), install-specific salts, timed lock expiry via a host clock file, single-use proxy signatures, keyed audit chain with `audit-head` / `audit-reseal`, tenant RLS on `INSERT`, own-row `pg_roles`, and department-owned dynamic tables. See [CHANGELOG.md](../CHANGELOG.md).
- [x] **v0.9.3 — `audit-verify <entries> <hex>`:** checks the audit log against a head recorded outside the data directory, detecting a rewrite or rollback even by someone who holds the key. See [CHANGELOG.md](../CHANGELOG.md).
- [x] **v0.9.4 — Closing the v0.9.3 known limits:** department ownership for vectors, graph vertices and edges (searches, traversals and `graphrag` row text are filtered per tenant; `ALTER VECTOR|NODE <id> DEPT <n>`), `cypher()` writes need WRITER, per-address login throttle for the last ADMIN, `ALTER ROLE <name> PASSWORD`, `auth-weak`, `SELECT <integer>`, the `scripts/kosha-serve` launcher (entropy pool, clock, master key kept outside the data directory, automatic audit-head anchoring) and a single `VERSION` file. See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.5 — Closing the v0.9.4 known limits:** pure-`.t1` RFC 8032 `Ed25519` keys (`keygen-ed`; the catalog keeps only the public key), a `32,768`-row pool (64 pages) and `16,383` write transactions per database, the master key handed to the machine without ever being written into the data directory, a start policy the server enforces itself (`auth-policy`, `kosha-serve --strict`), a remote audit-anchor hook (`--anchor-cmd`), and `scripts/kosha-front` (TLS, queueing of simultaneous clients, signed client addresses). See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.6 — Closing the v0.9.5 known limits:** several sessions at once through `kosha-front --sessions` (taking turns), TLS 1.3 inside the server in pure `.t1`, every data file encrypted at rest under a master key, transaction-id reuse, a larger WAL, dynamic tables up to `32,768` rows, a start policy and an audit anchor that do not depend on the data directory, fixed-instruction-count `Ed25519` signing, and errors for statements the server does not implement (it used to answer them from table `t`). The live `pgwire` path costs `13–41%` more instructions per session than `v0.9.5`. See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.7 — Closing the v0.9.6 known limits:** atomic checkpoints and commits (a journal in the WAL file; the fault was reproduced on `v0.9.6`), `UPDATE`/`DELETE`/`WHERE`/select lists on dynamic tables with `tables-check` and `tables-repair`, select lists, checked `HAVING` and unique ids on table `t`, multi-statement strings as one transaction, lazy page loading, single `SELECT`s running side by side across sessions, idle clients kept alive, client certificates, ECDSA P-256 certificates and `SCRAM-SHA-256-PLUS` in the server's TLS, every engine file encrypted at rest with `tde-rekey` and `tde-decrypt`. First benchmarks on mains power since `v0.9.4`. See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.8 — Closing the v0.9.7 known limits:** overlapping transactions under `--sessions` with row locks in the front end (`40P01`, `55P03`, `--serial-transactions`), bound parameters put in as values, the `Execute` messages before one `Sync` as one transaction, the manifest CRC checked by the server, one commit journal for every store with torn-journal crash sweeps, keys, `OR`/`IN`/`BETWEEN`, `ORDER BY`, `GROUP BY`, aggregates, one inner join and checked values for dynamic tables, lazy page loading in every configuration, `TLS_AES_128_GCM_SHA256`, certificate chains, RSA-2048 CAs and a revocation list in the server's TLS, keyed writes at `1.9×` the plain cost (published as `1.7×`; corrected in `v0.9.9`) with rollback detection, `kosha-serve --rekey/--decrypt/--encrypt`, and a server image built without unreachable routines (`898,224` octets). See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.9 — Closing the v0.9.8 known limits:** damaged row pages refused instead of read as empty (the loss of committed rows was reproduced on `v0.9.8`), every commit journalled including roles, ring-fence rules and the audit log, missing or emptied recorded files and put-back directories detected at rest (`--anchor` records the write number), `val1 = val1 ± n` as a single-row write, lazy loading inside overlapping transactions and manifest rewrites without full reloads under `--sessions`, TLS pass-through with `--sessions`, P-256 at `79.6M` instead of `184.9M` instructions per client-certificate session, a hash index, `DISTINCT`, `HAVING`, `LIKE`, `RETURNING` and multi-row `INSERT` for dynamic tables, 16 typed parameters, casts and `\gdesc`. The `pgwire` sessions cost `1.9–3.6%` more instructions than in `v0.9.8`. See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.10 — Closing the v0.9.9 known limits:** no answer before a `FATAL` and missing page files refused without a key, role statements inside transactions, inserts into a nearly full page and large manifests without `40001` under `--sessions`, `val2 = val2 ± n`, a Describe that does not run the statement, real ParameterDescription types, more casts and integer ranges, `JOIN` with `GROUP BY`/aggregates/`ORDER BY` on table `t`, expressions, `ILIKE`, `DEFAULT VALUES` and JSONB compared by value for dynamic tables, `TLS_AES_256_GCM_SHA384` and name constraints in the server's TLS, and keyed writes at `1.71×` the plain cost with a sealed journal. Server image `1,007,936` octets. See [CHANGELOG.md](../CHANGELOG.md).

- [x] **v0.9.11 — Room in the server image:** short names in the build copies (same image octets), Describe answers with its Execute's error, `DROP ROLE`, `val2` updates in overlapping transactions, weak verifiers reported at login, a loud module check in the build.

- [x] **v0.9.12 — The build step in Sassembly:** `tools/build/shake.t1` replaces `shake.py`; `make build` needs only the Sassembly package, and gives the same images.

- [x] **v0.9.13 — Roles as in PostgreSQL:** dropped roles' slots used again (wiped), `54000`, `42710`, `55006`; ring-fence rules of a dropped role switched off.
- [x] **v0.9.14 — Commits on the disk before they are answered:** `kosha-front --durable fsync|full|off`; power-loss sweep. Still to come: the engine's own flush (Sassembly runtime call).
- [x] **v0.9.15 — One full flush per commit:** `F_BARRIERFSYNC` inside the commit, one `F_FULLFSYNC` before the answer; reads wait for the commits they see. Still to come: commits of several sessions flushed together (needs a journal that commits append to, with pages written later).
- [x] **v0.9.16 — Statements the server misread, checked in the front end:** `ABORT` / `END` / `START TRANSACTION` mapped, `RESET` and `SHOW` answered, the rest refused (`0A000`); cancel requests and `statement_timeout` end waits (`57014`). Still to come: the same in the server itself (direct connections, the CLI, TLS pass-through), and running statements that can be cancelled.
- [x] **v0.9.17 — Column types not kept as declared, refused in the front end:** an allow-list of the types the server keeps without losing a value (`BIGINT`, `INTEGER`, `BOOLEAN`, `NUMERIC`, `TEXT`, `VARCHAR`, `TIMESTAMP`, `DATE`, `UUID`, `JSONB`, `JSON`, `BYTEA`); `CREATE TABLE` forms and `ALTER`s the server misreads refused. Still to come: sizes, ranges and the other types kept by the server itself.
- [x] **v0.9.18 — Commit cost measured; one pass over the table per page write:** a commit's cost is set by the page it rewrites and checksums (an eighth of table `t`). Still to come: fewer octets per commit (smaller pages, or a journal that commits append to), which needs room in the server image first.
- [x] **v0.9.19 — Room in the server image:** short names for globals in the build copies (same image octets), about `1.8K` octets more room.
- [x] **v0.9.20 — Room in the server image:** short names for globals other modules name qualified, renamed in every module (same image octets), about `700` octets more room.
- [x] **v0.9.21 — Smaller pages for commits:** new rows on 64 pages instead of 8, and the front end's content re-check limited to a few ticks of the measured file clock: `+41–77%` TPS through `kosha-front`. Still to come: moving rows of existing directories, a journal that commits append to.
- [x] **v0.9.22 — Existing rows move to 64 pages:** a row on its `v0.9.20` page moves to page `id mod 64` at its first `UPDATE` through the server; other sessions see the move. Still to come: moving rows that are never updated, the CLI's own placement, a journal that commits append to.
- [x] **v0.9.23 — The CLI places rows by `id mod 64`:** CLI inserts go to page `id mod 64`; the server prunes short ranges by the key-mod-64 mask. Still to come: moving rows that are never updated, a journal that commits append to.
- [x] **v0.9.24 — The front end trusts the server's write report:** after a write turn only the directory, the journal and the other stores' files are looked at; the changed pages of table `t` come from the server's report. Still to come: one system call per octet of socket output (a Sassembly runtime matter), a journal that commits append to.
- [x] **v0.9.25 — Commits leave their journal (`--durable off`):** a commit writes the journal and its files and leaves the journal; a left journal is emptied before any later write outside a journal, and a stopped commit is found from its server process. Still to come: one system call per octet of socket output and several connections per process (Sassembly runtime matters), one event-log write per statement.
- [x] **v0.9.26 — Prepared statements after an error:** a Parse the server skipped after an error never decides the turn of a later Bind. Still to come: one system call per octet of socket output and several connections per process (Sassembly runtime matters), one event-log write per statement.
- [x] **v0.9.27 — The statement an Execute runs:** requests are classified by what their Executes run, from the front end's copy of the server's current statement and bound values. Still to come: one system call per octet of socket output and several connections per process (Sassembly runtime matters), one event-log write per statement.
- [x] **v0.9.28 — The index sort on 64 pages:** the CLI's index build is no longer slow on the `id mod 64` layout (Knuth's gaps; equal keys by page and slot), and every benchmark tier is re-measured. Still to come: a fresh small table is `64` files, which costs about `12 ms` per load from empty on this host.
- [x] **v0.9.29 — The CLI's page arrays grow once:** the CLI grows its row and index arrays to all 64 pages at once instead of one page at a time (`4.6M` VM instructions and about `5 MB` less in every run that touches page 8 or above). Still to come: the checkpoint of a fresh table creates `64` files, about `0.30 ms` each on this host, nearly all of it the file write itself (the Sassembly runtime and the operating system).

### Next (`v0.9.x` → `v1.0 GA`)
- Writes that do not wait for each other at `COMMIT`, overlapping requests under TLS pass-through, RSA server keys and AES-CCM in the server's TLS, an index file that is not encrypted again on every write, put-backs detected without an `--anchor` record, `INSERT … SELECT`, subqueries, joins with table `t` and expressions compiled once per statement for dynamic tables, HNSW multi-layer vector graph, and unbounded multi-GB `fdatasync` NVMe pages (`100K`–`1M+` accounts).

### Join the Ecosystem
KoshaDB is **100% open source** and commercial-friendly. Pairs zero-copy with **[Pravaha](https://github.com/paramtatv/pravah)** and **[Sassembly](https://github.com/paramtatv/sassembly)**.
