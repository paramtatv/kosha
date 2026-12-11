<p align="center">
  <img src="assets/readme/hero.png" alt="कोषDB (KoshaDB): one engine for SQL, vectors, a property graph and GraphRAG, written in Sanskrit Sassembly" width="100%">
</p>

<p align="center">
  <b>KoshaDB v0.9.13</b> · MIT licence · written in <a href="https://github.com/paramtatv/sassembly">Sassembly v1.2.1</a> ·
  <a href="docs/README.md">Docs</a> · <a href="BENCHMARKS.md">Benchmarks</a> · <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://youtu.be/Y5tyoY4Mj2U">Demo video</a> · <a href="https://discord.gg/XvYvXR8HAh">Study group</a>
</p>

---

**कोषDB (KoshaDB)** is a multi-model database written entirely in **Sassembly**, a systems language with Sanskrit keywords. It keeps **relational tables**, **pgvector-style vectors**, an **Apache AGE-style property graph** and **UTF-8 text** in one engine, commits all of them through **one journal**, and speaks the **PostgreSQL wire protocol**, so `psql` and Postgres drivers connect as they are.

<p align="center"><img src="assets/readme/features.png" alt="Why KoshaDB: one commit for every store, speaks PostgreSQL, GraphRAG in one call, refuse don't guess, security built in, replay any session" width="100%"></p>

## Quickstart

You need the [Sassembly v1.2.1 native package](https://github.com/paramtatv/sassembly#install) for your platform. Nothing else is needed to build: the build step (`tools/build/shake`) is itself a Sassembly program. The optional front end `scripts/kosha-front` and the test suite use `python3`.

```bash
make build                                   # compile the CLI and the pgwire server
make run                                     # create a CRC-32C database in ./data
make serve-pg PGPORT=5432                    # terminal 1: start the server
psql "host=127.0.0.1 port=5432 user=paramtatv dbname=kosha sslmode=disable"   # terminal 2
```

`make serve-pg` serves one session. For a server that keeps accepting sessions, use `scripts/kosha-serve --port 5432 --loop`; see `scripts/kosha-serve --help` and the [DB Ops guide](docs/db-ops.md).

Then, in `psql`:

```sql
CREATE TABLE accounts (id BIGINT PRIMARY KEY, owner TEXT, meta JSONB);
INSERT INTO accounts VALUES (1, 'पाणिनिः', '{"role":"architect"}');
SELECT id, meta->>'role' FROM accounts;

INSERT INTO vecs VALUES (101, '[10, 20, 30, 40]');
SELECT id, dist FROM vecs ORDER BY emb <=> '[11, 20, 30, 39]' LIMIT 3;

SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);
SELECT * FROM graphrag('[10, 20, 30, 40]', 1, 2);
```

## GraphRAG in one query

<p align="center"><img src="assets/readme/graphrag.png" alt="Hybrid GraphRAG: question, vector seed, two-hop graph walk, context for the LLM" width="100%"></p>

`graphrag(q, k, hops)` finds the nearest vector by cosine distance, walks the graph from it over a native CSR index, and returns the text of every vertex it reaches. Vectors, graph and text are read inside one engine, so there is no glue code and no second database to keep in sync. More in [AI apps and agents](docs/ai-and-agents.md).

## Measured, not claimed

<p align="center"><img src="assets/readme/benchmarks.png" alt="KoshaDB v0.9.10 against PostgreSQL 17.12: 136x graph compute, 3.20x vector compute, 3.22x mixed OLTP+OLAP, 2.39x OLTP, 2.28x analytical SQL, 11.6x less RAM" width="100%"></p>

All figures: KoshaDB v0.9.10 against PostgreSQL 17.12 on the same host (Apple M5 Max), median of 3 runs, identical results on both sides. Reproduce with `make test`, `make postgresbench`, `make bench`, `make bench-complex` and `make bench-vec-graph`. Methods, the full tables and where PostgreSQL leads (live TCP throughput, large datasets) are in [BENCHMARKS.md](BENCHMARKS.md).

## Architecture

<p align="center"><img src="assets/readme/architecture.png" alt="Architecture: clients, pgwire v3 server with SCRAM and TLS 1.3, engine core with MVCC and ARIES, tables, vectors, graph and text stores, one commit journal with CRC-32C" width="100%"></p>

The whole engine is **45,359 lines** of Sassembly: 16 engine modules, a TLS 1.3 module, a dynamic-table SQL module and the `pgwire` v3 server. The CLI image is **547 KB**; peak memory in the benchmarks is **5.31–5.62 MB**.

## Guides

| Guide | What it covers |
|---|---|
| [AI apps and agents](docs/ai-and-agents.md) | Vectors, Cypher graphs, GraphRAG, agent memory, consistent state and replayable runs |
| [Security Ops](docs/security-ops.md) | SCRAM-SHA-256, Ed25519 keys, TLS 1.3, ChaCha20 at rest, key rotation, roles, ring-fence rules, tenant RLS, hash-chained audit |
| [DB Ops](docs/db-ops.md) | Running the server, sessions and the front end, MVCC and locks, error codes, checks, tests and benchmarks |
| [Disaster recovery](docs/disaster-recovery.md) | The commit journal, CRC-32C, crash sweeps, damaged-page refusal, rollback anchors, replay, Raft failover and PITR |
| [FastMemory graphs](docs/fastmemory.md) | Load FastMemory topology graphs and query them with SQL and Cypher, with three measured examples |
| [Full reference](docs/reference.md) | The complete technical reference: every feature, release notes summary, mapping to Postgres, pgvector and AGE |

## The Sanskrit stack

KoshaDB is part of an ecosystem written in Sassembly:

- **[Sassembly](https://github.com/paramtatv/sassembly)**: the language and its self-hosting compiler (Stage 2 == Stage 1, byte for byte), with a [browser playground](https://paramtatv.github.io/sassembly/playground.html).
- **[Pravaha](https://github.com/paramtatv/pravah)**: an HTTP/1.1 server and application framework, with a zero-copy bridge to KoshaDB.
- **KoshaDB**: this repository.

Questions, ideas and builds are welcome in the [study group](https://discord.gg/XvYvXR8HAh).

## Licence

MIT. See [LICENSE](LICENSE).
