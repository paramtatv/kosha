<img src="../assets/readme/banner-dr.png" alt="Disaster recovery" width="100%">

# Disaster recovery

What happens to your data when the process dies, the disk lies, or someone puts back an old copy, and how KoshaDB proves it.

## Contents
1. [One commit journal](#1-one-commit-journal)
2. [Checksums on every page](#2-checksums-on-every-page)
3. [Crash recovery and crash sweeps](#3-crash-recovery-and-crash-sweeps)
4. [Rollback detection](#4-rollback-detection)
5. [Replay any session](#5-replay-any-session)
6. [High availability: Raft, replicas and PITR](#6-high-availability-raft-replicas-and-pitr)
7. [A recovery checklist](#7-a-recovery-checklist)

## 1. One commit journal

A checkpoint or `COMMIT` that changes several files first writes all their new images into one journal file, `कोषदैनिकी`, in one write. Then it writes the files, then empties the journal. On start, a complete journal is applied and a damaged one is dropped.

- **Since v0.9.8** the journal covers row and overflow pages, the manifest, index and department files, and the text, vector, graph and dynamic-table stores.
- **Since v0.9.9** every commit goes through it, including one-file commits and the role catalog, ring-fence rules and audit log.
- With a master key the journal holds the encrypted images; since v0.9.10 each image is encrypted once.

The result: after a crash, every store is either at the state before the commit or the state after it.

## 2. Checksums on every page

Every page, the catalog, the indexes, the text store and the journal carry a Castagnoli CRC-32C, computed from a 256-entry table (`src/crc32c.t1`). KoshaDB refuses damaged data instead of guessing:

| Damage | What KoshaDB does |
|---|---|
| A row page whose format word or CRC-32C fails | stops with `FATAL XX001` (since v0.9.9) and sends no rows or tag first (since v0.9.10) |
| A missing page file, or one shorter than 40 octets, that the manifest says holds rows | refused; the directory is left unchanged (v0.9.10) |
| A short, unknown or mismatching manifest | the session ends with `FATAL XX001` (v0.9.8) |
| A damaged journal | dropped at start |

Before v0.9.9, one flipped bit could make a page read as empty, and the next `INSERT` could overwrite its committed rows; that path is now closed.

## 3. Crash recovery and crash sweeps

Recovery is 3-pass ARIES (analysis, redo, undo), in `src/kosha.t1`. It is tested by stopping the process deliberately:

- **Test 40** (`tests/groups/crash.sh`) ends the process inside a checkpoint, a transaction-id freeze, an encrypted checkpoint and a server `COMMIT`; the files always start as the state before or after.
- **Test 46** (`tests/groups/crash2.sh`) stops the CLI and the server after each file write and requires every store to be on one side. It also damages the journal in 35 ways and expects each damaged journal to be dropped.
- **v0.9.8 sweeps:** 2,969 runs over all 11 CLI scenarios and 7,290 runs with the key outside the directory, 0 failures.
- **v0.9.10 keyed sweeps:** 174–178 runs each for insert, update, delete and update-encrypted; a 342-write freeze with 6,996 runs; 340 torn-write transfer sessions; 0 failures.

## 4. Rollback detection

An attacker, or a careless restore, can put back an older copy of the data directory. KoshaDB catches it:

```bash
scripts/kosha-serve --port 5432 --key-file ~/kosha-keys/master.pem --anchor ~/kosha-keys/audit.anchor --strict --loop
```

- `--anchor FILE` records the audit head and write number outside the data directory after each session.
- At start, a directory older than the last anchor stops the launcher with an alert (exit status 3 unless `--force`).
- `--anchor-cmd` can send each head to another machine, and `--anchor-check-cmd` reads it back from there, so the record survives losing this machine.
- `audit-verify <entries> <hex>` checks the hash-chained audit log against a recorded head.

## 5. Replay any session

```bash
make serve-pg PGPORT=5432      # records every octet the client sends to data/pg.log
make replay-pg                 # replays it offline
```

Replay is bit-exact: the same retired instruction count and the same SHA-256 of everything sent. Use it to reproduce an incident exactly, to check a fix, or to show what a session did. The test suite replays the SQL, vector+graph, typed, extended-protocol and security sessions.

## 6. High availability: Raft, replicas and PITR

`src/ha_raft.t1` (since v0.6) implements a 3-node Raft cluster state with leader election and majority writes, split-brain fencing, streaming WAL replication to replicas, automatic failover and point-in-time recovery (PITR). See the [full reference](reference.md) for its interface.

## 7. A recovery checklist

1. **Keep keys and anchors outside the data directory:** `--key-file` and `--anchor` on separate storage, ideally with `--anchor-cmd` to another machine.
2. **On `FATAL XX001`:** stop serving from that directory. Restore the latest good copy; the anchor check confirms it is not older than the last session.
3. **For dynamic tables:** `make cli ARGS="tables-check"`, then `tables-repair` if needed.
4. **To understand what happened:** replay the recorded session with `make replay-pg`, and check the audit log with `audit-verify`.
5. **Rotate keys after an incident:** `scripts/kosha-serve --key-file … --rekey …` ([Security Ops](security-ops.md#5-encryption-at-rest)).

---
[Guides](README.md) · [README](../README.md) · [Full reference](reference.md)
