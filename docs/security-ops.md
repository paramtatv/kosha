<img src="../assets/readme/banner-security.png" alt="Security Ops" width="100%">

# Security Ops

KoshaDB's security is part of the engine and written in Sassembly, with no OpenSSL. This page covers logins, keys, transport, data at rest, access rules and audit. Exact options are in `scripts/kosha-serve --help` and the [full reference](reference.md).

## Contents
1. [The building blocks](#1-the-building-blocks)
2. [Password logins with SCRAM-SHA-256](#2-password-logins-with-scram-sha-256)
3. [Passwordless keys](#3-passwordless-keys)
4. [TLS 1.3](#4-tls-13)
5. [Encryption at rest](#5-encryption-at-rest)
6. [Who can do what](#6-who-can-do-what)
7. [Audit and rollback detection](#7-audit-and-rollback-detection)
8. [Start policies](#8-start-policies)

## 1. The building blocks

| Primitive | Standard | Source |
|---|---|---|
| SHA-256, HMAC-SHA256, PBKDF2-HMAC-SHA256, constant-time compare, Base64, `.pem` armour | FIPS 180-4, RFC 2104, RFC 2898, RFC 4648 | `src/crypto.t1` |
| Ed25519 signatures, with its own SHA-512 | RFC 8032 | `src/ed25519.t1` |
| TLS 1.3 server | RFC 8446 | `src/tls13.t1` |
| ChaCha20 page encryption | RFC 8439 | `src/security.t1` |
| Roles and logins | RFC 7677 (SCRAM-SHA-256) | `src/auth_catalog.t1` |

## 2. Password logins with SCRAM-SHA-256

```bash
make cli ARGS="auth-init paramtatv '<password>'"     # once: the first role with a password
```

- Mutual proof: the server checks the client's proof and the client checks the server's signature, with the real `psql 17.12`.
- Only salted `StoredKey`/`ServerKey` verifiers are kept, never a password, with 4096-iteration PBKDF2 and install-specific salts.
- Each login gets a fresh server nonce, so a recorded login cannot be replayed.
- Five failed logins lock a role; the lock expires after 900 s when the launcher provides a clock, otherwise it stays until `ALTER ROLE … UNLOCK` or `auth-unlock <user>`. The last admin is never locked.
- Until `auth-init` or `CREATE ROLE`, loopback `127.0.0.1` stays in `trust` mode.

## 3. Passwordless keys

```bash
make cli ARGS="keygen-ed bot - 2 1"                        # Ed25519 key pair for role "bot"
scripts/kosha-psql --key bot.pem -U bot -h 127.0.0.1 -p 5432 -d kosha
```

`keygen-ed` makes an Ed25519 key pair and the server stores only the public key, so a copy of the role catalog cannot be used to log in. Tokens are single-use and signed, with versioned key rotation and revocation; `PEM-KEY` roles refuse static passwords. `keygen` makes a shared HMAC-SHA256 key instead. Secrets passed to `keygen` or `tde-init` must be at least 32 octets.

## 4. TLS 1.3

```bash
scripts/kosha-front --make-cert ~/kosha-keys/tls --cert-type ecdsa
scripts/kosha-serve --port 5432 --tls-cert ~/kosha-keys/tls/kosha-front.crt --tls-key ~/kosha-keys/tls/kosha-front.key
psql "host=localhost port=5432 user=paramtatv dbname=kosha sslmode=verify-full sslrootcert=$HOME/kosha-keys/tls/kosha-front.crt channel_binding=require"
```

- Cipher suites: TLS_CHACHA20_POLY1305_SHA256, TLS_AES_128_GCM_SHA256 and, since v0.9.10, TLS_AES_256_GCM_SHA384.
- Server certificates: Ed25519 or ECDSA P-256.
- Client certificates with `--tls-client-ca`, optional revocation list `--tls-client-crl` and `--tls-require-client-cert`; up to two intermediate CAs, key-usage checks and, since v0.9.10, RFC 5280 name constraints.
- `channel_binding=require` works with SCRAM-SHA-256-PLUS.

## 5. Encryption at rest

Pages are encrypted with ChaCha20 under a master key. Keep the key outside the data directory:

```bash
scripts/kosha-serve --port 5432 --key-file ~/kosha-keys/master.pem --anchor ~/kosha-keys/audit.anchor --strict --loop
scripts/kosha-serve --key-file ~/kosha-keys/master.pem --rekey ~/kosha-keys/new.pem    # rotate the key (offline)
make cli ARGS="tde-decrypt"                                                             # back to plain files (offline)
```

With `--key-file`, the key is handed to the machine through its input window and is never written into the data directory. Since v0.9.10 each keyed write is encrypted once, at about 1.71× the instructions of a plain write.

## 6. Who can do what

| Layer | How |
|---|---|
| Network | Ordered IPv4 CIDR ring-fence rules, like `pg_hba`: `CREATE RINGFENCE RULE 10 alice 10.0.0.0/8 SCRAM;` |
| Proxies | Addresses signed by a trusted proxy with a single-use sequence number (`auth-proxy-init`, `auth-proxy-sign`); a client cannot name its own address |
| Statements | Live per-query RBAC; a refused statement gets `42501` |
| Rows | Tenant row-level security by department (`DEPT n`) across `SELECT`, `INSERT` and `UPDATE`; `ALTER TABLE <name> DEPT <n>`; vectors, graph vertices and edges are filtered per tenant too |

Since v0.9.10, `CREATE`/`ALTER`/`DROP ROLE` and `CREATE RINGFENCE RULE` follow the transaction they are in.

## 7. Audit and rollback detection

- Every security-relevant action is written to a keyed, hash-chained `pg_audit_log`.
- `kosha audit-head` prints the write number to record; keep the record outside the data directory.
- `audit-verify <entries> <hex>` checks the log against a recorded head, detecting a rewrite or rollback even by someone who holds the key. `audit-reseal` is also available; see the [full reference](reference.md).
- `kosha-serve --anchor FILE` records the head after each session. A directory put back from an older copy stops the launcher at start with an alert (exit status 3 unless `--force`). `--anchor-cmd` can send each head to another machine, and `--anchor-check-cmd` reads it back from there.

## 8. Start policies

- `--strict` records that the server must refuse logins without a host clock and refuse password logins of roles below 4096 iterations. The server enforces it however it is started.
- `--weak-change` lets a role with a weak verifier log in only to set a new password.

Security behaviour is covered by the test groups in `tests/` (`make test`), including SCRAM, `.pem` and Ed25519 logins, ring-fence rules, RLS, audit and TLS.

---
[Guides](README.md) · [README](../README.md) · [Full reference](reference.md)
