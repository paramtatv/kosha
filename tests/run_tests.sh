#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export YANTRA_STEPS=10000000

PG_BIN=""
if [ -x /opt/homebrew/opt/postgresql@17/bin/psql ]; then
    PG_BIN="/opt/homebrew/opt/postgresql@17/bin"
elif command -v psql >/dev/null 2>&1; then
    PG_BIN="$(dirname "$(command -v psql)")"
fi

# 1. Verify ELF64 headers
for elf in build/kosha_t1.elf build/kosha_pg.elf; do
    MAGIC=$(xxd -p -l 4 "$elf")
    if [ "$MAGIC" != "7f454c46" ]; then
        echo "FAIL: $elf is not ELF64 ($MAGIC)"
        exit 1
    fi
done
echo "✓ Native Stage 1 ELF64 headers verified (kosha_t1.elf & kosha_pg.elf)"

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v07_test.XXXXXX")
# v0.9.8: on any exit, stop what this run started (front ends and server processes name a path under the
# unique TEST_DIR on their command line), so a failing group leaves no listener behind
trap 'pkill -f "$TEST_DIR" 2>/dev/null || true; rm -rf "$TEST_DIR"' EXIT

# 2. Run 1: Fresh 8-page MVCC + Shell-Sort B+Tree + Hash JOIN + GROUP BY + Table-Driven CRC-32C flush
OUT1=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT1" | grep -q "पङ्क्तिगणः 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "संयोगमेलनम् 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "समूहः 1 | गणः 2 | योगफलम् 51500 | औसतम् 25750 | अधिकतमम् 26500"
echo "✓ Run 1 (native arm64): 8-page MVCC, O(N log N) B+Tree, Hash JOIN, GROUP BY & Table-Driven CRC-32C flush verified"

# 3. Snapshot Isolation (SI) + First-Committer-Wins Conflict Detection
OUT_SI=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf iso-test 2>&1)
echo "$OUT_SI" | grep -q "स्नैपशॉटपरीक्षा | पुराणम् 1 | नवम् 0 | द्वन्द्वः 1"
echo "✓ Snapshot Isolation (SI) & First-Committer-Wins write-write conflict verified"

# 4. Row-Level Lock Manager + Wait-For-Graph DFS Deadlock Detection
OUT_DL=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf deadlock-test 2>&1)
echo "$OUT_DL" | grep -q "मृत्युपाशपरीक्षा | प्रतीक्षा 1 | चक्रम् 2 | मोचितम् 1 | सफलम् 0"
echo "✓ Row-Level Lock Manager & Wait-For-Graph DFS Deadlock Detector verified"

# 5. Live PostgreSQL pgwire v3.0 Dynamic SQL & Live DML Server verified with REAL official `psql` client
PG_INIT="$TEST_DIR/pg_init"
PG_LIVE="$TEST_DIR/pg_live"
mkdir -p "$PG_INIT" "$PG_LIVE"
cp "$TEST_DIR"/कोष* "$PG_INIT"/
cp "$TEST_DIR"/कोष* "$PG_LIVE"/
PG_LOG="$TEST_DIR/pg.log"
PG_OUT="$TEST_DIR/pg.out"
PG_ERR="$TEST_DIR/pg.err"

: > "$PG_ERR"
YANTRA_STEPS=60000000 yantra-run --files "$PG_LIVE" --record-events "$PG_LOG" --listen 127.0.0.1:15432 build/kosha_pg.elf > "$PG_OUT" 2> "$PG_ERR" &
PG_PID=$!
for _ in $(seq 1 80); do
    if grep -q "socket: listening" "$PG_ERR" 2>/dev/null; then break; fi
    sleep 0.05
done

if [ -n "$PG_BIN" ]; then
    PSQL_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=15432 user=paramtatv dbname=kosha sslmode=disable" \
        -c "SELECT * FROM t;" \
        -c "SELECT * FROM t WHERE id = 102;" \
        -c "SELECT * FROM t WHERE id BETWEEN 101 AND 102;" \
        -c "SELECT * FROM t WHERE val1 >= 25000;" \
        -c "SELECT t.id, t.val1, d.id, d.budget FROM t JOIN depts d ON t.val2 = d.id;" \
        -c "SELECT val2, COUNT(*), SUM(val1), MAX(val1) FROM t GROUP BY val2 HAVING AVG(val1) >= 25000;" \
        -c "UPDATE t SET name = 'पाणिनिः' WHERE id = 101;" \
        -c "SELECT id, val1, name FROM t;" \
        -c "BEGIN;" \
        -c "INSERT INTO t VALUES (888, 99999, 1);" \
        -c "ROLLBACK;" \
        -c "SELECT COUNT(*), SUM(val1) FROM t;" \
        -c "BEGIN;" \
        -c "INSERT INTO t VALUES (109, 45000, 3);" \
        -c "UPDATE t SET val1 = 28000 WHERE id = 101;" \
        -c "DELETE FROM t WHERE id = 103;" \
        -c "COMMIT;" \
        -c "SELECT * FROM t ORDER BY val1 DESC LIMIT 3;")
    wait "$PG_PID"
    echo "$PSQL_OUT" | grep -q "100000"
    echo "$PSQL_OUT" | grep -q "51500"
    echo "$PSQL_OUT" | grep -q "पाणिनिः"
    echo "$PSQL_OUT" | grep -q "ROLLBACK"
    echo "$PSQL_OUT" | grep -q "75500"
    echo "$PSQL_OUT" | grep -q "COMMIT"
    echo "$PSQL_OUT" | grep -q "45000"
    grep -q "पोजालम् पृच्छाः 18 | पङ्क्तयः 3" "$PG_OUT"
    # Cold OS reload via kosha_t1.elf verifying psql ACID COMMIT + UTF-8 TEXT persisted durably!
    COLD_AFTER=$(YANTRA_FILES="$PG_LIVE" sassembly-run build/kosha_t1.elf select 0 2>&1)
    echo "$COLD_AFTER" | grep -q "पङ्क्तिगणः 3 | योगफलम् 99500"
    COLD_TXT=$(YANTRA_FILES="$PG_LIVE" sassembly-run build/kosha_t1.elf tget 101 2>&1)
    echo "$COLD_TXT" | grep -q "पाठदर्शनम् | 101 | पाणिनिः"
    echo "✓ REAL official PostgreSQL psql 17.12 certified (18 queries: JOIN, GROUP BY HAVING, UTF-8 TEXT, ACID BEGIN/ROLLBACK/COMMIT!)"
else
    PG_RESP="$TEST_DIR/pg.resp"
    {
        printf '\x00\x00\x00\x08\x04\xd2\x16\x2f'
        printf '\x00\x00\x00\x18\x00\x03\x00\x00user\x00paramtatv\x00\x00'
        printf 'Q\x00\x00\x00\x12SELECT * FROM\x00'
        printf 'Q\x00\x00\x00\x0fSELECT 102\x00'
        printf 'X\x00\x00\x00\x04'
    } | nc 127.0.0.1 15432 > "$PG_RESP"
    wait "$PG_PID"
    grep -a -q "26500" "$PG_RESP"
    grep -a -q "SELECT 3" "$PG_RESP"
    echo "✓ Live PostgreSQL pgwire v3.0 TCP server verified"
fi

# 6. Bit-Exact Deterministic Offline Replay of the Live psql Dynamic-SQL + DML Session
PG_REPLAY="$TEST_DIR/pg_replay"
mkdir -p "$PG_REPLAY"
cp "$PG_INIT"/कोष* "$PG_REPLAY"/
LIVE_STEPS=$(grep "^steps:" "$PG_ERR")
LIVE_SOCK=$(grep "^socket: .*sent sha256" "$PG_ERR")
REPLAY_OUT=$(YANTRA_STEPS=60000000 yantra-run --files "$PG_REPLAY" --events "$PG_LOG" build/kosha_pg.elf 2>&1)
echo "$REPLAY_OUT" | grep -qF "$LIVE_STEPS"
echo "$REPLAY_OUT" | grep -qF "$LIVE_SOCK"
echo "✓ Deterministic offline replay of live psql dynamic-SQL + DML session verified (identical steps & SHA-256)"

# 7. Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20 At-Rest Page Encryption + CRC-32C)
OUT_SEC=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf sec-test 2>&1)
echo "$OUT_SEC" | grep -q "सुरक्षापरीक्षा | भूमिकाः 10101 | पङ्क्तिसुरक्षा 101 | गुप्तपृष्ठम् 1/1"
echo "✓ Enterprise Security verified (RBAC, RLS & RFC 8439 ChaCha20 page encryption)"

# 8. HA Raft Failover, Split-Brain Fencing, Replica WAL, PITR & pg_stat
OUT_HA=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf ha-test 2>&1)
echo "$OUT_HA" | grep -q "स्थायित्वपरीक्षा | सत्रम् 2 | नेता 1 | बाधितम् 0 | स्थिरीकृतम् 21 | प्रतिकृतिः 40"
[ -s "$TEST_DIR/प्रतिकृतिलेखः" ]
YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
OUT_PITR=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf pitr 2 2>&1)
echo "$OUT_PITR" | grep -q "कालयात्रा | लक्ष्यम् 2 | पङ्क्तिगणः 3 | योगफलम् 75500"
OUT_STAT=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf pgstat 2>&1)
echo "$OUT_STAT" | grep -q "कोषस्थितिदर्शनम् | स्थिरीकृतानि 4 | प्रत्यावर्तितानि 1"
echo "✓ HA Raft Failover, Split-Brain Fencing, Replica WAL, PITR & pg_stat verified"

# 9. Fault-injection ARIES Crash Recovery
YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf crash-sim >/dev/null 2>&1
OUT_REC=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf recover 2>&1)
echo "$OUT_REC" | grep -q "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 | दोषखण्डाः 1"
echo "✓ Fault-injection ARIES 3-pass recovery verified"

# 10. 1,000-Row Sustained Throughput Engine Verification (bench-ops)
BENCH_TEST="$TEST_DIR/bench1k"
mkdir -p "$BENCH_TEST"
OUT_B=$(YANTRA_STEPS=100000000 YANTRA_FILES="$BENCH_TEST" sassembly-run build/kosha_t1.elf bench-ops 2>&1)
echo "$OUT_B" | grep -q "वेगपरीक्षा | निवेशाः 1000 | अन्वेषणानि 10000 | योगफलम् 175075000 | लिखितपृष्ठानि 64"
echo "✓ Sustained 1,000-row MVCC + 10,000 B+Tree lookup + 64-page CRC-32C flush verified"

# 11. Variable-Length UTF-8 TEXT Column Store (`कोषपाठः` + Castagnoli CRC-32C)
TEXT_TEST="$TEST_DIR/textstore"
mkdir -p "$TEXT_TEST"
YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tset 101 "पाणिनि" >/dev/null 2>&1
YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tset 102 "Aryabhata" >/dev/null 2>&1
OUT_T1=$(YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tget 101 2>&1)
OUT_T2=$(YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tget 102 2>&1)
echo "$OUT_T1" | grep -q "पाठदर्शनम् | 101 | पाणिनि"
echo "$OUT_T2" | grep -q "पाठदर्शनम् | 102 | Aryabhata"
YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tset 101 "पाणिनिः अष्टाध्यायी" >/dev/null 2>&1
OUT_T3=$(YANTRA_FILES="$TEXT_TEST" sassembly-run build/kosha_t1.elf tget 101 2>&1)
echo "$OUT_T3" | grep -q "पाठदर्शनम् | 101 | पाणिनिः अष्टाध्यायी"
echo "✓ Variable-length UTF-8 (Devanagari + ASCII) TEXT column store with CRC-32C SSD persistence verified"

# 12. Binary Min-Heap Top-K Sort (Q4) & 4,000-Row Scale Verification (bench-ops 4000)
Q4_TEST="$TEST_DIR/q4heap"
mkdir -p "$Q4_TEST"
OUT_Q4=$(YANTRA_STEPS=1000000000 YANTRA_FILES="$Q4_TEST" sassembly-run build/kosha_t1.elf xbench 4 2>&1)
echo "$OUT_Q4" | grep -q "प्रश्न४शीर्षम् | 20 | 497150"
BENCH4K="$TEST_DIR/bench4k"
mkdir -p "$BENCH4K"
OUT_4K=$(YANTRA_STEPS=1000000000 YANTRA_FILES="$BENCH4K" sassembly-run build/kosha_t1.elf bench-ops 4000 2>&1)
echo "$OUT_4K" | grep -q "वेगपरीक्षा | निवेशाः 4000 | अन्वेषणानि 20000 | योगफलम् 800150000 | लिखितपृष्ठानि 64"
echo "✓ Binary Min-Heap Top-20 (Q4) & 4,000-row × 20,000-lookup scale pool verified"

# 13. pgvector-Compatible Vector Engine (`सदिशकोषः` — <-> L2, <=> Cosine, IVFFlat, CRC-32C `कोषसदिशः`)
VEC_TEST="$TEST_DIR/vecgraph"
mkdir -p "$VEC_TEST"
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf tset 101 "पाणिनिः" >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf tset 102 "अष्टाध्यायी" >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf tset 103 "आर्यभटः" >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vset 101 "10,20,30,40" >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vset 102 "12,19,31,38" >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vset 103 "-30,-20,5,10" >/dev/null 2>&1
OUT_VL2=$(YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vknn 3 0 "11,20,30,39" 2>&1)
echo "$OUT_VL2" | grep -q "सदिशफलम् | 101 | 2"
echo "$OUT_VL2" | grep -q "सदिशफलम् | 103 | 4747"
OUT_VCOS=$(YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vknn 3 1 "11,20,30,39" 2>&1)
echo "$OUT_VCOS" | grep -q "सदिशफलम् | 103 | 10950"
OUT_VB=$(YANTRA_STEPS=1000000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf vbench 2>&1)
echo "$OUT_VB" | grep -q "सदिशवेगः | 20799129 | 1969806 | 22152977"
echo "✓ pgvector Engine verified (<-> L2, <=> Cosine, IVFFlat 500x16d exact checksum 20799129 & CRC-32C कोषसदिशः)"

# 14. Apache AGE Property Graph Engine (`आलेखकोषः`) + Hybrid GraphRAG (`कोषआलेखः` CRC-32C)
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gnode 101 1 500 >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gedge 101 102 1 3 >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gedge 102 103 1 4 >/dev/null 2>&1
YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gedge 101 103 2 15 >/dev/null 2>&1
OUT_GP=$(YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gpath 101 103 2>&1)
echo "$OUT_GP" | grep -q "लघुपथफलम् | 1 | 7"
OUT_GRAG=$(YANTRA_STEPS=100000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf graphrag 1 2 "10,20,30,40" 2>&1)
echo "$OUT_GRAG" | grep -q "बीजम् 101 | 0 | पाणिनिः"
echo "$OUT_GRAG" | grep -q "सन्दर्भः 102 | 1 | अष्टाध्यायी"
OUT_GB=$(YANTRA_STEPS=1000000000 YANTRA_FILES="$VEC_TEST" sassembly-run build/kosha_t1.elf gbench 2>&1)
echo "$OUT_GB" | grep -q "आलेखवेगः | 1691 | 249 | 982 | 1"
echo "✓ Apache AGE Property Graph (CSR, MATCH, BFS=1, Dijkstra=7, PageRank, 500V/2000E) & Hybrid GraphRAG verified"

# 15. Live Official psql 17.12 Certification of pgvector + Apache AGE cypher() + GraphRAG + Deterministic Replay
if [ -n "$PG_BIN" ]; then
    VG_INIT="$TEST_DIR/vg_init"
    VG_LIVE="$TEST_DIR/vg_live"
    VG_REPLAY="$TEST_DIR/vg_replay"
    mkdir -p "$VG_INIT" "$VG_LIVE" "$VG_REPLAY"
    cp "$PG_INIT"/कोष* "$VG_INIT"/
    cp "$PG_INIT"/कोष* "$VG_LIVE"/
    cp "$PG_INIT"/कोष* "$VG_REPLAY"/
    VG_LOG="$TEST_DIR/vg.log"
    VG_OUT="$TEST_DIR/vg.out"
    VG_ERR="$TEST_DIR/vg.err"

    : > "$VG_ERR"
    YANTRA_STEPS=80000000 yantra-run --files "$VG_LIVE" --record-events "$VG_LOG" --listen 127.0.0.1:15433 build/kosha_pg.elf > "$VG_OUT" 2> "$VG_ERR" &
    VG_PID=$!
    for _ in $(seq 1 80); do
        if grep -q "socket: listening" "$VG_ERR" 2>/dev/null; then break; fi
        sleep 0.05
    done
    VG_PSQL=$("$PG_BIN/psql" "host=127.0.0.1 port=15433 user=paramtatv dbname=kosha sslmode=disable" \
        -c "UPDATE t SET name = 'पाणिनिः' WHERE id = 101;" \
        -c "UPDATE t SET name = 'अष्टाध्यायी' WHERE id = 102;" \
        -c "UPDATE t SET name = 'आर्यभटः' WHERE id = 103;" \
        -c "INSERT INTO vecs VALUES (101, '[10, 20, 30, 40]');" \
        -c "INSERT INTO vecs VALUES (102, '[12, 19, 31, 38]');" \
        -c "INSERT INTO vecs VALUES (103, '[-30, -20, 5, 10]');" \
        -c "SELECT id, dist FROM vecs ORDER BY emb <-> '[11, 20, 30, 39]' LIMIT 3;" \
        -c "SELECT id, dist FROM vecs ORDER BY emb <=> '[11, 20, 30, 39]' LIMIT 3;" \
        -c "SELECT * FROM cypher('g', \$\$ CREATE (:Scholar {id: 101, val: 500}) \$\$) AS (v agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ CREATE (101)-[:KNOWS {w: 3}]->(102) \$\$) AS (e agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ CREATE (102)-[:KNOWS {w: 4}]->(103) \$\$) AS (e agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ CREATE (101)-[:CITES {w: 15}]->(103) \$\$) AS (e agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ MATCH (a {id: 101})-[:KNOWS*1..2]->(b) RETURN b \$\$) AS (v agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ MATCH p = shortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p \$\$) AS (p agtype);" \
        -c "SELECT * FROM cypher('g', \$\$ MATCH p = weightedShortestPath((a {id: 101})-[*]->(b {id: 103})) RETURN p \$\$) AS (p agtype);" \
        -c "SELECT * FROM graphrag('[10, 20, 30, 40]', 1, 2);")
    wait "$VG_PID"
    echo "$VG_PSQL" | grep -q "4747"
    echo "$VG_PSQL" | grep -q "1.0950"
    echo "$VG_PSQL" | grep -q "101->103"
    echo "$VG_PSQL" | grep -q "101->102->103"
    echo "$VG_PSQL" | grep -q "अष्टाध्यायी"
    VG_STEPS=$(grep "^steps:" "$VG_ERR")
    VG_SOCK=$(grep "^socket: .*sent sha256" "$VG_ERR")
    VG_REP=$(YANTRA_STEPS=80000000 yantra-run --files "$VG_REPLAY" --events "$VG_LOG" build/kosha_pg.elf 2>&1)
    echo "$VG_REP" | grep -qF "$VG_STEPS"
    echo "$VG_REP" | grep -qF "$VG_SOCK"
    echo "✓ Live official psql 17.12 pgvector + Apache AGE cypher() + GraphRAG + bit-exact offline replay verified!"

    # 16. v0.8.1 PostgreSQL Type System (8 PG types + NULL) & Dynamic CREATE/DROP TABLE + JSONB ->>
    TY_INIT="$TEST_DIR/ty_init"
    TY_LIVE="$TEST_DIR/ty_live"
    TY_REPLAY="$TEST_DIR/ty_replay"
    mkdir -p "$TY_INIT" "$TY_LIVE" "$TY_REPLAY"
    cp "$PG_INIT"/कोष* "$TY_INIT"/
    cp "$PG_INIT"/कोष* "$TY_LIVE"/
    cp "$PG_INIT"/कोष* "$TY_REPLAY"/
    TY_LOG="$TEST_DIR/ty.log"
    TY_OUT="$TEST_DIR/ty.out"
    TY_ERR="$TEST_DIR/ty.err"

    : > "$TY_ERR"
    YANTRA_STEPS=100000000 yantra-run --files "$TY_LIVE" --record-events "$TY_LOG" --listen 127.0.0.1:15434 build/kosha_pg.elf > "$TY_OUT" 2> "$TY_ERR" &
    TY_PID=$!
    for _ in $(seq 1 80); do
        if grep -q "socket: listening" "$TY_ERR" 2>/dev/null; then break; fi
        sleep 0.05
    done
    TY_PSQL=$("$PG_BIN/psql" "host=127.0.0.1 port=15434 user=paramtatv dbname=kosha sslmode=disable" \
        -c "CREATE TABLE accounts (id BIGINT PRIMARY KEY, active BOOLEAN, balance NUMERIC(12,4), owner TEXT, created_at TIMESTAMP, uid UUID, meta JSONB, sig BYTEA);" \
        -c "CREATE TABLE scratch (id INT, note TEXT);" \
        -c "INSERT INTO accounts VALUES (1, true, 12345.6789, 'पाणिनिः', '2026-12-08 22:15:00', '550e8400-e29b-41d4-a716-446655440000', '{\"role\":\"architect\",\"tier\":1}', '\\xdeadbeef');" \
        -c "INSERT INTO accounts VALUES (-42, false, -99.5, 'Aryabhata', '2026-12-08 22:20:00', NULL, '{\"role\":\"mathematician\",\"tier\":2}', '\\x010203');" \
        -c "SELECT * FROM accounts;" \
        -c "SELECT * FROM accounts WHERE id = -42;" \
        -c "SELECT id, meta->>'role' FROM accounts;" \
        -c "SELECT * FROM pg_tables;" \
        -c "DROP TABLE scratch;" \
        -c "SELECT * FROM pg_tables;")
    wait "$TY_PID"
    echo "$TY_PSQL" | grep -q "CREATE TABLE"
    echo "$TY_PSQL" | grep -q "12345.6789"
    echo "$TY_PSQL" | grep -q -- "-99.5000"
    echo "$TY_PSQL" | grep -q "550e8400-e29b-41d4-a716-446655440000"
    echo "$TY_PSQL" | grep -q "architect"
    echo "$TY_PSQL" | grep -q -- "-42 | mathematician"
    echo "$TY_PSQL" | grep -q "DROP TABLE"
    COLD_TY=$(YANTRA_STEPS=20000000 YANTRA_FILES="$TY_LIVE" sassembly-run build/kosha_t1.elf type-test 2>&1)
    echo "$COLD_TY" | grep -q "सारणीपरीक्षा | 1 | 1 | 2"
    TY_STEPS=$(grep "^steps:" "$TY_ERR")
    TY_SOCK=$(grep "^socket: .*sent sha256" "$TY_ERR")
    TY_REP=$(YANTRA_STEPS=100000000 yantra-run --files "$TY_REPLAY" --events "$TY_LOG" build/kosha_pg.elf 2>&1)
    echo "$TY_REP" | grep -qF "$TY_STEPS"
    echo "$TY_REP" | grep -qF "$TY_SOCK"
    echo "✓ v0.8.1 PostgreSQL Type System (8 PG types + NULL), CREATE/DROP TABLE, JSONB ->>, pg_tables & replay verified!"

    # Test 17: v0.8.2 Live Extended Query Protocol (\bind PQexecParams), SET, Dirty-Page COMMIT & Instruction Regression Gate
    EXT_LIVE="$TEST_DIR/ext_live"
    EXT_REPLAY="$TEST_DIR/ext_replay"
    EXT_LOG="$TEST_DIR/ext.log"
    EXT_OUT="$TEST_DIR/ext.out"
    EXT_ERR="$TEST_DIR/ext.err"
    EXT_SQL="$TEST_DIR/ext.sql"
    mkdir -p "$EXT_LIVE" "$EXT_REPLAY"
    YANTRA_STEPS=10000000 YANTRA_FILES="$EXT_LIVE" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    cp -R "$EXT_LIVE/." "$EXT_REPLAY/"
    cat > "$EXT_SQL" << 'EXTEOF'
SET application_name = 'kosha_v082';
SELECT * FROM t WHERE id = $1 \bind 102 \g
BEGIN;
UPDATE t SET val1 = $1 WHERE id = $2 \bind 29876 102 \g
SELECT * FROM t WHERE id = $1 \bind 102 \g
COMMIT;
EXTEOF
    : > "$EXT_ERR"
    YANTRA_STEPS=50000000 yantra-run --files "$EXT_LIVE" --record-events "$EXT_LOG" --listen 127.0.0.1:15447 build/kosha_pg.elf > "$EXT_OUT" 2> "$EXT_ERR" &
    EXT_PID=$!
    for _ in $(seq 1 80); do
        if grep -q "socket: listening" "$EXT_ERR" 2>/dev/null; then break; fi
        sleep 0.02
    done
    sleep 0.15
    EXT_PSQL=$("$PG_BIN/psql" "host=127.0.0.1 port=15447 user=paramtatv dbname=kosha sslmode=disable" -f "$EXT_SQL" 2>&1)
    wait "$EXT_PID"
    echo "$EXT_PSQL" | grep -q "^SET$"
    echo "$EXT_PSQL" | grep -q "102 | 26500 |    1"
    echo "$EXT_PSQL" | grep -q "UPDATE 1"
    echo "$EXT_PSQL" | grep -q "102 | 29876 |    1"
    echo "$EXT_PSQL" | grep -q "^COMMIT$"
    COLD_EXT=$(YANTRA_STEPS=10000000 YANTRA_FILES="$EXT_LIVE" sassembly-run build/kosha_t1.elf select 0 2>&1)
    echo "$COLD_EXT" | grep -q "पङ्क्तिः 102 | 29876 | 1"
    echo "$COLD_EXT" | grep -q "योगफलम् 78876"
    EXT_STEPS_NUM=$(awk '/^steps:/{print $2}' "$EXT_ERR")
    [ "$EXT_STEPS_NUM" -lt 500000 ]
    EXT_STEPS=$(grep "^steps:" "$EXT_ERR")
    EXT_SOCK=$(grep "^socket: .*sent sha256" "$EXT_ERR")
    EXT_REP=$(YANTRA_STEPS=50000000 yantra-run --files "$EXT_REPLAY" --events "$EXT_LOG" build/kosha_pg.elf 2>&1)
    echo "$EXT_REP" | grep -qF "$EXT_STEPS"
    echo "$EXT_REP" | grep -qF "$EXT_SOCK"
    echo "✓ v0.8.3 Extended Query Protocol (\\bind P/B/D/E/S), SET, 256-Table CRC-32C (<500K insns: $EXT_STEPS_NUM) & replay verified!"

    # Test 18-23: Security Perimeter (SCRAM-SHA-256, .pem Passwordless, IPv4 CIDR Ringfence, RBAC, Tenant RLS, TDE & Audit Log)
    SEC_DIR="$TEST_DIR/sec_live"
    SEC_REPLAY="$TEST_DIR/sec_replay"
    mkdir -p "$SEC_DIR" "$SEC_REPLAY"
    YANTRA_STEPS=20000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    # Key generation takes a real secret (>= 32 octets) from the host: a guessable seed is refused, nothing is written
    WEAK_TDE=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf tde-init 4242 2>&1)
    echo "$WEAK_TDE" | grep -q "मुख्यकुञ्जीनिर्माणम् | 0"
    [ ! -e "$SEC_DIR/kosha_master.pem" ]
    rand_secret() { head -c 32 /dev/urandom | xxd -p -c 64; }
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf tde-init "$(rand_secret)" >/dev/null 2>&1
    [ -s "$SEC_DIR/kosha_master.pem" ]
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-init paramtatv secret123 64 >/dev/null 2>&1
    if grep -a -q "secret123" "$SEC_DIR/कोषअधिकारः"; then false; fi
    cp -R "$SEC_DIR/." "$SEC_REPLAY/"

    # Step ceiling for a secured session: CREATE ROLE derives a 4096-iteration PBKDF2 verifier (~250M instructions)
    SEC_STEPS=4000000000
    run_sec_pg() {
        local dir="$1" port="$2" logf="$3" errf="$4"
        : > "$errf"   # an old "socket: listening" line would end the wait before this server listens
        YANTRA_STEPS=$SEC_STEPS yantra-run --files "$dir" --record-events "$logf" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$TEST_DIR/sec.out" 2> "$errf" &
        SEC_PID=$!
        for _ in $(seq 1 80); do grep -q "socket: listening" "$errf" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
    }

    # Test 18: SCRAM-SHA-256 wrong password rejected + correct password + CREATE ROLE DDL
    run_sec_pg "$SEC_DIR" 15451 "$TEST_DIR/s18a.log" "$TEST_DIR/s18a.err"
    BAD_PW=$(PGPASSWORD=wrongpass "$PG_BIN/psql" "host=127.0.0.1 port=15451 user=paramtatv dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true)
    wait "$SEC_PID" || true
    echo "$BAD_PW" | grep -q "FATAL:  access denied"
    cp -R "$SEC_DIR/." "$SEC_REPLAY/"

    run_sec_pg "$SEC_DIR" 15452 "$TEST_DIR/s18b.log" "$TEST_DIR/s18b.err"
    GOOD_OUT=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15452 user=paramtatv dbname=kosha sslmode=disable" \
        -c "SELECT current_user;" \
        -c "CREATE ROLE alice WRITER DEPT 1 PASSWORD 'alicepw';" \
        -c "CREATE ROLE bob READER DEPT 2 PASSWORD 'bobpw';" \
        -c "SELECT * FROM pg_roles;" 2>&1)
    wait "$SEC_PID"
    echo "$GOOD_OUT" | grep -q "paramtatv"
    echo "$GOOD_OUT" | grep -q "CREATE ROLE"
    echo "$GOOD_OUT" | grep -q "alice"
    echo "$GOOD_OUT" | grep -q "bob"
    S18_STEPS=$(grep "^steps:" "$TEST_DIR/s18b.err")
    S18_SOCK=$(grep "^socket: .*sent sha256" "$TEST_DIR/s18b.err")
    S18_REP=$(YANTRA_STEPS=$SEC_STEPS yantra-run --files "$SEC_REPLAY" --events "$TEST_DIR/s18b.log" build/kosha_pg.elf 2>&1)
    echo "$S18_REP" | grep -qF "$S18_STEPS"
    echo "$S18_REP" | grep -qF "$S18_SOCK"
    echo "$S18_REP" | grep -q "पोजालम् पृच्छाः 4"
    # Replay attack: the very same recorded client octets, sent to the server as it is NOW (one login later),
    # must not authenticate: the server nonce is fresh per login, so the captured proof no longer verifies.
    SEC_ATK="$TEST_DIR/sec_attack"
    mkdir -p "$SEC_ATK"
    cp -R "$SEC_DIR/." "$SEC_ATK/"
    S18_ATK=$(YANTRA_STEPS=$SEC_STEPS yantra-run --files "$SEC_ATK" --events "$TEST_DIR/s18b.log" build/kosha_pg.elf 2>&1 || true)
    if echo "$S18_ATK" | grep -q "पोजालम् पृच्छाः"; then false; fi
    if echo "$S18_ATK" | grep -qF "$S18_SOCK"; then false; fi
    echo "✓ Test 18: SCRAM-SHA-256, zero plaintext on disk, CREATE ROLE, pg_roles & bit-exact replay verified!"

    # Test 19: Passwordless .pem keygen, kosha-psql access, static pw rejection & key rotation revocation
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf keygen bot_ci "$(rand_secret)" 1 1 >/dev/null 2>&1
    cp "$SEC_DIR/bot_ci.pem" "$TEST_DIR/bot_old.pem"
    run_sec_pg "$SEC_DIR" 15453 "$TEST_DIR/s19a.log" "$TEST_DIR/s19a.err"
    PEM_OK=$(./scripts/kosha-psql --key bot_ci.pem --data "$SEC_DIR" -h 127.0.0.1 -p 15453 -U bot_ci -d kosha -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$PEM_OK" | grep -q "bot_ci"
    # A captured token is single-use: the first presentation logs in, the identical second one is refused
    PEM_TOK=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-token bot_ci.pem bot_ci "$(date +%s)999999" 2>/dev/null | awk '/^KOSHA-PEM-V1:/{print; exit}')
    run_sec_pg "$SEC_DIR" 15459 "$TEST_DIR/s19c.log" "$TEST_DIR/s19c.err"
    TOK_1=$(PGPASSWORD="$PEM_TOK" "$PG_BIN/psql" "host=127.0.0.1 port=15459 user=bot_ci dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$TOK_1" | grep -q "bot_ci"
    run_sec_pg "$SEC_DIR" 15460 "$TEST_DIR/s19d.log" "$TEST_DIR/s19d.err"
    TOK_2=$(PGPASSWORD="$PEM_TOK" "$PG_BIN/psql" "host=127.0.0.1 port=15460 user=bot_ci dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true)
    wait "$SEC_PID" || true
    echo "$TOK_2" | grep -q "FATAL:  access denied"
    # A guessable keygen seed is refused and leaves the role's key untouched
    WEAK_KEY=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf keygen bot_ci 777 1 1 2>&1)
    echo "$WEAK_KEY" | grep -q "कुञ्जीनिर्माणम् | 0"
    # Rotate key -> old .pem immediately rejected!
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf keygen bot_ci "$(rand_secret)" 1 1 >/dev/null 2>&1
    cp "$TEST_DIR/bot_old.pem" "$SEC_DIR/bot_old.pem"
    run_sec_pg "$SEC_DIR" 15454 "$TEST_DIR/s19b.log" "$TEST_DIR/s19b.err"
    PEM_OLD=$(./scripts/kosha-psql --key bot_old.pem --data "$SEC_DIR" -h 127.0.0.1 -p 15454 -U bot_ci -d kosha -c "SELECT current_user;" 2>&1 || true)
    wait "$SEC_PID" || true
    echo "$PEM_OLD" | grep -q "FATAL:  access denied"
    echo "✓ Test 19: Passwordless .pem key auth (kosha-psql), single-use tokens & key rotation revocation verified!"

    # Test 19b: statements are parsed by keyword position; role options never come from the password literal
    LONG_PW=$(printf 'Passphrase-%.0s' 1 2 3 4 5 6 7 8)
    run_sec_pg "$SEC_DIR" 15461 "$TEST_DIR/s19e.log" "$TEST_DIR/s19e.err"
    DDL_OUT=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15461 user=paramtatv dbname=kosha sslmode=disable" \
        -c "CREATE ROLE carol READER DEPT 2 PASSWORD 'superman1 dept7 writer';" \
        -c "CREATE ROLE dave WRITER DEPT 1 PASSWORD '$LONG_PW';" \
        -c "CREATE TABLE user_roles (id INT);" \
        -c "SELECT * FROM pg_tables;" \
        -c "SELECT * FROM pg_roles;" \
        -c "SELECT id, val1, name FROM t WHERE name = 'current';" \
        -c "ALTER ROLE carol NOTE 'LOCK PASSWORD';" \
        -c "DROP TABLE user_roles;" \
        -c "SELECT * FROM pg_roles;" 2>&1)
    wait "$SEC_PID"
    echo "$DDL_OUT" | grep -q "user_roles |    1"
    echo "$DDL_OUT" | grep -q "carol | 1"
    echo "$DDL_OUT" | grep -q "dave | 2"
    echo "$DDL_OUT" | grep -q "DROP TABLE"
    if echo "$DDL_OUT" | grep -q "carol | 3"; then false; fi
    [ "$(echo "$DDL_OUT" | grep -c "(6 rows)")" -eq 2 ]
    if echo "$DDL_OUT" | grep -q "user "; then false; fi
    # carol is a DEPT 2 READER (sees row 103 only) and was not locked by the unrelated ALTER
    run_sec_pg "$SEC_DIR" 15462 "$TEST_DIR/s19f.log" "$TEST_DIR/s19f.err"
    CAROL_OUT=$(PGPASSWORD='superman1 dept7 writer' "$PG_BIN/psql" "host=127.0.0.1 port=15462 user=carol dbname=kosha sslmode=disable" \
        -c "SELECT * FROM t;" -c "INSERT INTO t VALUES (900, 1, 2);" 2>&1 || true)
    wait "$SEC_PID"
    echo "$CAROL_OUT" | grep -q "103 |"
    if echo "$CAROL_OUT" | grep -q "101 |"; then false; fi
    echo "$CAROL_OUT" | grep -q "ERROR:  access denied"
    # an 88-octet password round-trips (the verifier is derived from every octet of it)
    run_sec_pg "$SEC_DIR" 15463 "$TEST_DIR/s19g.log" "$TEST_DIR/s19g.err"
    DAVE_OUT=$(PGPASSWORD="$LONG_PW" "$PG_BIN/psql" "host=127.0.0.1 port=15463 user=dave dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$DAVE_OUT" | grep -q "dave"
    echo "✓ Test 19b: keyword-position DDL parsing, password literal isolation & long passwords verified!"

    # Test 19c: lockout. Five bad passwords lock an ordinary role until `auth-unlock`; the last ADMIN is never auto-locked
    bad_login() {
        run_sec_pg "$SEC_DIR" "$2" "$TEST_DIR/lock.log" "$TEST_DIR/lock.err"
        PGPASSWORD=definitely-wrong "$PG_BIN/psql" "host=127.0.0.1 port=$2 user=$1 dbname=kosha sslmode=disable" -c "SELECT 1;" >/dev/null 2>&1 || true
        wait "$SEC_PID" || true
    }
    for i in 1 2 3 4 5 6; do bad_login paramtatv $((15470 + i)); done
    run_sec_pg "$SEC_DIR" 15477 "$TEST_DIR/lock.log" "$TEST_DIR/lock.err"
    ADMIN_STILL=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15477 user=paramtatv dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$ADMIN_STILL" | grep -q "paramtatv"
    for i in 1 2 3 4 5; do bad_login dave $((15480 + i)); done
    run_sec_pg "$SEC_DIR" 15486 "$TEST_DIR/lock.log" "$TEST_DIR/lock.err"
    DAVE_LOCKED=$(PGPASSWORD="$LONG_PW" "$PG_BIN/psql" "host=127.0.0.1 port=15486 user=dave dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true)
    wait "$SEC_PID" || true
    echo "$DAVE_LOCKED" | grep -q "FATAL:  access denied"
    UNLOCK_OUT=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-unlock dave 2>&1)
    echo "$UNLOCK_OUT" | grep -q "भूमिकामोचनम् | 1"
    run_sec_pg "$SEC_DIR" 15487 "$TEST_DIR/lock.log" "$TEST_DIR/lock.err"
    DAVE_BACK=$(PGPASSWORD="$LONG_PW" "$PG_BIN/psql" "host=127.0.0.1 port=15487 user=dave dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$DAVE_BACK" | grep -q "dave"
    # With a host clock file an auto-lock carries its time and expires: 900 s for a role, 60 s for the last ADMIN
    echo 1800000000 > "$SEC_DIR/.clock"
    for i in 1 2 3 4 5; do bad_login dave $((15500 + i)); done
    try_login() {
        run_sec_pg "$SEC_DIR" "$3" "$TEST_DIR/lock.log" "$TEST_DIR/lock.err"
        PGPASSWORD="$2" "$PG_BIN/psql" "host=127.0.0.1 port=$3 user=$1 dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true
        wait "$SEC_PID" || true
    }
    echo 1800000899 > "$SEC_DIR/.clock"
    try_login dave "$LONG_PW" 15506 | grep -q "FATAL:  access denied"
    echo 1800000900 > "$SEC_DIR/.clock"
    try_login dave "$LONG_PW" 15507 | grep -q "dave"
    for i in 1 2 3 4 5; do bad_login paramtatv $((15510 + i)); done
    echo 1800000959 > "$SEC_DIR/.clock"
    try_login paramtatv secret123 15516 | grep -q "FATAL:  access denied"
    echo 1800000960 > "$SEC_DIR/.clock"
    try_login paramtatv secret123 15517 | grep -q "paramtatv"
    # an unusable clock file is ignored (no expiry is ever granted on garbage)
    for i in 1 2 3 4 5; do bad_login dave $((15520 + i)); done
    echo "9999999999999999" > "$SEC_DIR/.clock"
    try_login dave "$LONG_PW" 15526 | grep -q "FATAL:  access denied"
    rm -f "$SEC_DIR/.clock"
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-unlock dave >/dev/null 2>&1
    echo "✓ Test 19c: lockout (no clock: last ADMIN never locked; with clock: timed expiry) & offline auth-unlock verified!"

    # Test 20: IPv4 CIDR Ringfencing + RBAC (42501) + Tenant RLS (DEPT 1 sees 101/102 only, cannot update 103)
    run_sec_pg "$SEC_DIR" 15455 "$TEST_DIR/s20a.log" "$TEST_DIR/s20a.err"
    PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15455 user=paramtatv dbname=kosha sslmode=disable" \
        -c "CREATE RINGFENCE RULE 10 alice 10.0.0.0/8 SCRAM;" \
        -c "CREATE RINGFENCE RULE 20 paramtatv 127.0.0.1/32 SCRAM;" \
        -c "CREATE RINGFENCE RULE 99 all 0.0.0.0/0 DENY;" >/dev/null 2>&1
    wait "$SEC_PID"
    # A client address other than the loopback is accepted only when the trusted proxy signed (user, address)
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-proxy-init "$(rand_secret)" >/dev/null 2>&1
    [ -s "$SEC_DIR/कोषप्रतिनिधिकुञ्जी" ]
    # A signature covers (user, address, sequence number); the server accepts each sequence number at most once
    proxy_sig() { YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-proxy-sign "$1" "$2" "$3" 2>/dev/null | grep -E '^[A-Za-z0-9+/]{43}=$' | head -1; }
    SIG_OUT=$(proxy_sig alice 192.168.1.50 1001)
    SIG_IN=$(proxy_sig alice 10.24.5.9 1002)
    SIG_IN2=$(proxy_sig alice 10.24.5.9 1003)
    [ -n "$SIG_OUT" ]
    [ -n "$SIG_IN" ]
    [ -n "$SIG_IN2" ]
    [ -z "$(proxy_sig alice 10.24.5.9 '')" ]
    alice_from() {
        run_sec_pg "$SEC_DIR" "$1" "$TEST_DIR/s20x.log" "$TEST_DIR/s20x.err"
        PGPASSWORD=alicepw "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=alice dbname=kosha sslmode=disable $2" -c "SELECT * FROM t;" 2>&1 || true
        wait "$SEC_PID" || true
    }
    # signed, but the ringfence denies that network
    RF_DENY=$(alice_from 15456 "options='-c client_ip=192.168.1.50 -c proxy_seq=1001 -c proxy_sig=$SIG_OUT'")
    echo "$RF_DENY" | grep -q "FATAL:  access denied"
    # spoofing: an allowed address with no signature, with a signature for another address, and no claim at all
    RF_SPOOF1=$(alice_from 15464 "options='-c client_ip=10.1.2.3'")
    echo "$RF_SPOOF1" | grep -q "FATAL:  access denied"
    RF_SPOOF2=$(alice_from 15465 "options='-c client_ip=10.1.2.3 -c proxy_seq=1002 -c proxy_sig=$SIG_IN'")
    echo "$RF_SPOOF2" | grep -q "FATAL:  access denied"
    # a valid signature presented with a different sequence number, or with none, is not a signature
    RF_SPOOF3=$(alice_from 15467 "options='-c client_ip=10.24.5.9 -c proxy_seq=1009 -c proxy_sig=$SIG_IN'")
    echo "$RF_SPOOF3" | grep -q "FATAL:  access denied"
    RF_SPOOF4=$(alice_from 15468 "options='-c client_ip=10.24.5.9 -c proxy_sig=$SIG_IN'")
    echo "$RF_SPOOF4" | grep -q "FATAL:  access denied"
    RF_LOCAL=$(alice_from 15466 "")
    echo "$RF_LOCAL" | grep -q "FATAL:  access denied"

    run_sec_pg "$SEC_DIR" 15457 "$TEST_DIR/s20c.log" "$TEST_DIR/s20c.err"
    ALICE_OUT=$(PGPASSWORD=alicepw "$PG_BIN/psql" "host=127.0.0.1 port=15457 user=alice dbname=kosha sslmode=disable options='-c client_ip=10.24.5.9 -c proxy_seq=1002 -c proxy_sig=$SIG_IN'" \
        -c "SELECT * FROM t;" \
        -c "UPDATE t SET val1 = 1 WHERE id = 103;" \
        -c "UPDATE t SET val1=1 WHERE id=103;" \
        -c "UPDATE t SET name = 'intruder' WHERE id = 103;" \
        -c "SELECT * FROM t ORDER BY val1 DESC LIMIT 3;" \
        -c "DELETE FROM t WHERE id = 101;" 2>&1 || true)
    wait "$SEC_PID"
    echo "$ALICE_OUT" | grep -q "101"
    echo "$ALICE_OUT" | grep -q "102"
    if echo "$ALICE_OUT" | grep -q "103 |"; then false; fi
    [ "$(echo "$ALICE_OUT" | grep -c "UPDATE 0")" -eq 3 ]
    if echo "$ALICE_OUT" | grep -q "UPDATE 1"; then false; fi
    echo "$ALICE_OUT" | grep -q "ERROR:  access denied"
    # the other tenant's row is untouched on disk (every UPDATE path applies RLS)
    COLD_RLS=$(YANTRA_STEPS=20000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf select 0 2>&1)
    if echo "$COLD_RLS" | grep -q "पङ्क्तिः 103 | 1 |"; then false; fi
    COLD_RLS_TXT=$(YANTRA_STEPS=20000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf tget 103 2>&1)
    if echo "$COLD_RLS_TXT" | grep -q "intruder"; then false; fi
    # Replay of a captured forwarded login: the same (address, sequence, signature) is refused the second time
    RF_REPLAY=$(alice_from 15469 "options='-c client_ip=10.24.5.9 -c proxy_seq=1002 -c proxy_sig=$SIG_IN'")
    echo "$RF_REPLAY" | grep -q "FATAL:  access denied"

    # Test 20b: tenant isolation on write, on role listing and on dynamic tables
    run_sec_pg "$SEC_DIR" 15490 "$TEST_DIR/s20d.log" "$TEST_DIR/s20d.err"
    PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15490 user=paramtatv dbname=kosha sslmode=disable" \
        -c "CREATE TABLE ledger (id INT, amt INT);" \
        -c "INSERT INTO ledger VALUES (1, 500);" \
        -c "CREATE TABLE notices (id INT, n INT);" \
        -c "INSERT INTO notices VALUES (7, 77);" \
        -c "ALTER TABLE ledger DEPT 2;" >/dev/null 2>&1
    wait "$SEC_PID"
    run_sec_pg "$SEC_DIR" 15491 "$TEST_DIR/s20e.log" "$TEST_DIR/s20e.err"
    TEN_OUT=$(PGPASSWORD=alicepw "$PG_BIN/psql" "host=127.0.0.1 port=15491 user=alice dbname=kosha sslmode=disable options='-c client_ip=10.24.5.9 -c proxy_seq=1003 -c proxy_sig=$SIG_IN2'" \
        -c "INSERT INTO t VALUES (901, 5, 2);" \
        -c "INSERT INTO t VALUES (902, 6, 1);" \
        -c "SELECT * FROM pg_roles;" \
        -c "SELECT * FROM ledger;" \
        -c "INSERT INTO ledger VALUES (2, 999);" \
        -c "SELECT * FROM notices;" \
        -c "SELECT * FROM pg_tables;" 2>&1 || true)
    wait "$SEC_PID"
    [ "$(echo "$TEN_OUT" | grep -c "ERROR:  access denied")" -eq 3 ]
    [ "$(echo "$TEN_OUT" | grep -c "INSERT 0 1")" -eq 1 ]
    echo "$TEN_OUT" | grep -q "alice"
    if echo "$TEN_OUT" | grep -q "paramtatv"; then false; fi
    if echo "$TEN_OUT" | grep -q "bob"; then false; fi
    echo "$TEN_OUT" | grep -q "77"
    if echo "$TEN_OUT" | grep -q "500"; then false; fi
    echo "$TEN_OUT" | grep -q "notices"
    if echo "$TEN_OUT" | grep -q "ledger"; then false; fi
    COLD_INS=$(YANTRA_STEPS=20000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf select 0 2>&1)
    if echo "$COLD_INS" | grep -q "पङ्क्तिः 901 "; then false; fi
    echo "$COLD_INS" | grep -q "पङ्क्तिः 902 "
    # handing the table to alice's department opens it to her; the ADMIN always sees it
    run_sec_pg "$SEC_DIR" 15492 "$TEST_DIR/s20f.log" "$TEST_DIR/s20f.err"
    ADM_TEN=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15492 user=paramtatv dbname=kosha sslmode=disable" \
        -c "SELECT * FROM ledger;" -c "ALTER TABLE ledger DEPT 1;" -c "SELECT * FROM pg_roles;" 2>&1)
    wait "$SEC_PID"
    echo "$ADM_TEN" | grep -q "500"
    echo "$ADM_TEN" | grep -q "bob"
    SIG_IN3=$(proxy_sig alice 10.24.5.9 1004)
    run_sec_pg "$SEC_DIR" 15493 "$TEST_DIR/s20g.log" "$TEST_DIR/s20g.err"
    TEN_OPEN=$(PGPASSWORD=alicepw "$PG_BIN/psql" "host=127.0.0.1 port=15493 user=alice dbname=kosha sslmode=disable options='-c client_ip=10.24.5.9 -c proxy_seq=1004 -c proxy_sig=$SIG_IN3'" \
        -c "SELECT * FROM ledger;" 2>&1 || true)
    wait "$SEC_PID"
    echo "$TEN_OPEN" | grep -q "500"
    echo "✓ Test 20b: INSERT row-level security, own-row pg_roles, department-owned dynamic tables & single-use proxy signatures verified!"
    echo "✓ Test 20: IPv4 CIDR Ringfencing (proxy-signed addresses only; spoofed claims refused), Tenant RLS on every path & RBAC (42501) verified!"

    # Test 21-22: ChaCha20 TDE .pem Master Key + Hash-Chained Audit Log & Tamper Detection
    AUD_OK=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1)
    echo "$AUD_OK" | grep -q "लेखपरीक्षा | 1 |"
    run_sec_pg "$SEC_DIR" 15458 "$TEST_DIR/s21.log" "$TEST_DIR/s21.err"
    AUD_SQL=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15458 user=paramtatv dbname=kosha sslmode=disable" -c "SELECT * FROM pg_audit_log;" 2>&1)
    wait "$SEC_PID"
    echo "$AUD_SQL" | grep -q "alice"
    # The chain stays verifiable after the 64-slot ring wraps, and a damaged file is never reported intact
    for _ in $(seq 1 70); do
        YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-unlock dave >/dev/null 2>&1
    done
    AUD_WRAP=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1)
    AUD_COUNT=$(echo "$AUD_WRAP" | awk -F'|' '/लेखपरीक्षा/{gsub(/ /,"",$3); print $3}')
    [ "$AUD_COUNT" -gt 64 ]
    echo "$AUD_WRAP" | grep -q "लेखपरीक्षा | 1 |"
    cp "$SEC_DIR/कोषसुरक्षालेखः" "$TEST_DIR/audit.good"
    printf '\x5a' | dd of="$SEC_DIR/कोषसुरक्षालेखः" bs=1 seek=100 conv=notrunc 2>/dev/null
    AUD_BAD=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1)
    echo "$AUD_BAD" | grep -q "लेखपरीक्षा | 0 |"
    cp "$TEST_DIR/audit.good" "$SEC_DIR/कोषसुरक्षालेखः"
    # The chain is a MAC chain under the TDE master key: with another key (or none) it does not verify,
    # so rewriting the file and recomputing plain hashes no longer produces a log that passes
    mv "$SEC_DIR/kosha_master.pem" "$TEST_DIR/master.keep"
    AUD_NOKEY=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1)
    echo "$AUD_NOKEY" | grep -q "लेखपरीक्षा | 0 |"
    mv "$TEST_DIR/master.keep" "$SEC_DIR/kosha_master.pem"
    AUD_KEY=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1)
    echo "$AUD_KEY" | grep -q "लेखपरीक्षा | 1 |"
    # audit-head prints "<entries> <64 hex>" for anchoring outside the data directory; it moves with every entry
    HEAD1=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-head 2>/dev/null | grep -E '^[0-9]+ [0-9a-f]{64}$')
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-unlock dave >/dev/null 2>&1
    HEAD2=$(YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-head 2>/dev/null | grep -E '^[0-9]+ [0-9a-f]{64}$')
    [ -n "$HEAD1" ]
    [ -n "$HEAD2" ]
    [ "$HEAD1" != "$HEAD2" ]
    # audit-verify <entries> <hex> checks the log against a head recorded elsewhere: the older head is still
    # part of the log (1); a wrong digest, or a head from "the future" (rollback), is not (0)
    av() { YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify "$@" 2>&1 | grep "लेखपरीक्षा"; }
    av $HEAD1 | grep -q "लेखपरीक्षा | 1 | [0-9]* | 1$"
    av $HEAD2 | grep -q "लेखपरीक्षा | 1 | [0-9]* | 1$"
    av ${HEAD1%% *} ${HEAD2##* } | grep -q "| 0$"
    av $(( ${HEAD2%% *} + 1 )) ${HEAD2##* } | grep -q "| 0$"
    # a rolled-back log (the older file put back) no longer contains the newer recorded head
    cp "$SEC_DIR/कोषसुरक्षालेखः" "$TEST_DIR/audit.new"
    cp "$TEST_DIR/audit.good" "$SEC_DIR/कोषसुरक्षालेखः"
    av $HEAD2 | grep -q "| 0$"
    cp "$TEST_DIR/audit.new" "$SEC_DIR/कोषसुरक्षालेखः"
    # once 64 more entries exist the recorded entry has left the ring: reported as uncheckable (2), not as fine
    for _ in $(seq 1 64); do
        YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf auth-unlock dave >/dev/null 2>&1
    done
    av $HEAD1 | grep -q "| 2$"
    # audit-reseal: an operator re-chains a log that cannot verify (here: a damaged file) and it verifies again
    printf '\x5a' | dd of="$SEC_DIR/कोषसुरक्षालेखः" bs=1 seek=100 conv=notrunc 2>/dev/null
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1 | grep -q "लेखपरीक्षा | 0 |"
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-reseal 2>&1 | grep -q "लेखपुनर्मुद्रणम् | 1"
    YANTRA_STEPS=50000000 YANTRA_FILES="$SEC_DIR" sassembly-run build/kosha_t1.elf audit-verify 2>&1 | grep -q "लेखपरीक्षा | 1 | 1"

    # Test 23: default-strength verifier and install-specific salt
    DEF_DIR="$TEST_DIR/sec_default"
    mkdir -p "$DEF_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$DEF_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    DEF_INIT=$(YANTRA_STEPS=1000000000 YANTRA_FILES="$DEF_DIR" sassembly-run build/kosha_t1.elf auth-init root 'Default-Strength-1' 2>&1)
    echo "$DEF_INIT" | grep -q "अधिकारप्रारम्भः | 1"
    run_sec_pg "$DEF_DIR" 15530 "$TEST_DIR/s23.log" "$TEST_DIR/s23.err"
    DEF_OUT=$(PGPASSWORD='Default-Strength-1' "$PG_BIN/psql" "host=127.0.0.1 port=15530 user=root dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1)
    wait "$SEC_PID"
    echo "$DEF_OUT" | grep -q "root"
    # same user, password and iteration count on three installs: the stored verifier follows the host entropy pool
    salt_probe() {
        mkdir -p "$1"
        YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
        printf '%s' "$2" > "$1/.entropy"
        YANTRA_STEPS=100000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf auth-init root samepw 64 >/dev/null 2>&1
        shasum -a 256 < "$1/कोषअधिकारः" | cut -d' ' -f1
    }
    SALT_A=$(salt_probe "$TEST_DIR/salt_a" "$(rand_secret)")
    SALT_B=$(salt_probe "$TEST_DIR/salt_b" "$(rand_secret)")
    SALT_C=$(salt_probe "$TEST_DIR/salt_c" "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    SALT_D=$(salt_probe "$TEST_DIR/salt_d" "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    [ "$SALT_A" != "$SALT_B" ]
    [ "$SALT_A" != "$SALT_C" ]
    [ "$SALT_C" = "$SALT_D" ]
    echo "✓ Test 23: default 4096-iteration verifier logs in over psql; salts are install-specific!"
    echo "✓ Test 21-22: ChaCha20 kosha_master.pem TDE, keyed hash-chained pg_audit_log, audit-head & audit-reseal verified!"

    # Test 24: tenant boundary for vectors, graph data and row text (fresh data directory, three departments)
    TEN_DIR="$TEST_DIR/sec_tenant"
    mkdir -p "$TEN_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=100000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-init root 'Tenant-Root-1' 64 2>&1 | grep -q "अधिकारप्रारम्भः | 1"
    psess() {
        local port="$1" user="$2" pw="$3"; shift 3
        run_sec_pg "$TEN_DIR" "$port" "$TEST_DIR/ten.log" "$TEST_DIR/ten.err"
        PGPASSWORD="$pw" "$PG_BIN/psql" "host=127.0.0.1 port=$port user=$user dbname=kosha sslmode=disable" "$@" 2>&1 || true
        wait "$SEC_PID" || true
    }
    CY() { printf "SELECT * FROM cypher('g', \$\$ %s \$\$) AS (v agtype);" "$1"; }
    KNN="SELECT id, dist FROM vecs ORDER BY emb <-> '[10, 20, 30, 40]' LIMIT 5;"
    T24_ADM=$(psess 15601 root 'Tenant-Root-1' \
        -c "CREATE ROLE dan WRITER DEPT 1 PASSWORD 'dan-pass-1';" -c "CREATE ROLE eve WRITER DEPT 2 PASSWORD 'eve-pass-2';" \
        -c "CREATE ROLE rex READER DEPT 2 PASSWORD 'rex-pass-2';" \
        -c "INSERT INTO t VALUES (601, 1, 1);" -c "INSERT INTO t VALUES (701, 1, 2);" \
        -c "UPDATE t SET name = 'dept-one-note' WHERE id = 601;" -c "UPDATE t SET name = 'dept-two-note' WHERE id = 701;" \
        -c "INSERT INTO vecs VALUES (501, '[1, 1, 1, 1]');" -c "SELECT 1;" -c "SELECT 42 ;")
    # `SELECT <integer>` answers the literal (it used to return table t's columns with zero rows)
    echo "$T24_ADM" | grep -q "?column?"
    echo "$T24_ADM" | grep -qE "^ +42$"
    [ "$(echo "$T24_ADM" | grep -c "(1 row)")" -eq 2 ]
    T24_DAN=$(psess 15602 dan 'dan-pass-1' -c "INSERT INTO vecs VALUES (601, '[10, 20, 30, 40]');" \
        -c "$(CY 'CREATE (:N {id: 601, val: 7})')" -c "$(CY 'CREATE (601)-[:KNOWS {w: 2}]->(602)')")
    if echo "$T24_DAN" | grep -q "ERROR"; then false; fi
    echo "$T24_DAN" | grep -q "601 |  602"
    # department 2 sees the shared vector and its own, never department 1's; it can neither overwrite department 1's
    # vector or vertex nor attach an edge to it, and department 1's subgraph does not exist for it
    T24_EVE=$(psess 15603 eve 'eve-pass-2' -c "INSERT INTO vecs VALUES (701, '[10, 20, 30, 41]');" -c "$KNN" \
        -c "INSERT INTO vecs VALUES (601, '[0, 0, 0, 0]');" \
        -c "$(CY 'MATCH (a {id: 601})-[:KNOWS*1..2]->(b) RETURN b')" \
        -c "$(CY 'MATCH p = shortestPath((a {id: 601})-[*]->(b {id: 602})) RETURN p')" \
        -c "$(CY 'CREATE (:N {id: 601, val: 9})')" -c "$(CY 'CREATE (601)-[:KNOWS {w: 1}]->(702)')" \
        -c "$(CY 'CREATE (701)-[:KNOWS {w: 1}]->(702)')" -c "SELECT * FROM graphrag('[10, 20, 30, 40]', 3, 1);")
    echo "$T24_EVE" | grep -q "^ 701 | 1$"
    echo "$T24_EVE" | grep -q "^ 501 | "
    if echo "$T24_EVE" | grep -q "^ 601 "; then false; fi
    if echo "$T24_EVE" | grep -q "602"; then false; fi
    echo "$T24_EVE" | grep -q "999999"
    [ "$(echo "$T24_EVE" | grep -c "ERROR:  access denied")" -eq 3 ]
    echo "$T24_EVE" | grep -q "dept-two-note"
    if echo "$T24_EVE" | grep -q "dept-one-note"; then false; fi
    # ...and the mirror image for department 1 (its own vector, path and row text; nothing of department 2)
    T24_DAN2=$(psess 15604 dan 'dan-pass-1' -c "$KNN" -c "$(CY 'MATCH (a {id: 601})-[:KNOWS*1..2]->(b) RETURN b')" \
        -c "$(CY 'MATCH (a {id: 701})-[:KNOWS*1..2]->(b) RETURN b')" \
        -c "$(CY 'MATCH p = shortestPath((a {id: 601})-[*]->(b {id: 602})) RETURN p')" -c "SELECT * FROM graphrag('[10, 20, 30, 40]', 3, 1);")
    echo "$T24_DAN2" | grep -q "^ 601 | 0$"
    if echo "$T24_DAN2" | grep -q "^ 701 "; then false; fi
    if echo "$T24_DAN2" | grep -q "702"; then false; fi
    echo "$T24_DAN2" | grep -q "601->602"
    echo "$T24_DAN2" | grep -q "dept-one-note"
    if echo "$T24_DAN2" | grep -q "dept-two-note"; then false; fi
    # a READER cannot write graph data through cypher() (the statement arrives as a SELECT)
    T24_REX=$(psess 15605 rex 'rex-pass-2' -c "$(CY 'CREATE (:N {id: 801, val: 1})')" -c "$KNN")
    echo "$T24_REX" | grep -q "ERROR:  access denied"
    echo "$T24_REX" | grep -q "^ 701 | 1$"
    # the ADMIN sees everything and can hand an item to another department; an edge stays with its creator
    T24_ADM2=$(psess 15606 root 'Tenant-Root-1' -c "$KNN" -c "ALTER VECTOR 601 DEPT 2;" -c "ALTER NODE 601 DEPT 0;")
    echo "$T24_ADM2" | grep -q "^ 601 | 0$"
    echo "$T24_ADM2" | grep -q "^ 701 | 1$"
    T24_EVE2=$(psess 15607 eve 'eve-pass-2' -c "$KNN" -c "$(CY 'MATCH (a {id: 601})-[:KNOWS*1..2]->(b) RETURN b')")
    echo "$T24_EVE2" | grep -q "^ 601 | 0$"
    if echo "$T24_EVE2" | grep -q "602"; then false; fi
    # on disk: owned data uses the department-carrying file formats, which the offline CLI reads unfiltered;
    # a store with no owned data keeps the older format byte for byte
    [ "$(xxd -l 4 -p "$TEN_DIR/कोषसदिशः")" = "55434556" ]
    [ "$(xxd -l 4 -p "$TEN_DIR/कोषआलेखः")" = "49505247" ]
    [ "$(xxd -l 4 -p "$VEC_TEST/कोषसदिशः")" = "54434556" ]
    [ "$(xxd -l 4 -p "$VEC_TEST/कोषआलेखः")" = "48505247" ]
    T24_CLI=$(YANTRA_STEPS=100000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf vknn 5 0 "10,20,30,40" 2>&1)
    echo "$T24_CLI" | grep -q "सदिशफलम् | 601 | 0"
    echo "$T24_CLI" | grep -q "सदिशफलम् | 701 | 1"
    echo "✓ Test 24: tenant boundary on vectors, graph vertices/edges, graphrag row text & cypher() write level verified!"

    # Test 25: weak-verifier listing, ALTER ROLE .. PASSWORD, and the per-address throttle for the last ADMIN
    T25_WEAK=$(YANTRA_STEPS=100000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-weak 2>&1)
    echo "$T25_WEAK" | grep -q "^root 64$"
    echo "$T25_WEAK" | grep -q "दुर्बलकूटाः | 1"
    psess 15610 root 'Tenant-Root-1' -c "ALTER ROLE root PASSWORD 'Tenant-Root-2';" -c "ALTER ROLE dan PASSWORD 'dan-new-pass-9';" >/dev/null
    YANTRA_STEPS=100000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-weak 2>&1 | grep -q "दुर्बलकूटाः | 0"
    psess 15611 dan 'dan-pass-1' -c "SELECT current_user;" | grep -q "FATAL:  access denied"
    psess 15612 dan 'dan-new-pass-9' -c "SELECT current_user;" | grep -q "dan"
    psess 15613 root 'Tenant-Root-1' -c "SELECT current_user;" | grep -q "FATAL:  access denied"
    # with a clock, failures against the last ADMIN are counted per client address: five from 10.0.0.1 lock
    # that address for 60 s while the administrator still gets in from another address and from the loopback
    YANTRA_STEPS=50000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-proxy-init "$(rand_secret)" >/dev/null 2>&1
    tsig() { YANTRA_STEPS=50000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-proxy-sign root "$1" "$2" 2>/dev/null | grep -E '^[A-Za-z0-9+/]{43}=$' | head -1; }
    root_from() {   # <port> <address> <seq> <password>
        local sig; sig=$(tsig "$2" "$3")
        run_sec_pg "$TEN_DIR" "$1" "$TEST_DIR/ten.log" "$TEST_DIR/ten.err"
        PGPASSWORD="$4" "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha sslmode=disable options='-c client_ip=$2 -c proxy_seq=$3 -c proxy_sig=$sig'" -c "SELECT current_user;" 2>&1 || true
        wait "$SEC_PID" || true
    }
    echo 1800000000 > "$TEN_DIR/.clock"
    for i in 1 2 3 4 5; do root_from $((15620 + i)) 10.0.0.1 $i wrong-password >/dev/null; done
    root_from 15626 10.0.0.1 6 'Tenant-Root-2' | grep -q "FATAL:  access denied"
    root_from 15627 10.0.0.2 7 'Tenant-Root-2' | grep -q "root"
    psess 15628 root 'Tenant-Root-2' -c "SELECT current_user;" | grep -q "root"
    echo 1800000059 > "$TEN_DIR/.clock"
    root_from 15629 10.0.0.1 8 'Tenant-Root-2' | grep -q "FATAL:  access denied"
    echo 1800000060 > "$TEN_DIR/.clock"
    root_from 15630 10.0.0.1 9 'Tenant-Root-2' | grep -q "root"
    # the offline unlock also clears the per-address table
    for i in 1 2 3 4 5; do root_from $((15630 + i)) 10.0.0.3 $((9 + i)) wrong-password >/dev/null; done
    root_from 15636 10.0.0.3 15 'Tenant-Root-2' | grep -q "FATAL:  access denied"
    YANTRA_STEPS=50000000 YANTRA_FILES="$TEN_DIR" sassembly-run build/kosha_t1.elf auth-unlock root 2>&1 | grep -q "भूमिकामोचनम् | 1"
    root_from 15637 10.0.0.3 16 'Tenant-Root-2' | grep -q "root"
    rm -f "$TEN_DIR/.clock"
    echo "✓ Test 25: auth-weak, ALTER ROLE .. PASSWORD & per-address throttle for the last ADMIN verified!"

    # Test 26: scripts/kosha-serve (entropy pool, clock, master key kept outside the data directory, audit anchor)
    LCH_DIR="$TEST_DIR/sec_launch"
    LCH_OUT="$TEST_DIR/launch_outside"
    mkdir -p "$LCH_DIR" "$LCH_OUT"
    YANTRA_STEPS=20000000 YANTRA_FILES="$LCH_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=50000000 YANTRA_FILES="$LCH_DIR" sassembly-run build/kosha_t1.elf tde-init "$(rand_secret)" >/dev/null 2>&1
    [ -s "$LCH_DIR/kosha_master.pem" ]
    YANTRA_STEPS=100000000 YANTRA_FILES="$LCH_DIR" sassembly-run build/kosha_t1.elf auth-init root 'Launch-Root-1' 64 2>&1 | grep -q "अधिकारप्रारम्भः | 1"
    mv "$LCH_DIR/kosha_master.pem" "$LCH_OUT/master.pem"
    launch() {   # <port> [extra kosha-serve args]; leaves LCH_PID
        local port="$1"; shift
        ./scripts/kosha-serve --data "$LCH_DIR" --port "$port" "$@" > "$TEST_DIR/launch.out" 2> "$TEST_DIR/launch.err" &
        LCH_PID=$!
        for _ in $(seq 1 150); do grep -q "socket: listening" "$TEST_DIR/launch.err" 2>/dev/null && break; kill -0 "$LCH_PID" 2>/dev/null || break; sleep 0.02; done
        sleep 0.12
    }
    lch_psql() { PGPASSWORD='Launch-Root-1' "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true; }
    launch 15640 --key-file "$LCH_OUT/master.pem" --anchor "$LCH_OUT/audit.anchor"
    # the key is handed to the machine through its input window: it is NOT in the data directory, even now
    [ -s "$LCH_DIR/.clock" ]
    [ ! -e "$LCH_DIR/kosha_master.pem" ]
    [ "$(wc -c < "$LCH_DIR/.entropy" | tr -d ' ')" -eq 64 ]
    lch_psql 15640 | grep -q "root"
    wait "$LCH_PID" || true
    # after the run: no key and no clock left in the data directory, and one head recorded outside it
    [ ! -e "$LCH_DIR/kosha_master.pem" ]
    [ ! -e "$LCH_DIR/.clock" ]
    [ "$(grep -cE '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$LCH_OUT/audit.anchor")" -eq 1 ]
    cp "$LCH_DIR/कोषसुरक्षालेखः" "$TEST_DIR/launch_audit.old"
    # the next start checks the log against that head, and records the new one afterwards; a copy of the key
    # left lying in the data directory (as releases before v0.9.5 staged it) is removed at start
    cp "$LCH_OUT/master.pem" "$LCH_DIR/kosha_master.pem"
    launch 15641 --key-file "$LCH_OUT/master.pem" --anchor "$LCH_OUT/audit.anchor"
    [ ! -e "$LCH_DIR/kosha_master.pem" ]
    grep -q "removed the copy of the master key" "$TEST_DIR/launch.out"
    lch_psql 15641 | grep -q "root"
    wait "$LCH_PID" || true
    grep -q "audit log matches the anchored head" "$TEST_DIR/launch.out"
    [ "$(grep -cE '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$LCH_OUT/audit.anchor")" -eq 2 ]
    # a rolled-back audit log (the older file put back) stops the launcher before it listens
    cp "$TEST_DIR/launch_audit.old" "$LCH_DIR/कोषसुरक्षालेखः"
    LCH_RC=0
    ./scripts/kosha-serve --data "$LCH_DIR" --port 15642 --key-file "$LCH_OUT/master.pem" --anchor "$LCH_OUT/audit.anchor" > "$TEST_DIR/launch.out" 2> "$TEST_DIR/launch.err" || LCH_RC=$?
    [ "$LCH_RC" -eq 3 ]
    grep -q "ALERT: the audit log does NOT match" "$TEST_DIR/launch.err"
    [ ! -e "$LCH_DIR/kosha_master.pem" ]
    # a data directory whose key lives elsewhere does not start without it
    LCH_RC=0
    ./scripts/kosha-serve --data "$LCH_DIR" --port 15643 > "$TEST_DIR/launch.out" 2> "$TEST_DIR/launch.err" || LCH_RC=$?
    [ "$LCH_RC" -eq 2 ]
    grep -q "pass --key-file" "$TEST_DIR/launch.err"
    echo "✓ Test 26: kosha-serve launcher (.entropy, .clock, master key never in the data directory, audit anchoring & rollback alert) verified!"

    # Test 27: start policy enforced by the server itself, --strict, --anchor-cmd, and stopping on a signal
    lcli() { env YANTRA_STEPS=400000000 YANTRA_FILES="$LCH_DIR" YANTRA_INPUT="$LCH_OUT/master.pem" YANTRA_INPUT_NAME=kosha_master.pem sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    direct_pg() {   # <port>: the server started WITHOUT the launcher (no clock file)
        : > "$TEST_DIR/pol.err"
        env YANTRA_STEPS=$SEC_STEPS YANTRA_INPUT="$LCH_OUT/master.pem" YANTRA_INPUT_NAME=kosha_master.pem yantra-run --files "$LCH_DIR" --record-events "$TEST_DIR/pol.log" --listen "127.0.0.1:$1" build/kosha_pg.elf > "$TEST_DIR/sec.out" 2> "$TEST_DIR/pol.err" &
        SEC_PID=$!
        for _ in $(seq 1 80); do grep -q "socket: listening" "$TEST_DIR/pol.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
    }
    lch_pw() { PGPASSWORD="$2" "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha sslmode=disable" -c "${3:-SELECT current_user;}" 2>&1 || true; }
    lcli auth-policy | grep -q "नीतिः | 0 | 0"
    direct_pg 15670; lch_pw 15670 'Launch-Root-1' | grep -q "root"; wait "$SEC_PID" || true
    lcli auth-policy 1 0 | grep -q "नीतिः | 1 | 0"
    # clock required: a server started without the launcher refuses every login, and says why
    direct_pg 15671; lch_pw 15671 'Launch-Root-1' | grep -q "server policy requires the host clock"; wait "$SEC_PID" || true
    launch 15672 --key-file "$LCH_OUT/master.pem" --anchor-cmd "cat >> '$LCH_OUT/remote.heads'"
    lch_pw 15672 'Launch-Root-1' | grep -q "root"
    wait "$LCH_PID" || true
    # --anchor-cmd received the new head (a copy that can live on another machine)
    [ "$(grep -cE '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$LCH_OUT/remote.heads")" -eq 1 ]
    # --strict also refuses password logins of roles below 4096 iterations, and the launcher names them
    launch 15673 --key-file "$LCH_OUT/master.pem" --strict
    grep -q "strict start policy recorded" "$TEST_DIR/launch.out"
    grep -q "WARNING: 1 role(s) still have a password verifier below 4096" "$TEST_DIR/launch.err"
    lch_pw 15673 'Launch-Root-1' | grep -q "refuses password verifiers below 4096 iterations"
    wait "$LCH_PID" || true
    lcli auth-policy | grep -q "नीतिः | 1 | 1"
    lcli auth-policy 1 0 >/dev/null
    launch 15674 --key-file "$LCH_OUT/master.pem"
    lch_pw 15674 'Launch-Root-1' "ALTER ROLE root PASSWORD 'Launch-Root-2';" >/dev/null
    wait "$LCH_PID" || true
    launch 15675 --key-file "$LCH_OUT/master.pem" --strict
    if grep -q "WARNING: .* role(s) still have" "$TEST_DIR/launch.err"; then false; fi
    lch_pw 15675 'Launch-Root-2' | grep -q "root"
    wait "$LCH_PID" || true
    # a damaged policy file fails closed (both rules on); setting it again repairs it
    printf 'damaged-policy-file-of-32-octets' > "$LCH_DIR/कोषनीतिः"
    lcli auth-policy | grep -q "नीतिः | 1 | 1"
    lcli auth-policy 0 0 | grep -q "नीतिः | 0 | 0"
    # a signal to the launcher stops the server at once (no server left listening, no clock left behind)
    launch 15676 --key-file "$LCH_OUT/master.pem"
    kill "$LCH_PID"; wait "$LCH_PID" 2>/dev/null || true
    sleep 0.3
    if pgrep -f "listen 127.0.0.1:15676" >/dev/null; then false; fi
    [ ! -e "$LCH_DIR/.clock" ]
    echo "✓ Test 27: server-enforced start policy (clock required, weak verifiers refused, fails closed), --strict, --anchor-cmd & signal stop verified!"

    # Test 28: Ed25519 (RFC 8032) keys: the catalog keeps only the public key
    ED_VEC="$TEST_DIR/ed_vectors"
    PYTHONDONTWRITEBYTECODE=1 python3 tools/ed25519/gen.py "$ED_VEC.gen.t1" >/dev/null
    cmp -s "$ED_VEC.gen.t1" src/ed25519.t1
    PYTHONDONTWRITEBYTECODE=1 python3 tools/ed25519/mktest.py "$ED_VEC.t1" all >/dev/null
    sassembly-build --entry वक्रपरीक्षा मुख्यम् -o "$ED_VEC.elf" src/ed25519.t1 "$ED_VEC.t1" >/dev/null 2>&1
    ED_RUN=$(YANTRA_STEPS=4000000000 sassembly-run "$ED_VEC.elf" 2>/dev/null)
    [ "$(echo "$ED_RUN" | grep -c ' PASS$')" -eq 36 ]
    if echo "$ED_RUN" | grep -q "FAIL"; then false; fi
    ED_DIR="$TEST_DIR/sec_ed"
    mkdir -p "$ED_DIR"
    ecli() { YANTRA_STEPS=400000000 YANTRA_FILES="$ED_DIR" sassembly-run build/kosha_t1.elf "$@" 2>/dev/null; }
    ecli >/dev/null
    ecli auth-init root 'Ed-Root-1' 64 | grep -q "अधिकारप्रारम्भः | 1"
    ecli keygen-ed edbot "$(rand_secret)" 2 1 | grep -q "कुञ्जीनिर्माणम् | 32769"
    ecli keygen hbot "$(rand_secret)" 1 1 | grep -q "कुञ्जीनिर्माणम् | 1"
    # each .pem holds a 2-octet version and a 32-octet secret (for edbot: the private seed, which the
    # server never receives; its catalog entry is the public key derived from it)
    pem_secret() { grep -v -- '-----' "$1" | base64 -d | xxd -p -c 64 | cut -c5-68; }
    [ "$(pem_secret "$ED_DIR/edbot.pem" | tr -d '\n' | wc -c | tr -d ' ')" -eq 64 ]
    ed_tok() { ecli auth-token "$1" "$2" "$3" | grep -E '^KOSHA-(PEM|EDS)-V1:' | head -1; }
    ed_try() {   # <port> <user> <token>
        run_sec_pg "$ED_DIR" "$1" "$TEST_DIR/ed.log" "$TEST_DIR/ed.err"
        PGPASSWORD="$3" "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=$2 dbname=kosha sslmode=disable" -c "SELECT current_user;" 2>&1 || true
        wait "$SEC_PID" || true
    }
    ED_T1=$(ed_tok edbot.pem edbot 1700000000000001)
    echo "$ED_T1" | grep -q "^KOSHA-EDS-V1:32769:1700000000000001:"
    ed_try 15677 edbot "$ED_T1" | grep -q "edbot"
    # single use; a shared-key token is refused for an Ed25519 role; a damaged or oversized signature is
    # refused without stopping the server abnormally; the role still works afterwards
    ed_try 15678 edbot "$ED_T1" | grep -q "FATAL:  access denied"
    ed_try 15679 edbot "$(ed_tok hbot.pem edbot 1700000000000002)" | grep -q "FATAL:  access denied"
    ED_T3=$(ed_tok edbot.pem edbot 1700000000000003)
    ed_try 15680 edbot "${ED_T3%????}AAA=" | grep -q "FATAL:  access denied"
    if grep -q "did not reach a successful finisher" "$TEST_DIR/ed.err"; then false; fi
    ed_try 15681 edbot "KOSHA-EDS-V1:32769:1700000000000004:$(head -c 150 /dev/urandom | base64 | tr -d '\n')" | grep -q "FATAL:  access denied"
    if grep -q "did not reach a successful finisher" "$TEST_DIR/ed.err"; then false; fi
    ed_try 15682 hbot "$(ed_tok hbot.pem hbot 1700000000000005)" | grep -q "hbot"
    run_sec_pg "$ED_DIR" 15683 "$TEST_DIR/ed.log" "$TEST_DIR/ed.err"
    ./scripts/kosha-psql --key edbot.pem --data "$ED_DIR" -h 127.0.0.1 -p 15683 -U edbot -d kosha -c "SELECT current_user;" 2>&1 | grep -q "edbot"
    wait "$SEC_PID" || true
    # rotation: a new key pair revokes the old .pem
    cp "$ED_DIR/edbot.pem" "$ED_DIR/edbot_old.pem"
    ecli keygen-ed edbot "$(rand_secret)" 2 1 | grep -q "कुञ्जीनिर्माणम् | 32770"
    ed_try 15684 edbot "$(ed_tok edbot_old.pem edbot 1900000000000006)" | grep -q "FATAL:  access denied"
    ed_try 15685 edbot "$(ed_tok edbot.pem edbot 1900000000000007)" | grep -q "edbot"
    ecli audit-verify | grep -q "लेखपरीक्षा | 1 "
    echo "✓ Test 28: Ed25519 keys (36 RFC 8032 / SHA-512 checks, public key only in the catalog, single-use signed tokens, rotation) verified!"

    # Test 29: scripts/kosha-front (TLS, queueing of simultaneous clients, signed client addresses)
    FR_TLS="$TEST_DIR/front_tls"
    ./scripts/kosha-front --make-cert "$FR_TLS" >/dev/null
    [ -s "$FR_TLS/kosha-front.crt" ]
    [ -s "$FR_TLS/kosha-front.key" ]
    ecli auth-proxy-init "$(rand_secret)" >/dev/null
    run_sec_pg "$ED_DIR" 15686 "$TEST_DIR/ed.log" "$TEST_DIR/ed.err"
    PGPASSWORD='Ed-Root-1' "$PG_BIN/psql" "host=127.0.0.1 port=15686 user=root dbname=kosha sslmode=disable" \
        -c "CREATE RINGFENCE RULE 10 root 127.0.0.1/32 SCRAM;" -c "CREATE RINGFENCE RULE 99 all 0.0.0.0/0 DENY;" >/dev/null 2>&1
    wait "$SEC_PID" || true
    front_up() {   # <server port> <front port> [extra kosha-serve args]; leaves FR_PID
        local sport="$1" fport="$2"; shift 2
        ./scripts/kosha-serve --data "$ED_DIR" --port "$sport" --front "127.0.0.1:$fport" --tls-cert "$FR_TLS/kosha-front.crt" --tls-key "$FR_TLS/kosha-front.key" "$@" > "$TEST_DIR/front.out" 2> "$TEST_DIR/front.err" &
        FR_PID=$!
        for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/front.err" 2>/dev/null && grep -q "socket: listening" "$TEST_DIR/front.err" 2>/dev/null && break; sleep 0.05; done
        sleep 0.15
    }
    front_down() { kill "$FR_PID" 2>/dev/null || true; wait "$FR_PID" 2>/dev/null || true; sleep 0.2; }
    fq() {   # <front port> <extra conninfo> <sql>
        PGPASSWORD='Ed-Root-1' PGCONNECT_TIMEOUT=60 "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha $2" -Atc "$3" 2>&1 || true
    }
    front_up 15687 15688 --sign-address
    # TLS three ways: SSLRequest upgrade, certificate verification, and PostgreSQL 17 direct TLS; SCRAM
    # runs inside it (the client then sends the "y,," channel-binding header, which the server accepts)
    [ "$(fq 15688 "sslmode=require" "SELECT 41;")" = "41" ]
    [ "$(fq 15688 "sslmode=verify-full sslrootcert=$FR_TLS/kosha-front.crt" "SELECT 42;")" = "42" ]
    [ "$(fq 15688 "sslmode=require sslnegotiation=direct" "SELECT 43;")" = "43" ]
    # the ringfence saw 127.0.0.1 signed by the front end; an address claimed by the client itself is dropped
    [ "$(fq 15688 "sslmode=require options='-c client_ip=10.9.9.9'" "SELECT 44;")" = "44" ]
    # six clients at the same moment: all are served, one session at a time
    FR_PIDS=""
    for i in 1 2 3 4 5 6; do ( fq 15688 "sslmode=require" "SELECT $((50 + i));" > "$TEST_DIR/front.c$i" ) & FR_PIDS="$FR_PIDS $!"; done
    wait $FR_PIDS
    for i in 1 2 3 4 5 6; do [ "$(cat "$TEST_DIR/front.c$i")" = "$((50 + i))" ]; done
    front_down
    if pgrep -f "listen 127.0.0.1:15687" >/dev/null; then false; fi
    # --require-tls: a plain-text client is turned away by the front end
    front_up 15689 15690 --require-tls
    fq 15690 "sslmode=disable" "SELECT 45;" | grep -q "accepts TLS connections only"
    [ "$(fq 15690 "sslmode=require" "SELECT 46;")" = "46" ]
    front_down
    # a public listener without address signing is refused: every remote client would look like 127.0.0.1
    FR_ERR=$(./scripts/kosha-front --listen 0.0.0.0:15691 2>&1 || true)
    echo "$FR_ERR" | grep -q "needs --sign-address"
    echo "✓ Test 29: kosha-front (TLS upgrade, verify-full & direct TLS, SCRAM over TLS, 6 queued clients, signed client address, TLS-only mode) verified!"

    # Release labels: everything that names the current release agrees with the file VERSION
    KOSHA_VERSION="$(cat VERSION)"
    # (since the README became a landing page, the long heading is in docs/reference.md)
    grep -q "<b>KoshaDB v$KOSHA_VERSION</b>" README.md
    grep -q "^# कोषDB (KoshaDB) v$KOSHA_VERSION " docs/reference.md
    grep -q "^## \[v$KOSHA_VERSION\] " CHANGELOG.md
    if grep -n "KoshaDB) v[0-9]" Makefile scripts/* tests/*.sh; then false; fi
fi

# 30. Row pool beyond 4,096 rows: 64 pages x 512 slots, manifest format 2 (v0.9.23: the CLI places a row on page
#     id mod 64, as the server does since v0.9.21; up to v0.9.22 on id mod 8, then the overflow pages 8..63)
BIG_DIR="$TEST_DIR/pool_big"
EDGE_DIR="$TEST_DIR/pool_edge"
SMALL_DIR="$TEST_DIR/pool_small"
mkdir -p "$BIG_DIR" "$EDGE_DIR" "$SMALL_DIR"
# pool_has <dir> <pattern> <command...>: run one CLI command, keep its output in a file, look for the pattern
pool_has() {
    local dir="$1" pat="$2"; shift 2
    YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$TEST_DIR/pool.cli" 2>&1 || true
    grep -q "$pat" "$TEST_DIR/pool.cli"
}
pool_keys() { pool_has "$1" "वृक्षकुञ्ज्यः" status; sed -n 's/.*वृक्षकुञ्ज्यः \([0-9]*\) .*/\1/p' "$TEST_DIR/pool.cli"; }
# 6,000 rows in one bulk transaction: 93 or 94 rows on each of the 64 pages
pool_has "$BIG_DIR" "निवेशाः 6000 | अन्वेषणानि 20000 | योगफलम् 1091630000 | लिखितपृष्ठानि 64" bench-ops 6000
[ -f "$BIG_DIR/कोषपृष्ठम्८" ]
[ -f "$BIG_DIR/कोषपृष्ठम्६३" ]
[ "$(wc -c < "$BIG_DIR/कोषपृष्ठम्४७" | tr -d ' ')" -eq 3800 ]
[ "$(xxd -p -l 4 "$BIG_DIR/कोषसूची")" = "49534f4b" ]
# a fresh process re-reads everything through manifest format 2
pool_has "$BIG_DIR" "वृक्षकुञ्ज्यः 6000 " status
pool_has "$BIG_DIR" "पङ्क्तिगणः 6000 | योगफलम् 330045000" select 0
pool_has "$BIG_DIR" "वृक्षप्राप्तम् 4100 | पृष्ठम् 4 | मानम् 71500 " find 4100
pool_has "$BIG_DIR" "वृक्षप्राप्तम् 5999 | पृष्ठम् 47 | मानम् 99985 " find 5999
pool_has "$BIG_DIR" "परासगणः 11 | योगफलम् 1099175" range 5990 6005
# a later single-row transaction lands on its page (9001 mod 64 = 41), writes that page only and survives a restart
pool_has "$BIG_DIR" "निवेशःसफलः 9001 | लिखितपृष्ठानि 1" insert 9001 4242 3
pool_has "$BIG_DIR" "वृक्षप्राप्तम् 9001 | पृष्ठम् 41 | मानम् 4242 " find 9001
pool_has "$BIG_DIR" "वृक्षकुञ्ज्यः 6001 " status
if [ -n "$PG_BIN" ]; then
    pool_psql() {  # pool_psql <dir> <port> <statement>...
        local dir="$1" port="$2"; shift 2
        local args=() s
        for s in "$@"; do args+=(-c "$s"); done
        : > "$TEST_DIR/pool.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/pool.log" --listen "127.0.0.1:$port" build/kosha_pg.elf > "$TEST_DIR/pool.out" 2> "$TEST_DIR/pool.err" &
        local pid=$!
        for _ in $(seq 1 100); do
            if grep -q "socket: listening" "$TEST_DIR/pool.err" 2>/dev/null; then break; fi
            sleep 0.05
        done
        "$PG_BIN/psql" "host=127.0.0.1 port=$port user=paramtatv dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    # the pgwire server loads all 64 pages, reads and changes rows on pages above 7
    POOL_PG=$(pool_psql "$BIG_DIR" 15650 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 5999;" \
        "INSERT INTO t VALUES (7001, 777, 3);" "UPDATE t SET val1 = 123456 WHERE id = 5999;" "DELETE FROM t WHERE id = 5000;" \
        "SELECT * FROM t WHERE id = 5999;" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$POOL_PG" | grep -qx "6001|330049242"
    echo "$POOL_PG" | grep -qx "5999|99985|5"
    echo "$POOL_PG" | grep -qx "5999|123456|5"
    echo "$POOL_PG" | grep -qx "6001|329988490"
    POOL_PG2=$(pool_psql "$BIG_DIR" 15651 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 7001;" "SELECT * FROM t WHERE id = 5000;")
    echo "$POOL_PG2" | grep -qx "6001|329988490"
    echo "$POOL_PG2" | grep -qx "7001|777|3"
    if echo "$POOL_PG2" | grep -q "^5000|"; then false; fi
    # the CLI engine reads what the server wrote: same rows, the new one on its page (v0.9.21: id mod 64 = 25)
    [ "$(xxd -p -l 4 "$BIG_DIR/कोषसूची")" = "49534f4b" ]
    pool_has "$BIG_DIR" "पङ्क्तिगणः 6001 | योगफलम् 329988490" select 0
    pool_has "$BIG_DIR" "वृक्षप्राप्तम् 7001 | पृष्ठम् 25 | मानम् 777 " find 7001
    # a directory of the v0.9.22 CLI (tests/fixtures/rows8_v0922.tgz: 67 rows, all on pages 0..7, old manifest
    # format); one INSERT over psql opens a page above 7 (the server places a row on page id mod 64, 5001 mod 64 = 9)
    tar -C "$EDGE_DIR" -xzf tests/fixtures/rows8_v0922.tgz
    [ "$(xxd -p -l 4 "$EDGE_DIR/कोषसूची")" = "48534f4b" ]
    [ ! -e "$EDGE_DIR/कोषपृष्ठम्८" ]
    POOL_EDGE=$(pool_psql "$EDGE_DIR" 15652 "SELECT COUNT(*), SUM(val1) FROM t;" "INSERT INTO t VALUES (5001, 11, 2);" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$POOL_EDGE" | grep -qx "67|90316"
    echo "$POOL_EDGE" | grep -qx "68|90327"
    [ "$(xxd -p -l 4 "$EDGE_DIR/कोषसूची")" = "49534f4b" ]
    [ "$(wc -c < "$EDGE_DIR/कोषपृष्ठम्९" | tr -d ' ')" -eq 80 ]
    POOL_EDGE2=$(pool_psql "$EDGE_DIR" 15653 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 5001;")
    echo "$POOL_EDGE2" | grep -qx "5001|11|2"
    pool_has "$EDGE_DIR" "वृक्षप्राप्तम् 5001 | पृष्ठम् 9 | मानम् 11 " find 5001
    pool_has "$EDGE_DIR" "वृक्षकुञ्ज्यः 68 " status
    # at the limit (64 x 512 = 32,768 rows) an INSERT is refused with an error, not dropped; a freed slot is reused
    FULL_DIR="$TEST_DIR/pool_full"
    mkdir -p "$FULL_DIR"
    pool_has "$FULL_DIR" "निवेशाः 32768 | अन्वेषणानि 20000 | योगफलम् 4887667280 | लिखितपृष्ठानि 64" bench-ops 32768
    [ -f "$FULL_DIR/कोषपृष्ठम्६३" ]
    pool_has "$FULL_DIR" "कोषःपूर्णः 40001" insert 40001 1 1
    POOL_FULL=$(pool_psql "$FULL_DIR" 15654 "SELECT COUNT(*), SUM(val1) FROM t;" "INSERT INTO t VALUES (50000, 1, 1);" "SELECT COUNT(*), SUM(val1) FROM t;" \
        "DELETE FROM t WHERE id = 7;" "INSERT INTO t VALUES (50000, 1, 1);" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$POOL_FULL" | grep -q "ERROR:  row pool full"
    [ "$(echo "$POOL_FULL" | grep -cx "32768|8380989440")" -eq 2 ]
    echo "$POOL_FULL" | grep -qx "32768|8380979336"
    pool_has "$FULL_DIR" "वृक्षकुञ्ज्यः 32768 " status
fi
# ARIES recovery with overflow pages present: one committed insert is redone, one open transaction undone
BIG_BEFORE=$(pool_keys "$BIG_DIR")
pool_has "$BIG_DIR" "दुर्घटनाप्रयोगः" crash-sim
pool_has "$BIG_DIR" "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 " recover
[ "$(pool_keys "$BIG_DIR")" -eq $((BIG_BEFORE + 1)) ]
pool_has "$BIG_DIR" "वृक्षप्राप्तम् 4100 | पृष्ठम् 4 | मानम् 71500 " find 4100
[ "$(xxd -p -l 4 "$BIG_DIR/कोषसूची")" = "49534f4b" ]
# a directory with rows on pages 0..7 only (the v0.9.22 CLI's) keeps the old manifest format and no page file
# above 7 while the rows written stay there (64 mod 64 = 0)
tar -C "$SMALL_DIR" -xzf tests/fixtures/rows8_v0922.tgz
pool_has "$SMALL_DIR" "निवेशःसफलः 64 " insert 64 5 1
pool_has "$SMALL_DIR" "वृक्षप्राप्तम् 64 | पृष्ठम् 0 | मानम् 5 " find 64
[ "$(xxd -p -l 4 "$SMALL_DIR/कोषसूची")" = "48534f4b" ]
[ ! -e "$SMALL_DIR/कोषपृष्ठम्८" ]
# more than 127 write commands on one database: every row stays visible (the transaction-status table and
# the manifest buffer grow on demand; before v0.9.5 rows written by transaction 128 and later were lost)
TXN_DIR="$TEST_DIR/pool_txn"
mkdir -p "$TXN_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$TXN_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
TXN_BASE=$(pool_keys "$TXN_DIR")
for i in $(seq 1 200); do YANTRA_STEPS=20000000 YANTRA_FILES="$TXN_DIR" sassembly-run build/kosha_t1.elf insert $((7000 + i)) "$i" 1 >/dev/null 2>&1; done
[ "$(pool_keys "$TXN_DIR")" -eq $((TXN_BASE + 200)) ]
pool_has "$TXN_DIR" "पङ्क्तिगणः $((TXN_BASE + 200)) " select 0
[ "$(wc -c < "$TXN_DIR/कोषसूची" | tr -d ' ')" -gt 1280 ]
if [ -n "$PG_BIN" ]; then
    : > "$TEST_DIR/pool.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$TXN_DIR" --record-events "$TEST_DIR/pool.log" --listen "127.0.0.1:15655" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/pool.err" &
    TXN_PID=$!
    for _ in $(seq 1 80); do grep -q "socket: listening" "$TEST_DIR/pool.err" 2>/dev/null && break; sleep 0.02; done
    sleep 0.12
    TXN_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=15655 user=x dbname=kosha sslmode=disable" -Atc "SELECT COUNT(*), SUM(val1) FROM t;" -c "INSERT INTO t VALUES (7999, 5, 1);" -c "SELECT COUNT(*), SUM(val1) FROM t;" 2>&1 || true)
    wait "$TXN_PID" || true
    echo "$TXN_OUT" | grep -q "^$((TXN_BASE + 200))|"
    echo "$TXN_OUT" | grep -q "^$((TXN_BASE + 201))|"
    [ "$(pool_keys "$TXN_DIR")" -eq $((TXN_BASE + 201)) ]
fi
echo "✓ Test 30: 64-page row pool (6,000+ rows on page id mod 64, manifest format 2, pgwire read/write, ARIES, full-pool error, a v0.9.22 directory keeping the old format & 200+ write transactions) verified!"
. tests/groups/sessions.sh
. tests/groups/hardening.sh
. tests/groups/tde.sh
. tests/groups/tde2.sh
. tests/groups/limits.sh
. tests/groups/tls.sh

. tests/groups/tables.sh
. tests/groups/strict.sh
. tests/groups/dyn.sh
. tests/groups/crash.sh
. tests/groups/tfixes.sh
. tests/groups/merge.sh
. tests/groups/proto.sh
. tests/groups/tls2.sh
. tests/groups/tls3.sh
. tests/groups/dyn2.sh
. tests/groups/dyn3.sh
. tests/groups/image.sh
. tests/groups/crash2.sh
. tests/groups/lazy2.sh
. tests/groups/lint.sh
. tests/groups/sessions2.sh
. tests/groups/sessions3.sh
. tests/groups/durable3.sh
. tests/groups/proto3.sh
. tests/groups/perf3.sh
. tests/groups/verify3.sh
. tests/groups/a10_sessions.sh
. tests/groups/b10_correct.sh
. tests/groups/c10_tls.sh
. tests/groups/f10_proto.sh
. tests/groups/p10_perf.sh
. tests/groups/d10_dyn.sh
. tests/groups/e11_proto.sh
. tests/groups/x11_sessions.sh
. tests/groups/s11_names.sh
. tests/groups/r13_roles.sh
. tests/groups/d14_durable.sh
. tests/groups/f16_front.sh
. tests/groups/m22_move.sh
. tests/groups/l24_look.sh
. tests/groups/j25_journal.sh
. tests/groups/b26_batch.sh
. tests/groups/c27_current.sh

echo ""
echo "ALL 76 KOSHADB v$(cat VERSION) SECURITY + SCRAM + PEM + RINGFENCE + RELATIONAL + VECTOR + GRAPH TESTS PASSED!"
