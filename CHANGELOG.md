# Changelog — कोषDB (KoshaDB)

All notable changes to **KoshaDB** are documented in this file.

---

## [v0.9.4] — Closing the `v0.9.3` Known Limits: Tenant Boundary for Vectors & Graph Data, Per-Address Admin Throttle, Host Launcher

### Fixed
- **Vectors and graph data had no tenant boundary.** Every vector, graph vertex and graph edge now has an owning department (`0` = shared). A non-ADMIN session reads shared items and its own department's, creates items in its own department, and can overwrite only its own. Vector searches (exact and IVFFlat), `MATCH` traversals and both shortest-path queries skip what the session may not see; an edge counts only if it and both its endpoints are visible. A refused write is audited and answers `access denied`.
- **`graphrag()` returned the text of any row.** The text for a key is now sent only if the session may read the row of table `t` with that key; otherwise the column is `NULL`.
- **`cypher()` `CREATE` did not check the write level.** It arrives inside a `SELECT`, so a READER could create vertices and edges. It now needs WRITER, like `INSERT`.
- **Guessing the last ADMIN's password locked the ADMIN out.** With a host clock, failures against the last usable ADMIN are counted per client address: five failures lock that address for 60 s, and the administrator still logs in from any other address or from the loopback. Only an ADMIN login clears an address's count.
- **`SELECT 1` returned table `t`'s columns with zero rows.** `SELECT <integer>` with nothing after it now returns the literal in one column.
- **Roles created before `v0.9.2` kept a 64-iteration verifier with no way to list or fix them.** `auth-weak` lists every role below 4096 iterations, and `ALTER ROLE <name> PASSWORD '<pw>'` (ADMIN) sets a new verifier at 4096 iterations under a fresh salt.

### Added
- **`scripts/kosha-serve`** — the host launcher behind `make serve-pg`. It creates `.entropy` from `/dev/urandom` if the data directory has none, writes `.clock` every second while the server runs, and optionally:
  - `--key-file PATH` keeps `kosha_master.pem` outside the data directory: copied in for the run, removed afterwards. A data directory used this way refuses to start without the key.
  - `--anchor FILE` checks the audit log against the last head recorded in that file before the server starts, and appends the new head after each session. A log that was rewritten or rolled back between runs stops the launcher (exit 3; `--force` overrides).
  - `--loop` serves one client after another.
- **`ALTER VECTOR <id> DEPT <n>`** and **`ALTER NODE <id> DEPT <n>`** (ADMIN) move an item to a department; `0` makes it shared again.
- **`VERSION`** — one file holds the release number. The benchmark scripts and the launcher read it, and the test suite fails if the README title, the newest CHANGELOG section or any script names a different release.

### Changed
- Vector and graph files that contain owned items use new formats (`कोषसदिशः` magic `1447379797`, `कोषआलेखः` magic `1196576841`) that append the departments. A store in which everything is shared is still written in the previous format, byte for byte.
- `make serve-pg` now needs both images (it uses the CLI for the audit check) and runs `scripts/kosha-serve`.
- The test `ALTER ROLE carol PASSWORD 'ignored'` (which used to be a no-op) now changes the password, so that test uses a different unrecognised word.

### Upgrading from `v0.9.3`
- Existing vectors, vertices and edges are **shared** after the upgrade: every role can still read them. Assign them with `ALTER VECTOR` / `ALTER NODE` where they belong to one tenant.
- Run `make cli ARGS="auth-weak"` and reset each listed role with `ALTER ROLE <name> PASSWORD '<pw>'`.
- A `v0.9.3` binary cannot read a vector or graph file once it contains owned items: it treats the file as absent and would overwrite it on the next write. Do not run older binaries on a data directory after tenants have written vectors or graph data.

### Known limits
- **The master key is inside the data directory while the server runs.** The runtime cannot open files outside `YANTRA_FILES`, so `--key-file` protects the key at rest only. An interrupted launcher (`kill -9`) leaves the staged copy behind; the next start with the same `--key-file` removes it on exit.
- **Anchoring happens between sessions.** A rewrite made while one session is open is caught at the next start, not immediately, and only if the anchor file is somewhere the attacker cannot write.
- **Lock expiry and proxy-signature freshness still depend on the launcher writing `.clock`.** A server started some other way has no clock and applies neither.
- **The per-address throttle has 8 slots.** If more than 8 addresses are guessing at the last ADMIN at once, the role-wide 60 s lock applies again. Without a proxy every client is `127.0.0.1`, so the throttle is then one shared lock, as before.
- **Shared items are writable only by ADMIN and by department-0 roles.** A non-ADMIN that tries to attach an edge to another department's vertex is refused, which tells it that the vertex id exists.
- **The IVFFlat centroids are trained on all vectors**, so one tenant's data slightly influences which lists another tenant's search probes. Results are still filtered per tenant.
- **Edges keep their creator's department**; there is no statement to reassign an edge.
- **`पृच्छानिष्पादनम्` (the query dispatcher) is at a compiler limit**: adding one more local variable to it makes `sassembly-build` reject the module (status 1601). New statement handlers must go into their own routines, as the ones in this release do.
- Not attempted, still on the roadmap: asymmetric `Ed25519` keys, more than one client per server process, TLS, and tables beyond the 4,096-row pool. The first is a feature of its own; the others are limits of the runtime or of the storage design.
- The one unexplained `make bench` failure reported for `v0.9.2` has not recurred and is still unexplained.

### Verification
- **29/29** test groups pass (`make test`) on the final build. New groups: tenant boundary for vectors, graph vertices, edges and `graphrag` text (Test 24); `auth-weak`, `ALTER ROLE … PASSWORD` and the per-address throttle for the last ADMIN (Test 25); the `kosha-serve` launcher, including external key staging and the audit anchor check (Test 26); and a release-label check that fails when a script or document names a different version than `VERSION`.
- All four benchmark scripts were run `3` times each on this build; all `12` runs exited `0` and the verified checksums are unchanged. `BENCHMARKS.md` and the README tables now carry these `v0.9.4` figures.
- The intermittent benchmark failure seen once on `v0.9.3` did not recur in those `12` runs; its cause was not found.

---

## [v0.9.3] — Audit Log Verification Against an Externally Recorded Head

### Added
- **`audit-verify <entries> <hex>`** checks the log against a head recorded earlier with `audit-head` and prints a fourth field: `1` the log still contains that entry with that digest (it extends the recorded log), `0` it does not or the log now has fewer entries (rewritten or rolled back), `2` that entry has left the 64-entry ring and can no longer be checked. This is the check that catches a rewrite by someone who holds both the log and `kosha_master.pem`, provided the head was stored somewhere they cannot write. Because the ring keeps 64 entries, a head must be recorded at least once every 64 events to stay checkable. Plain `audit-verify` prints the same three fields as before.

### Verification
- **26/26** test groups pass (`make test`). New checks: an older and a newer recorded head both verify; a wrong digest, a head with a higher entry count than the log, and an older log file put back all fail; a head 64 entries old reports `2`.

---

## [v0.9.2] — Closing the `v0.9.1` Known Limits: Full-Strength Verifiers, Timed Lockout, Single-Use Proxy Signatures, Keyed Audit Chain & Tenant Isolation on Write

Addresses the limits listed under `v0.9.1` and four gaps found while fixing them. Two changes need action on upgrade; see **Upgrading**.

### Fixed
- **Default-strength passwords were unusable.** `auth-init` at its default of 4096 `PBKDF2` iterations needed more than 800M instructions and never finished inside the step ceilings the Makefile and tests used, so every working setup used 64 iterations. `SHA-256` compression is now one allocation-free routine with inline xor and rotate, and `PBKDF2` keeps the two `HMAC` pad blocks as midstates (two compressions per iteration, no allocation). 4096 iterations now cost `215.7M` instructions (`0.08 s` native, `1.0 s` in the emulator).
- **`CREATE ROLE ... PASSWORD` used 64 iterations.** It now uses 4096, PostgreSQL's default.
- **`make run` / `make cli` step ceiling.** Raised from 10M to `CLI_STEPS` (1,000M); `serve-pg` / `replay-pg` use `PG_STEPS` (4,000M) so a session can create several roles.
- **`SCRAM` salt derived from the role name.** The salt is now `HMAC-SHA256(install secret, name || index || iterations || login counter || previous salt)`, where the install secret is the TDE master key and/or the host pool `.entropy`. It differs between installs and changes on every password change.
- **`INSERT INTO t` ignored the row's department.** A non-`ADMIN` role can now insert only rows of its own department; anything else is `42501` and is audited.
- **`pg_roles` listed every account to every role.** A non-`ADMIN` session now sees only its own row. (`pg_audit_log` was already `ADMIN`-only.)
- **Dynamic tables had no tenant boundary.** `ALTER TABLE <name> DEPT <n>` gives a table to one department: other non-`ADMIN` roles cannot `SELECT` from it or `INSERT` into it and do not see it in `pg_tables`. Department `0` (the default) means shared, as before.
- **Locks could not expire.** The launcher (`make serve-pg`) now writes epoch seconds to `.clock` in the data directory once a second, and the server reads it at login. An auto-lock records its time and expires after 900 s. A file that is absent or not a plausible time is ignored, so no expiry is granted on garbage.
- **Unlimited online guessing against the last `ADMIN`.** With a clock, the last usable `ADMIN` is auto-locked too, for 60 s. Without a clock it is still never auto-locked.
- **Reusable proxy signature.** The signature now covers a sequence number (`proxy_seq`) that the server accepts at most once (it keeps the highest accepted value in `कोषप्रतिनिधिगणकः`). With a clock, a microsecond-epoch sequence number more than 300 s from now is refused as well.
- **Unkeyed audit chain.** With a TDE master key the chain is a MAC chain: `HMAC-SHA256(K, entry)` with `K = HMAC-SHA256(master key, "AUD1")`. Rewriting the file and recomputing plain hashes no longer yields a log that verifies. New `audit-head` prints `<entries> <hex digest>` so the head can be recorded outside the data directory.
- **Old audit files stuck as "not intact".** New offline `audit-reseal` re-chains the retained entries under the current keying and records a `RESEAL` event (type 8). It covers `v0.9.0` logs that wrapped without an anchor, `v0.9.1` logs written before the chain was keyed, and a file that failed its checksum (which restarts empty).
- **`make bench` could stop with a bare `Error 1`.** One run in nine failed that way during the `v0.9.1` re-measurement and it could not be reproduced. The workload loops now report the failing iteration, its exit status and the raw timer output. The cause of that one failure is still unknown.

### Changed
- A forwarding proxy now sends `options='-c client_ip=<ip> -c proxy_seq=<n> -c proxy_sig=<sig>'`, and `auth-proxy-sign <user> <ipv4> <seq>` takes the sequence number. Microseconds since the epoch is the convention for `<seq>`.
- New CLI commands: `audit-reseal`, `audit-head`. New SQL: `ALTER TABLE <name> DEPT <n>`.
- `भूमिकाताला` (lock state) now holds `0` open, `1` locked by an administrator (never expires), `2` auto-locked with no clock, or the epoch second of an auto-lock.

### Upgrading from `v0.9.1`
- **Audit log with TDE:** the existing chain was written unkeyed and now reports not intact. Inspect it, then run `audit-reseal` once.
- **Proxies:** a `v0.9.1` signature without `proxy_seq` is refused.
- Existing roles keep their old salt and iteration count until their password is set again.

### Known limits
- Lock expiry and proxy freshness depend on the host writing `.clock`. If the launcher does not, behaviour is as in `v0.9.1` (locks stay until cleared; the last `ADMIN` is not auto-locked).
- With a clock, five bad passwords lock the only `ADMIN` for 60 s, so a remote peer can keep that account locked for as long as it keeps trying. `auth-unlock` (offline) still works.
- The audit MAC key is derived from `kosha_master.pem`, which normally sits in the same data directory. The MAC chain protects against someone who can write the audit file but not read the key; against someone who has both, only a head recorded elsewhere (`audit-head`) detects a rewrite. Without TDE the chain is plain `SHA-256` as before.
- With neither TDE nor `.entropy` provisioned, the salt key is zero and the salt is only as unpredictable as the login counter.
- Vectors, `TEXT` values and graph data have no tenant boundary; only table `t` rows and dynamic tables do.
- A replay (`--events`) reads `.clock` as it is at replay time; keep the file with the data directory snapshot when bit-exact replay of a login matters.

### Verification
- **26/26** test groups pass (`make test`). New checks: a default-strength (4096) role logs in over official `psql 17.12`; installs with different entropy pools store different verifiers for the same password and identical pools store identical ones; a lock expires at exactly 900 s (60 s for the last `ADMIN`) and not one second earlier, and an implausible clock file grants nothing; a forwarded login replayed with the same sequence number is refused, as is a signature presented with another or no sequence number; a tenant cannot insert a row of another department, sees only itself in `pg_roles`, and cannot read, write or list another department's dynamic table until it is reassigned; the audit chain does not verify without the master key; `audit-head` changes with every entry; a damaged log verifies again after `audit-reseal`.
- All four benchmark tiers re-run on the new build: results are inside the run-to-run spread reported for `v0.9.1`.

---

## [v0.9.1] — Security Hardening of the `v0.9.0` Perimeter (review fixes)

Fixes ten defects found in review of `v0.9.0`. Three of them change how the CLI and clients are used; see **Changed**.

### Fixed
- **Ringfence address spoofing.** The session address was taken from a client-supplied `client_ip`. The socket device serves the loopback only and has no peer-address register, so the address is now `127.0.0.1` unless a trusted proxy signed it (see **Changed**). An unsigned or wrongly signed claim is refused with `28000`.
- **`SCRAM-SHA-256` replay.** The server nonce was the constant `k91srv` and the `r=` in client-final was not checked. The nonce is now derived per login from a persisted counter (`कोषसत्रगणकः`) and the role's `ServerKey`, and client-final must echo it exactly.
- **Reusable passwordless tokens.** A `KOSHA-PEM-V1` token is now single-use: its nonce must be a number strictly greater than the last one accepted for the role.
- **Low-entropy keys.** `tde-init` used 8 bits of its seed and `keygen` 16 bits, both with default seeds. Keys are now `HMAC-SHA256` of a caller-supplied secret of at least 32 octets; there are no defaults.
- **Tenant RLS on `UPDATE`.** The department check ran only on the fixed-offset fast path. It now runs on the general `UPDATE ... SET val1` loop and on `UPDATE ... SET name = '...'`.
- **`CREATE ROLE` options read from the password.** Options are parsed word by word and parsing stops at `PASSWORD` or the first quote.
- **Statement hijacking.** `CREATE`/`ALTER`/`DROP` and `current_user`/`pg_roles`/`pg_audit_log`/`pg_tables` were matched as substrings anywhere in the query. They are now matched as keywords in position. `ALTER ROLE x <anything>` no longer locks the role; only `LOCK` does.
- **Audit log after 64 events.** `audit-verify` returned "intact" unchecked once the ring wrapped. The chain now carries an anchor across wraps and is always verified. A file that fails its magic or CRC-32C check is reported as not intact.
- **Remote lockout of the only admin.** The last usable `ADMIN` role is never auto-locked. Other roles still lock after five failures.
- **Passwords longer than 64 octets.** The verifier is now derived from the whole password.

### Changed
- `tde-init <secret>` and `keygen <user> <secret> [level] [dept]` take a secret of at least 32 octets, for example `"$(head -c 32 /dev/urandom | xxd -p -c 64)"`. With no secret they read a host-provided pool file `.entropy` in the data directory. A short secret is refused and nothing is written.
- New CLI commands: `auth-unlock <user>` (offline unlock), `auth-proxy-init <secret>` (writes the proxy key `कोषप्रतिनिधिकुञ्जी`) and `auth-proxy-sign <user> <ipv4>` (prints the signature).
- A forwarding proxy passes the client address as `options='-c client_ip=<ip> -c proxy_sig=<sig>'`.
- `scripts/kosha-psql` sends a microsecond clock reading as the token nonce.

### Known limits
- The machine has no clock, so a lock cannot expire; it is cleared by `ALTER ROLE ... UNLOCK` or `auth-unlock`. The last admin is exempt from lockout, so its password can be guessed online without limit.
- The proxy signature is fixed per (user, address); whoever can read the proxy-to-server hop can reuse it for that same user and address.
- The audit chain is unkeyed. It detects edits to the retained 64 entries, not a rewrite of the whole chain by someone who can write the file.
- A v0.9.0 audit file that had already wrapped has no anchor and verifies as not intact.

### Verification
- **24/24** test groups pass (`make test`). New checks: a recorded login replayed against the next server state is refused; a token presented twice is refused the second time; spoofed and mis-signed addresses are refused; three `UPDATE` spellings against another tenant's row all return `UPDATE 0`; a password containing `superman1 dept7 writer` yields a `READER`; `CREATE TABLE user_roles` creates a table; five bad logins do not lock the last admin; the audit chain verifies after 110 entries and a damaged file does not.

---

## [v0.9.0] — Enterprise Identity, Roles, IPv4 CIDR Ringfencing, `SCRAM-SHA-256`, Passwordless `.pem` Key Auth & Hash-Chained Audit Log (`ZERO OpenSSL`)

**Release Highlights:** KoshaDB `v0.9.0` adds a complete, PostgreSQL-compatible security perimeter across `kosha_pg.elf` and `kosha_t1.elf` — **100% pure Sassembly `v1.2.1` (`13,178` lines across 14 `.t1` modules), zero OpenSSL, zero C, zero Rust, zero Python**.

### Added
- **Pure-`.t1` Cryptography Stdlib (`src/crypto.t1` — `गूढलेखः`):**
  - FIPS 180-4 `SHA-256` (`शा२५६`), RFC 2104 `HMAC-SHA256` (`प्रमाणीकरणम्`), RFC 2898 `PBKDF2-HMAC-SHA256` (`कुञ्जीव्युत्पादनम्`), constant-time byte comparison (`समकालतुलना`), RFC 4648 `Base64` (`षष्ट्यक्षरलेखः`/`षष्ट्यक्षरपठनम्`), and `.pem` armor encoder/parser (`पेमलेखः`/`पेमपठनम्`).
- **Identity, Roles & Salted `SCRAM-SHA-256` (`src/auth_catalog.t1` — `अधिकारकोषः`):**
  - Persisted to ChaCha20-encrypted + Castagnoli CRC-32C `कोषअधिकारः` (`StoredKey` + `ServerKey` only — **zero plaintext passwords on disk**).
  - Real RFC 7677 `SCRAM-SHA-256` wire handshake certified against unmodified official **`psql 17.12`**, with 5-failure auto-lockout.
  - SQL DDL & Introspection: `CREATE ROLE ... [SUPERUSER|WRITER|READER] [DEPT N] [PASSWORD '...']`, `ALTER ROLE ... LOCK|UNLOCK`, `DROP ROLE ...`, `SELECT current_user;`, `SELECT * FROM pg_roles;`, `SELECT * FROM pg_audit_log;`.
- **Passwordless `.pem` Private-Key Auth & `kosha_master.pem` TDE (`src/security.t1`, `scripts/kosha-psql`):**
  - CLI commands: `tde-init`, `auth-init`, `keygen <user> [seed] [level] [dept]`, `auth-token <pem> <user> <nonce>`, `audit-verify`.
  - `./scripts/kosha-psql --key bot_ci.pem -U bot_ci ...` signs short-lived `KOSHA-PEM-V1` challenge tokens for passwordless `psql 17.12` access; rotating a key (`keygen`) immediately revokes all prior `.pem` files.
- **4-Layer Ringfencing & Hash-Chained Audit Log:**
  - Ordered IPv4 CIDR rules (`CREATE RINGFENCE RULE <prio> <role|all> <cidr> <DENY|TRUST|SCRAM|PEM>`, `कोषपरिमण्डलः`), live RBAC (`42501`), Tenant RLS (`DEPT N` isolation across `SELECT`, `UPDATE`, and fast-paths), and `SHA-256` hash-chained `कोषसुरक्षालेखः`.

### Verification
- **22/22** KoshaDB test suites pass (`make test`), adding Tests 18–22 certifying `SCRAM-SHA-256`, zero plaintext passwords on disk, passwordless `.pem` access + key rotation revocation, IPv4 CIDR `10.0.0.0/8` vs `192.168.1.50` ringfencing, Tenant RLS + RBAC `42501`, `kosha_master.pem` TDE, `pg_audit_log`, and bit-exact `--events` replay.
- **Pravaha `v0.6.0`** full-stack zero-copy integration passes (`./tests/run_tests.sh`).

---

## [v0.8.3] — 256-Entry Inline-XOR Castagnoli CRC-32C, Unrolled Binary Codecs & Sub-23K Instruction Live `pgwire` TPC-B (`10.8×` vs. `v0.8.1`)

**Release Highlights:** KoshaDB `v0.8.3` halves live TCP TPC-B retired instructions *again* (`45,522` → **`22,278` marginal instructions/txn** — **`10.8×` fewer than `v0.8.1`**) while accelerating native `arm64` 1K/4K storage checkpoints (`15.0 ms` = **`3.00×` faster** & `24.0 ms` = **`2.04×` faster** than PostgreSQL `17.12`) via a 256-entry inline-XOR Castagnoli CRC-32C byte table, fully unrolled uint64 codecs, O(1) `UPDATE` fast-path, zero-alloc decimal formatting, and direct-MMIO wire framing.

### Optimized
- **256-Entry Inline-XOR Castagnoli CRC-32C & Fully Unrolled `अष्टलेखः`/`अष्टपठनम्` (`src/crc32c.t1`):**
  - Derives the full 256-entry Castagnoli (`0x82F63B78`) byte lookup table once lazily from the 16-entry nibble table and inlines XOR (`(a + b) - ((a & b) << 1)`) with zero helper calls inside the checksum loop — cutting dirty-page `COMMIT` instructions **`3.3×`** (`20,369` → `6,220` insns) and cutting native `arm64` 4K Scale C from `28.0 ms` → **`24.0 ms`** (`2.04×` faster than PG `17.12`).
- **O(1) `UPDATE t SET val1 = V WHERE id = ID` Fast-Path & Zero-Alloc Formatters (`src/pgwire.t1`):**
  - Eliminated keyword/quote scans on standard `UPDATE` statements, removed per-call heap allocation in `अङ्कप्रारूपम्` (`फअङ्काः`) and `पृष्ठलेखनम्` (`रक्षणस्थितिः` + single-step slice grow), and deferred `अङ्कप्रारूपम्` past `BEGIN`/`COMMIT` in `आदेशप्रकारप्रेषणम्`.
- **Direct-MMIO Hot-Path Wire Framing (`src/pgwire.t1`):**
  - Eliminated nested `एकप्रेषणम्` / `बृहद्वर्णः` / `एकग्रहणम्` wrapper calls in `चतुरष्टप्रेषणम्`, `द्व्यष्टप्रेषणम्`, `तत्परप्रेषणम्`, `स्तम्भविवरणम्`, `दत्तपङ्क्तिप्रेषणम्`, `आदेशप्रकारप्रेषणम्`, and the `'Q'` message reader loop.

### Measured Results (Apple M5 Max, Darwin `arm64`)
- **50-Txn Live TCP TPC-B (`psql 17.12`):** `15,257,169` (`v0.8.1`) → `2,597,040` (`v0.8.2`) → **`1,417,226` instructions** (**`10.8×` reduction**).
- **500-Txn Sustained Live TCP TPC-B (`psql 17.12`):** `23,174,228` (`v0.8.2`) → **`11,442,364` instructions (`22,278` marginal insns/txn = `~6 µs` on native `arm64`)**; wall time held steady at `0.60 s` (`833.3 TPS`), proving KoshaDB has reached `yantra-run`'s host-side per-byte `--record-events` + APFS rewrite ceiling.
- **Native `arm64` Scale Workloads vs. PostgreSQL `17.12`:** Workload B (1K) **`15.0 ms`** vs. `45.0 ms` (**`3.00×` faster**); Workload C (4K) **`24.0 ms`** vs. `49.0 ms` (**`2.04×` faster**).
- **Verification:** **17/17** KoshaDB suites (`make test`, Test 17 tightened to `< 500K` insns at `355,730`) + **Pravaha `v0.6.0`** full-stack zero-copy integration pass.

---

## [v0.8.2] — Live TCP Wire TPC-B Acceleration (`4×–6×`) & Full PostgreSQL Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`)

**Release Highlights:** KoshaDB `v0.8.2` eliminates the two dominant bottlenecks in the live `pgwire` v3.0 TCP server (`src/pgwire.t1`) — eager startup zeroing (`3.70M` insns) and full 10-file `COMMIT` writes — cutting retired VM instructions by **`5.87×`** and lifting live official `psql 17.12` TCP throughput by **`4.0×–6.0×`** (`138.9 TPS` → **`555.6–833.3 TPS`**) with **zero durability loss**, while adding full **PostgreSQL Extended Query Protocol (`'P'/'B'/'D'/'E'/'C'/'S'`)** and `SET ...` session support.

### Added & Optimized
- **Lazy Subsystem Startup & Fast `1,408 B` Page Reads (`src/pgwire.t1`):**
  - Deferred `पाठकोषः` (`TEXT`) and `विभागभारणम्` (`depts`) disk loads until first touched, removed the unused `4,096`-row startup clear loop, and switched `पृष्ठभारणम्` to a `1,408 B` fast buffer (with automatic `20,600 B` fallback for pages > 34 rows).
  - **Result:** 1-query live TCP startup dropped from **`3,701,327` → `320,923` retired VM instructions (`11.5×` reduction)**.
- **Dirty-Page-Only Castagnoli CRC-32C `COMMIT` (`मलिनपृष्ठम्[0..7]`):**
  - Tracks per-page and per-subsystem dirty bits (`सूचीमलिनम्`, `पाठमलिनम्`, `सदिशमलिनम्`, `आलेखमलिनम्`, `सारणीमलिनम्`, `लेखशून्यम्`) so steady-state `UPDATE ...; COMMIT;` writes **1 dirty Castagnoli CRC-32C page file** instead of all 10 files (8 pages + `कोषसूची` + `कोषपाठः`), preserving strict per-`COMMIT` crash durability.
- **Zero-Alloc Formatters & O(1) `WHERE id = N` Fast-Path:**
  - Replaced per-row stack-buffer zeroing in `दत्तपङ्क्तिप्रेषणम्` with reusable module buffers (`फपा१`/`फपा२`/`फपा३`), added an O(1) prefix fast-path for `SELECT * FROM t WHERE id = <N>` bypassing 15+ keyword scans, and added `SET ...` session command support.
- **Full PostgreSQL Extended Query Protocol (`'P'` Parse, `'B'` Bind, `'D'` Describe, `'E'` Execute, `'C'` Close, `'S'` Sync):**
  - Parses parameterized SQL (`$1..$4`), binds text parameters, emits `ParseComplete ('1')`, `BindComplete ('2')`, `ParameterDescription ('t')`, `RowDescription ('T')` / `NoData ('n')`, `DataRow ('D')`, `CommandComplete ('C')`, `CloseComplete ('3')`, and `ReadyForQuery ('Z')` on `Sync`. Certified directly against official `psql 17.12` `\bind` (`PQexecParams`).

### Measured Before vs. After Benchmarks (`make postgresbench` vs. Local PostgreSQL `17.12`, Apple M5 Max)
- **50-Txn Live TCP Wire TPC-B (Simple Query via `psql 17.12`):** `0.36 s` (`138.9 TPS`, `15,257,169` insns) → **`0.09 s` (`555.6 TPS`, `2,597,040` insns — `4.0×` faster wall-clock, `5.87×` fewer VM instructions)**.
- **500-Txn Sustained Live TCP Wire TPC-B (`2,000` SQL stmts via `psql 17.12`):** **`0.60 s` (`833.3 TPS`, `23,174,228` insns = `46.3K`/txn)** vs. PG `17.12` `0.09 s` (`5,555.6 TPS`).
- **50-Txn Live Extended Query TPC-B (`\bind` `PQexecParams` via `psql 17.12`):** **`0.08 s` (`625.0 TPS`, `3,179,111` insns)** vs. PG `17.12` `0.02 s` (`2,500.0 TPS`).
- **Test Suite:** Expanded to **17/17** suites (`tests/run_tests.sh`), adding Test 17 certifying `\bind` Extended Query, `SET`, cold SSD CRC-32C persistence, `< 1M` instruction regression gate (`389,715` insns), and bit-exact `--events` replay, plus Pravaha `v0.6.0` zero-copy cross-verification.

---

## [v0.8.1] — PostgreSQL Type System (8 PG Types + `NULL` + `JSONB ->>`) & Dynamic `CREATE TABLE` / `DROP TABLE` Catalog (`सारणीकोषः`)

**Release Highlights:** KoshaDB `v0.8.1` adds a dynamic `pg_class` / `pg_attribute` schema catalog (`src/schema_catalog.t1`) supporting user-defined `CREATE TABLE` / `DROP TABLE` DDL and **8 native PostgreSQL data types + SQL `NULL`** with genuine `pgwire` Type OIDs over official **`psql 17.12`** — **100% pure Sassembly `v1.2.1` (`9,779` lines across 11 engine modules + `pgwire` TCP server), zero Python, zero C, zero Rust, zero FPU**.

### Added
- **Dynamic `pg_class` / `pg_attribute` Schema Catalog (`src/schema_catalog.t1` — `सारणीकोषः`):**
  - Up to `16` concurrent user-defined tables × `8` typed columns × `512` rows + `16 KB` variable-length value pool, persisted durably to `कोषसारणयः` with Castagnoli CRC-32C (`magic "SCHM"`).
  - Native `CREATE TABLE <name> (col1 TYPE1, ...)`, `DROP TABLE <name>`, and `SELECT * FROM pg_tables;` system catalog introspection over live `psql 17.12`.
- **8 Native PostgreSQL Data Types + SQL `NULL` (with Genuine `pgwire` v3.0 Type OIDs):**
  - Signed **`BIGINT` / `INT` (`OID 20`)**: full negative & positive 64-bit integers + signed `WHERE col0 = -42` filtering.
  - **`BOOLEAN` (`OID 16`)**: `true`/`false` parsed and formatted as PostgreSQL `'t'` / `'f'`.
  - Exact Fixed-Point **`NUMERIC` / `DECIMAL` (`OID 1700`)**: scale-4 deterministic decimal (`12345.6789`, `-99.5000`) with zero floating-point drift.
  - Variable-Length UTF-8 **`TEXT` / `VARCHAR` (`OID 25`)**: full Devanagari (`पाणिनिः`) & ASCII support.
  - **`TIMESTAMP` / `DATE` (`OID 1114`)**, **`UUID` (`OID 2950`)**, **`BYTEA` (`OID 17`, `\xdeadbeef`)**, and **`JSONB` / `JSON` (`OID 3802`)** with live **`col->>'key'` path extraction**!
- **Certification & Regression Verification:**
  - All **16/16** KoshaDB test suites pass (`make test`), including live `psql 17.12` 8-type `CREATE TABLE` / `INSERT` / `SELECT` / `WHERE id = -42` / `meta->>'role'` / `pg_tables` / `DROP TABLE`, cold OS `kosha_t1.elf type-test` CRC-32C reload, bit-exact `--events` replay, and Pravaha `v0.6.0` zero-copy cross-verification.

---

## [v0.8.0] — Native `pgvector` (`सदिशकोषः`) + Apache AGE Property Graph (`आलेखकोषः`) + Hybrid GraphRAG over Official `psql 17.12`

**Release Highlights:** KoshaDB `v0.8.0` evolves into a **Unified Multi-Model Database** combining **MVCC Relational Tables (`4,096` rows)**, **`pgvector`-compatible Vector Similarity & `IVFFlat` ANN (`src/vector_store.t1`)**, **Apache AGE-compatible Property Graphs & `cypher()` (`src/graph_store.t1`)**, and **Native Hybrid GraphRAG** — **100% pure Sassembly `v1.2.1` (`8,162` lines, 10 engine modules + `pgwire` TCP server), zero Python, zero C, zero Rust, zero FPU/float dependencies**.

### Added
- **`pgvector`-Compatible Vector Engine (`src/vector_store.t1` — `सदिशकोषः`):**
  - Up to `512` quantized `int16` vectors × `32` dimensions (offset-binary `+32768`, zero FPU), persisted to `कोषसदिशः` with Castagnoli CRC-32C.
  - Operators: `<->` L2 Squared Distance, `<=>` Cosine Distance (`0.0000`–`2.0000` via deterministic Newton-Raphson integer `वर्गमूलम्`), `<#>` Negative Inner Product.
  - Exact `O(N log K)` Binary Max-Heap Top-K KNN (`सदिशखोजः`) + `IVFFlat` ANN Index (`गुच्छनिर्माणम्` K-Means + CSR inverted posting lists + configurable `probes` via `गुच्छखोजः`).
  - CLI commands: `vset <id> <v0,v1,...>`, `vknn <k> <metric> <q0,q1,...>`, `vbench`.
- **Apache AGE-Compatible Property Graph Engine (`src/graph_store.t1` — `आलेखकोषः`):**
  - Up to `512` labeled vertices & `2,048` directed labeled weighted edges persisted to `कोषआलेखः` with Castagnoli CRC-32C.
  - `O(V + E)` CSR outgoing adjacency index (`संलग्नतानिर्माणम्`), bounded multi-hop `MATCH` (`आलेखखोजः`), BFS `shortestPath` (`लघुपथः`), Dijkstra Binary Min-Heap weighted shortest path (`भारलघुपथः`), and fixed-point PageRank (`पृष्ठक्रमगणना`).
  - CLI commands: `gnode`, `gedge`, `gmatch`, `gpath`, `gbench`.
- **Native Hybrid GraphRAG (`graphrag`) & Live `psql 17.12` Integration (`src/pgwire.t1` → `137.2 KB`):**
  - Live official `psql 17.12` execution of `INSERT INTO vecs`, `ORDER BY emb <-> / <=> / <#> '[...]' LIMIT K`, `cypher('g', $$ CREATE / MATCH / shortestPath / weightedShortestPath $$)`, and `graphrag('[...]', k, hops)` streaming UTF-8 Devanagari/ASCII text from `पाठकोषः` — with bit-exact offline deterministic replay (`--events`).

### Measured Head-to-Head Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Vector Bench (`500×16d`: `50×` L2 + `50×` Cosine + Index Build + `50×` Indexed KNN):** KoshaDB **`23.0 ms`** total (**`18.0 ms`** compute, verified exact L2² sum `20,799,129`) vs. PostgreSQL `17.12` **`76.70 ms`** compute (C `cube` + SQL Cosine + GiST) → **`4.26×` faster compute**.
- **Graph Bench (`500V/2,000E`: CSR + `100×` 2-hop + `50×` BFS + `50×` Dijkstra + 10-iter PageRank):** KoshaDB **`28.0 ms`** total (**`23.0 ms`** compute, verified exact `1,691` nodes & `249` hops) vs. PostgreSQL `17.12` **`3,132.19 ms`** (`WITH RECURSIVE` 2-hop + BFS alone) → **`136×` faster compute**.
- **Relational Workloads (Zero Regression):** Workload A **`10.5 ms`** (`2.38×` faster), Workload B **`16.0 ms`** (`2.81×` faster), Workload C 4K **`28.0 ms`** (`1.79×` faster), Peak RSS **`4.03 MB`** vs. PG17 **`43.80 MB`** (`10.9×` less RAM).

---

## [v0.7.2] — 4,096-Row Buffer Pool (`8 × 512`), 8 KB UTF-8 `TEXT` Store & Live `JOIN`, `GROUP BY HAVING`, UTF-8 `TEXT` & ACID `BEGIN`/`COMMIT`/`ROLLBACK` over `psql 17.12`

**Release Highlights:** KoshaDB `v0.7.2` scales the storage engine **4×** (`4,096` MVCC tuples + `8 KB` UTF-8 `TEXT` pool) and adds multi-table `JOIN`, `GROUP BY HAVING`, UTF-8 Devanagari/ASCII `TEXT` queries & writes, and real ACID `BEGIN`/`COMMIT`/`ROLLBACK` transactions directly over official **`psql 17.12`** TCP.

### Added & Scaled
- **4× Scaled 4,096-Tuple Buffer Pool (`src/kosha.t1`, `src/btree.t1`) & 8 KB UTF-8 `TEXT` Store (`src/text_store.t1`):** Scaled from `8 × 128 = 1,024` to `8 × 512 = 4,096` MVCC tuples (`20.6 KB` CRC-32C pages) and `256` UTF-8 `TEXT` entries / `8,192` byte pool.
- **Rich Relational SQL & ACID Transactions over Live `psql 17.12` (`src/pgwire.t1` → `63.2 KB`):**
  - Multi-table Hash `JOIN` (`t JOIN depts d ON t.val2 = d.id`) loading `कोषविभागः` with CRC-32C.
  - `GROUP BY val2 [HAVING AVG(val1) >= N | SUM >= N]` emitting 4-column `(val2, count, sum, max)` rows.
  - Live UTF-8 Devanagari & ASCII `TEXT` reads (`SELECT id, val1, name FROM t` with real PostgreSQL `NULL` framing) and writes (`UPDATE t SET name = 'पाणिनिः' WHERE id = 101`).
  - Live ACID `BEGIN;` / `COMMIT;` / `ROLLBACK;` with `ReadyForQuery` `'T'`/`'I'` status transitions — verified across **18 live `psql 17.12` queries + cold SSD reload + bit-exact deterministic replay**.

### Measured Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Workload A (20 runs):** **`11.5 ms`** vs. PostgreSQL `17.12` **`25.5 ms`** (**`2.22×` faster**).
- **Workload B (`1,000` inserts + `10,000` PK lookups + `CHECKPOINT`):** **`16.0 ms`** vs. PostgreSQL `17.12` **`46.0 ms`** (**`2.88×` faster**).
- **Workload C (`4,000` inserts + `20,000` PK lookups + `CHECKPOINT`, sum `800,150,000`):** **`28.0 ms`** vs. PostgreSQL `17.12` **`50.0 ms`** (**`1.79×` faster**).
- **Active Memory Footprint (RSS):** **`3.91 MB`** (`1.61 MB` footprint) vs. PostgreSQL `17.12` **`43.83 MB`** (**`11.2×` less RAM**).

---

## [v0.7.1] — Binary Min-Heap Top-K (`Q4`), Variable-Length UTF-8 `TEXT` Column Store & Dynamic Runtime SQL + Live DML over Official `psql 17.12`

**Release Highlights:** KoshaDB `v0.7.1` directly closes the three gaps surfaced in our head-to-head complex query comparison against local PostgreSQL `17.12` — **100% pure Sassembly `v1.2.1` (`.t1`), zero Python, zero C, zero Rust**.

### Added & Optimized
- **Binary Min-Heap `O(N log K)` Top-K Sort (`src/complex_bench.t1` & `src/pgwire.t1`):** Replaced `O(N × K)` sorted-array insertion with a true Binary Min-Heap (`O(N log K)`). `Q4` (`ORDER BY val1 DESC LIMIT 20`, 50×) pure compute dropped from `~7.0 ms → ~3.0 ms` (matching PostgreSQL `17.12`'s `3.03 ms` binary heap) and `Q1–Q5` combined (`400` complex queries) dropped from `20.0 ms → 15.0 ms` (`8.0 ms` pure compute vs. PG17's `18.17 ms` = **`2.27×` faster**).
- **Variable-Length UTF-8 `TEXT` Column Store (`src/text_store.t1` — `पाठकोषः`):** Packed UTF-8 byte pool + key directory persisted to `कोषपाठः` with Castagnoli CRC-32C checksums (`tset <id> <text>` / `tget <id>` CLI commands), verified end-to-end across cold OS processes for Devanagari (`पाणिनिः अष्टाध्यायी`) and ASCII (`Aryabhata`) strings.
- **Dynamic Runtime SQL Parser & Live Durable MVCC DML over Official `psql 17.12` (`src/pgwire.t1` → `build/kosha_pg.elf`, `38.8 KB`):**
  - Case-insensitive runtime SQL scanner executing `SELECT *`, `WHERE id = N`, `WHERE id BETWEEN lo AND hi`, `WHERE val1 >= N` (and `>`), `SELECT COUNT(*), SUM(val1) [WHERE ...]`, and Binary Min-Heap `ORDER BY val1 DESC LIMIT K`.
  - Live `INSERT INTO t VALUES (id, val1, val2)`, `UPDATE t SET val1 = new WHERE id = id`, and `DELETE FROM t WHERE id = id` over live TCP, flushing Castagnoli CRC-32C SSD pages (`कोषपृष्ठम्0..7` + `कोषसूची`) readable immediately by cold `kosha_t1.elf` AND Pravaha's zero-copy bridge.
  - Certified in `make test` with **11 live official `psql 17.12` queries + cold SSD reload + bit-exact deterministic offline replay (`1,453,838` retired instructions)**.

### Measured Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Q1–Q5 Combined (`400` complex queries / run):** **`15.0 ms`** end-to-end (**`8.0 ms`** pure compute) vs. PostgreSQL `17.12` **`37.0 ms`** end-to-end (**`18.17 ms`** in-engine) → **`2.47×` faster end-to-end / `2.27×` faster pure compute**.
- **Q4 (`50×` Top-20 `ORDER BY val1 DESC LIMIT 20`):** **`~3.0 ms`** pure compute vs. PostgreSQL `17.12` **`3.03 ms`** (closed the `v0.7.0` lag!).
- **Q6 (200 MVCC `UPDATE` + 100 `DELETE` + `VACUUM` + `JOIN`):** **`8.0 ms`** vs. PostgreSQL `17.12` **`25.0 ms`** (**`3.13×` faster**).
- **Workload B (1,000 MVCC Inserts + Index Build + 10,000 PK Lookups + `CHECKPOINT`):** **`17.0 ms`** vs. PostgreSQL `17.12` **`49.0 ms`** (**`2.88×` faster**).
- **Peak Memory Footprint (RSS):** **`2.94 MB`** (`1.64 MB` footprint) vs. PostgreSQL `17.12` **`43.28 MB`** active cluster RSS (**`14.7×` less RAM**).

---

## [v0.7.0] — Official `psql 17.12` Wire Certification, Table-Driven CRC-32C, `O(N log N)` B+Tree, 1,024-Row Pool & Real PostgreSQL 17.12 Benchmarks

**Release Highlights:** KoshaDB v0.7.0 certifies **live official PostgreSQL `psql 17.12`** directly against our pure-Sassembly `pgwire` v3.0 TCP server, removes SQLite completely in favor of **head-to-head local PostgreSQL 17.12 benchmarks**, and cuts cold latency by **23%** (`13.0 ms → 10.0 ms`) while scaling 4× to 1,024 tuples.

### Added & Optimized
- **Official `psql 17.12` Certification:** Verified `psql -h 127.0.0.1 -p 15432 -U paramtatv -d kosha -c "SELECT * FROM t;" -c "SELECT 102;"` live against `build/kosha_pg.elf` + bit-exact offline deterministic replay (`572,653` retired instructions).
- **Branchless 16-Entry Nibble Table Castagnoli CRC-32C (`src/crc32c.t1`):** Replaces 8-iteration bit loop with 2 branchless table lookups/byte (**4× faster** checksums, bit-exact `0xE3069283` on `"123456789"`).
- **Active-Page Bitmap in `कोषसूची`:** Skips empty-page disk syscalls & buffer zeroing on cold reload (100% backward-compatible with Pravaha's zero-copy bridge).
- **`O(N log N)` Shell-Sort Primary & Secondary B+Tree (`src/btree.t1`):** Replaces `O(N²)` per-row insertion sort (**~50× faster** on 1,000-row index builds) + silent `O(log N)` lookup (`वृक्षमौनअन्वेषणम्`).
- **4× Scaled Buffer Pool (`8 pages × 128 slots = 1,024` tuples) & `bench-ops` Sustained Workload:** 1,000 MVCC inserts + B+Tree build + 10,000 `O(log N)` point lookups + 8-page Castagnoli CRC-32C SSD flush in a single native arm64 process.
- **Head-to-Head Local PostgreSQL `17.12` Benchmark (`tests/bench.sh`):** Spins up an ephemeral local PostgreSQL `17.12` cluster on the same host (zero SQLite).

### Measured Head-to-Head Benchmarks vs. Local PostgreSQL `17.12` (Apple M5 Max, Darwin `arm64`)
- **Workload A (20 runs — 2-Table MVCC + Rollback + `VACUUM` + Range + `JOIN` + `GROUP BY` + `ORDER BY`):** KoshaDB **`10.0 ms`** avg vs. PostgreSQL `17.12` **`26.5 ms`** avg (**`2.65×` faster**).
- **Workload B (10 runs — 1,000 MVCC Inserts + Index Build + 10,000 PK Lookups + `CHECKPOINT`):** KoshaDB **`17.0 ms`** avg vs. PostgreSQL `17.12` **`48.0 ms`** avg (**`2.82×` faster**).
- **Active Memory Footprint (RSS):** KoshaDB **`2.89 MB`** peak RSS (`1.64 MB` footprint) vs. PostgreSQL `17.12` **`42.80 MB`** active cluster RSS (**`14.8×` less RAM**).

---

## [v0.6.0] — Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20 Encryption), 3-Node Raft Failover, Replica WAL, PITR & `pg_stat`

**Release Highlights:** KoshaDB v0.6.0 completes the **Enterprise Security, High Availability & Observability (`उद्यम-सुरक्षा`)** milestone across 6 pure `.t1` engine modules (`src/security.t1`, `src/ha_raft.t1`, `src/locks.t1`, `src/btree.t1`, `src/crc32c.t1`, `src/kosha.t1`) plus the live binary `pgwire` v3.0 TCP server — **100% pure Sassembly `v1.2.1`, zero Python, zero C, zero Rust, zero OpenSSL**.

### Added
- **Role-Based Access Control (RBAC) & Row-Level Security (RLS) (`src/security.t1`):** Enforces `ADMIN(3)` / `WRITER(2)` / `READER(1)` privileges and per-department row isolation (`make cli ARGS="sec-test"`).
- **RFC 8439 ChaCha20 At-Rest Page Encryption (`src/security.t1`):** Pure-Sassembly 20-round ChaCha20 quarter-round stream cipher paired with Castagnoli CRC-32C (`0x82F63B78`) Encrypt-then-MAC verification.
- **3-Node Raft Consensus, Automatic Failover & Split-Brain Fencing (`src/ha_raft.t1`):** Elects a new Leader (`Term 1 → Term 2`) on primary crash with `2/3` quorum, fences stale Term 1 zombie leaders, and persists CRC-32C replica WAL checkpoints (`प्रतिकृतिलेखः`) to SSD (`make cli ARGS="ha-test"`).
- **Point-in-Time Recovery (`PITR` — `कालयात्रा`) & `pg_stat` Telemetry:** Historical snapshot queries (`make cli ARGS="pitr 2"`) and live `pg_stat` transaction/WAL/index counters (`make cli ARGS="pgstat"`).

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `3,176` lines (6 engine modules) + `576` lines `pgwire` server → `98.3 KB` ELF64 (`0.89 s` compile) → `2.0 MB` native Mach-O arm64.
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + SSD Checkpoint:** **`13.0 ms`** avg (`0.26 s` / 20 runs) vs. **`12.5 ms`** avg for local disk-backed `sqlite3` WAL.
- **Peak RSS:** **`2.73 MB`** (`1.64 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`17%`** less RAM).

---

## [v0.5.0] — Live PostgreSQL `pgwire` v3.0 TCP Server, Snapshot Isolation (`SI`), Row-Level Lock Manager & Wait-For-Graph Deadlock Detector

**Release Highlights:** KoshaDB v0.5.0 introduces a **live binary PostgreSQL `pgwire` v3.0 TCP server (`src/pgwire.t1`)** with deterministic offline session replay, plus **Snapshot Isolation (`SI`)** and a **Row-Level Lock Manager with Wait-For-Graph DFS Deadlock Detection (`src/locks.t1`)** — 100% pure **Sassembly `v1.2.1` (`.t1`)**, **zero Python, zero C, zero Rust**.

### Added
- **Live Binary PostgreSQL `pgwire` v3.0 TCP Server (`src/pgwire.t1` → `build/kosha_pg.elf`, `13.8 KB` ELF64):**
  - Handles `SSLRequest` (`'N'`), `StartupMessage` (`0x00030000`) → `AuthenticationOk ('R')`, `ParameterStatus ('S', server_version=16.0)`, `BackendKeyData ('K')`, `ReadyForQuery ('Z')`.
  - Executes Simple Queries (`'Q'`) against live Castagnoli CRC-32C SSD pages (`--files ./data`), streaming genuine `RowDescription ('T')`, `DataRow ('D')`, `CommandComplete ('C')`, and `ReadyForQuery ('Z')` frames, plus clean `Terminate ('X')`.
  - Bit-exact offline deterministic replay (`make serve-pg` → `make replay-pg`, verified identical retired instruction count and sent SHA-256).
- **Snapshot Isolation (`SI`) & First-Committer-Wins Conflict Detection (`src/locks.t1`):** Captures snapshot watermarks + active-tx bitmaps at `BEGIN`, verified via `make cli ARGS="iso-test"`.
- **Row-Level Lock Manager (`S`/`X`) & Wait-For-Graph DFS Deadlock Detector (`src/locks.t1`):** Detects lock cycles immediately, aborts the youngest victim in `O(1)`, and unblocks survivors (`make cli ARGS="deadlock-test"`).

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `2,606` lines (4 engine modules) + `576` lines `pgwire` server → `80.5 KB` engine ELF64 (`0.76 s` compile) → `1.7 MB` native Mach-O arm64 (`13.8 KB` `pgwire` ELF64).
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + SSD Checkpoint:** **`11.0 ms`** avg (`0.22 s` / 20 runs) vs. **`11.5 ms`** avg for local disk-backed `sqlite3` WAL.
- **Peak RSS:** **`2.67 MB`** (`1.63 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`19%`** less RAM).

---

## [v0.4.0] — 8-Page Buffer Pool, Persistent B+Tree Range Scans, Secondary Index, Hash `JOIN`, `GROUP BY`, `ORDER BY` & Native SQL Batch Runner

**Release Highlights:** KoshaDB v0.4.0 expands into a **3-module relational query & crash-recoverable storage engine** (`src/crc32c.t1`, `src/btree.t1`, `src/kosha.t1`) built 100% in **Sassembly `v1.2.1` (`.t1`)** and compiled natively to Apple Silicon `Mach-O arm64` (**zero Python, zero C, zero Rust, zero emulator**).

### Added
- **8-Page Slotted Buffer Pool (`पृष्ठसञ्चयः` — 256 MVCC tuples):** Scaled from 4 pages (64 tuples) to 8 separate CRC-32C protected SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्७`) with Free Space Map and Clock-Sweep selective checkpoints.
- **Persistent On-Disk B+Tree (`कोषवृक्षः`) & `O(log N + K)` Range Scans (`src/btree.t1`):** Lower-bound binary search + leaf scan via `make cli ARGS="range <lo> <hi>"`.
- **Secondary Index on `dept_id` (`द्वितीयसूची`):** `O(log N + K)` foreign-key lookups via `make cli ARGS="dept <dept_id>"`.
- **Second Relational Table (`विभागः` / Departments in `कोषविभागः`) + Open-Addressed Hash `JOIN` (`संयोगः`):** Joins employees against department budgets (`make cli ARGS="join"`).
- **`GROUP BY` (`समूहविभाजनम्`) & `ORDER BY DESC LIMIT` (`क्रमितअन्वेषणम्`):** Computes per-department `COUNT`, `SUM`, `AVG`, `MAX` (`groupby`) and top-K sorted scans (`order <limit>`).
- **Native `.t1` SQL Batch Script Engine (`exec`):** Reads and atomically executes multi-statement query scripts (`I`, `U`, `D`, `R`, `J`, `G`, `O`) from `YANTRA_FILES/पृच्छा`.

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `2,078` lines (3 `.t1` modules) → `65.3 KB` Stage 1 ELF64 (`0.62 s` compile) → `1.3 MB` native Mach-O arm64.
- **Cold OS Process + Full 2-Table MVCC + JOIN + GROUP BY + ORDER BY + SSD Checkpoint:** **`11.0 ms`** avg (`0.22 s` / 20 runs) vs. **`12.5 ms`** avg for local disk-backed `sqlite3` in WAL mode (**`1.14×`** faster).
- **Peak RSS:** **`2.58 MB`** (`1.63 MB` footprint) vs. **`3.28 MB`** (`1.94 MB` footprint) for `sqlite3` WAL (**`21%`** less RAM).

---

## [v0.3.0] — Multi-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES Recovery, B-Tree & Native CLI

**Release Highlights:** KoshaDB v0.3 upgrades from single-file persistence into a multi-module, crash-recoverable relational storage engine written 100% in **Sassembly `v1.2.1` (`.t1`)** and compiled natively to Apple Silicon `Mach-O arm64` (**zero Python, zero C, zero Rust runtime, zero emulator**).

### Added
- **Multi-Page Slotted Buffer Pool (`पृष्ठसञ्चयः`) & Free Space Map (`पृष्ठमानचित्रम्`):** Distributes MVCC tuples across 4 separate capability-granted SSD page files (`कोषपृष्ठम्०`..`कोषपृष्ठम्३`) with dirty-page tracking and Clock-Sweep selective flushes (`insert` flushes only `1` dirty page).
- **PostgreSQL Castagnoli CRC-32C (`0x82F63B78`) Module (`src/crc32c.t1`):** Bit-exact CRC-32C integrity verification on every heap page, database catalog (`कोषसूची`), and 56-byte append-only WAL record (`कोषअग्रलेखः`).
- **3-Pass ARIES Crash Recovery (`पुनर्प्राप्तिः`):**
  - *Pass 1 (Analysis + Torn-Tail Guard):* Recomputes CRC-32C on every WAL record and safely halts/discards truncated or corrupted tail bytes.
  - *Pass 2 (Redo):* Replays committed mutations (`LSN > ckpt_lsn`) into buffer pool pages.
  - *Pass 3 (Undo):* Rolls back uncommitted in-flight transactions in `O(1)` via `pg_xact` CLOG.
  - Verified end-to-end with fault injection (`make cli ARGS="crash-sim"` → `make cli ARGS="recover"`).
- **Sorted Primary-Key B-Tree Index (`वृक्षसूची`):** `O(log N)` binary search point lookup (`find <id>`) reporting exact page, value, and probe count.
- **Native CLI (`SASARGV`):** Execute `insert`, `update`, `delete`, `select`, `find`, `vacuum`, `checkpoint`, `crash-sim`, `recover`, and `status` directly via `make cli ARGS="..."`.

### Measured Benchmarks (Apple M5 Max, Darwin `arm64`, Real SSD Writes)
- **Source / Binary:** `1,279` lines (`src/crc32c.t1` + `src/kosha.t1`) → `38.2 KB` Stage 1 ELF64 (`0.40 s` compile) → `808 KB` native Mach-O arm64.
- **Cold OS Process + 4-Tx + 4-Page CRC-32C Checkpoint:** **`10.0 ms`** avg (`0.20 s` / 20 runs, direct `image.native`) vs. **`12.0 ms`** avg for local disk-backed `sqlite3` in WAL mode (**`1.2×`** faster).
- **Peak RSS:** **`2.45 MB`** (`1.64 MB` footprint) vs. **`3.17 MB`** (`1.83 MB` footprint) for `sqlite3` WAL (**`23%`** less RAM).

### Known Scope Limits (Tracked for v0.4+)
- Fixed 4-page × 16-slot capacity and capability-granted file I/O (not yet unbounded 8 KB disk pages with raw `fdatasync`, multi-user concurrency locks, SQL `JOIN`s, or a `pgwire` TCP server).

---

## [v0.2.0] — Native Sassembly `v1.2.1` (`.t1`) & Cross-Process SSD Persistence
- Ported core MVCC engine (`xmin`/`xmax`, `pg_xact` `O(1)` rollback, WAL LSN, `VACUUM`, `SELECT WHERE`, `COUNT`/`SUM`) to high-level Sassembly `v1.2.1` (`src/kosha.t1`) running natively on Apple Silicon `arm64` via `sassembly-build` + `sassembly-run`.
- Added capability-granted single-file SSD persistence (`YANTRA_FILES` → `कोषदत्तम्`, verified across cold OS restarts).

## [v0.1.0] — Pure Sassembly T0 (`RV64I`) MVCC Engine & UTF-8 SSQL Parser
- Initial 100% pure Sassembly (`src/*.sas`, `18.4 KB` ELF64) embedded MVCC database with native UTF-8 Sanskrit SQL (`SSQL`) parser, `pg_xact` `O(1)` rollback, WAL, and `VACUUM` (zero Python).
