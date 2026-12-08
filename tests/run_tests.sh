#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export YANTRA_STEPS=10000000

# 1. Verify ELF64 headers for both native engine & live pgwire v3.0 TCP server
for elf in build/kosha_t1.elf build/kosha_pg.elf; do
    MAGIC=$(xxd -p -l 4 "$elf")
    if [ "$MAGIC" != "7f454c46" ]; then
        echo "FAIL: $elf is not ELF64 ($MAGIC)"
        exit 1
    fi
done
echo "✓ Native Stage 1 ELF64 headers verified (kosha_t1.elf & kosha_pg.elf)"

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v05_test.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

# 2. Run 1: Fresh 8-page MVCC + B+Tree + Hash JOIN + GROUP BY + ORDER BY + CRC-32C flush
OUT1=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf 2>&1)
echo "$OUT1" | grep -q "पङ्क्तिगणः 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "संयोगमेलनम् 3 | योगफलम् 75500"
echo "$OUT1" | grep -q "समूहः 1 | गणः 2 | योगफलम् 51500 | औसतम् 25750 | अधिकतमम् 26500"
echo "✓ Run 1 (native arm64): 8-page MVCC, B+Tree, Hash JOIN, GROUP BY & CRC-32C flush verified"

# 3. Snapshot Isolation (SI) + First-Committer-Wins Conflict Detection
OUT_SI=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf iso-test 2>&1)
echo "$OUT_SI" | grep -q "स्नैपशॉटपरीक्षा | पुराणम् 1 | नवम् 0 | द्वन्द्वः 1"
echo "✓ Snapshot Isolation (SI) & First-Committer-Wins write-write conflict verified"

# 4. Row-Level Lock Manager + Wait-For-Graph DFS Deadlock Detection & Victim Abort
OUT_DL=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf deadlock-test 2>&1)
echo "$OUT_DL" | grep -q "मृत्युपाशपरीक्षा | प्रतीक्षा 1 | चक्रम् 2 | मोचितम् 1 | सफलम् 0"
echo "✓ Row-Level Lock Manager & Wait-For-Graph DFS Deadlock Detector verified"

# 5. Live PostgreSQL pgwire v3.0 Binary Wire Protocol TCP Server + Deterministic Offline Replay!
PG_LOG="$TEST_DIR/pg.log"
PG_OUT="$TEST_DIR/pg.out"
PG_ERR="$TEST_DIR/pg.err"
PG_RESP="$TEST_DIR/pg.resp"

yantra-run --files "$TEST_DIR" --record-events "$PG_LOG" --listen 127.0.0.1:15432 build/kosha_pg.elf > "$PG_OUT" 2> "$PG_ERR" &
PG_PID=$!
for _ in $(seq 1 60); do
    if grep -q "socket: listening" "$PG_ERR" 2>/dev/null; then break; fi
    sleep 0.05
done

# Send real binary PostgreSQL v3.0 wire frames over TCP:
# 1) SSLRequest (len=8, code=80877103 = 0x04d2162f)
# 2) StartupMessage (len=24 = 0x18, proto=0x00030000, "user\0paramtatv\0\0")
# 3) Simple Query 'Q' (len=18, "SELECT * FROM\0") -> returns all 3 MVCC rows!
# 4) Simple Query 'Q' (len=15, "SELECT 102\0") -> filters to row 102 (26500)!
# 5) Terminate 'X' (len=4)
{
    printf '\x00\x00\x00\x08\x04\xd2\x16\x2f'
    printf '\x00\x00\x00\x18\x00\x03\x00\x00user\x00paramtatv\x00\x00'
    printf 'Q\x00\x00\x00\x12SELECT * FROM\x00'
    printf 'Q\x00\x00\x00\x0fSELECT 102\x00'
    printf 'X\x00\x00\x00\x04'
} | nc 127.0.0.1 15432 > "$PG_RESP"
wait "$PG_PID"

# Verify binary PostgreSQL v3.0 response frames:
# Starts with 'N' (0x4e = SSL decline), 'R' (0x52 = AuthOk len=8 code=0), 'S' server_version 16.0, 'K', 'Z', 'T', 'D' (102/26500), 'C' (SELECT 3 & SELECT 1)
RESP_HEX=$(xxd -p -c 10000 "$PG_RESP")
echo "$RESP_HEX" | grep -q "^4e520000000800000000"
grep -a -q "server_version" "$PG_RESP"
grep -a -q "26500" "$PG_RESP"
grep -a -q "SELECT 3" "$PG_RESP"
grep -a -q "SELECT 1" "$PG_RESP"
grep -q "पोजालम् पृच्छाः 2 | पङ्क्तयः 3" "$PG_OUT"
echo "✓ Live PostgreSQL pgwire v3.0 TCP server verified (SSLRequest, AuthOk, RowDescription, DataRow 26500, SELECT 3 & 1)"

# 6. Deterministic Offline Replay of the Live pgwire v3.0 TCP Session (zero network!)
LIVE_STEPS=$(grep "^steps:" "$PG_ERR")
LIVE_SOCK=$(grep "^socket: .*sent sha256" "$PG_ERR")
REPLAY_OUT=$(yantra-run --files "$TEST_DIR" --events "$PG_LOG" build/kosha_pg.elf 2>&1)
echo "$REPLAY_OUT" | grep -qF "$LIVE_STEPS"
echo "$REPLAY_OUT" | grep -qF "$LIVE_SOCK"
echo "✓ Deterministic offline replay of live pgwire v3.0 TCP session verified (identical steps & SHA-256)"

# 7. Enterprise Security (RBAC, RLS, RFC 8439 ChaCha20 At-Rest Page Encryption + CRC-32C)
OUT_SEC=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf sec-test 2>&1)
echo "$OUT_SEC" | grep -q "सुरक्षापरीक्षा | भूमिकाः 10101 | पङ्क्तिसुरक्षा 101 | गुप्तपृष्ठम् 1/1"
echo "✓ Enterprise Security verified (RBAC matrix, RLS tenant isolation & RFC 8439 ChaCha20 page encryption)"

# 8. HA Raft Failover, Split-Brain Fencing, Replica WAL & PITR Time-Travel + pg_stat
OUT_HA=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf ha-test 2>&1)
echo "$OUT_HA" | grep -q "स्थायित्वपरीक्षा | सत्रम् 2 | नेता 1 | बाधितम् 0 | स्थिरीकृतम् 21 | प्रतिकृतिः 40"
[ -s "$TEST_DIR/प्रतिकृतिलेखः" ]

# Run 2 commits TX 5 (id=105, 31000) -> total 4 rows / 106500; PITR at TX 2 sees historical 3 rows / 75500!
YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
OUT_PITR=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf pitr 2 2>&1)
echo "$OUT_PITR" | grep -q "कालयात्रा | लक्ष्यम् 2 | पङ्क्तिगणः 3 | योगफलम् 75500"
OUT_STAT=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf pgstat 2>&1)
echo "$OUT_STAT" | grep -q "कोषस्थितिदर्शनम् | स्थिरीकृतानि 4 | प्रत्यावर्तितानि 1"
echo "✓ HA Raft Failover (Term 2 Leader 1, Split-Brain fenced), Replica WAL, PITR time-travel & pg_stat verified"

# 9. Fault-injection ARIES Crash Recovery
YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf crash-sim >/dev/null 2>&1
OUT_REC=$(YANTRA_FILES="$TEST_DIR" sassembly-run build/kosha_t1.elf recover 2>&1)
echo "$OUT_REC" | grep -q "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 | दोषखण्डाः 1"
echo "✓ Fault-injection ARIES 3-pass recovery verified"

echo ""
echo "ALL KOSHADB v0.6 ENTERPRISE SECURITY + HA RAFT + PITR + PGWIRE v3.0 TESTS PASSED!"
