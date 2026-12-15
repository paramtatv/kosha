# Test group "limits" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 15730-15759).
# 1. Transaction ids are reused: once the next id has passed 1,023 the engine freezes the table at the next
#    write (rows rewritten under the permanent id 1, dead rows removed, counting restarts at 2).
# 2. The WAL staging area grows from 128 to 1,024 records and checkpoints instead of dropping a record;
#    recovery reads all of them (it used to read 73 and silently ignore a longer file).

LIM_DIR="$TEST_DIR/lim_freeze"
mkdir -p "$LIM_DIR"
# lim_run <dir> <command...>: one CLI command; output kept in $TEST_DIR/lim.out
lim_run() {
    local dir="$1"; shift
    YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$TEST_DIR/lim.out" 2>&1 || true
}
lim_has() { local dir="$1" pat="$2"; shift 2; lim_run "$dir" "$@"; grep -q "$pat" "$TEST_DIR/lim.out"; }
lim_sum() { lim_run "$1" select 0; grep "पङ्क्तिगणः" "$TEST_DIR/lim.out"; }
lim_next() { lim_run "$1" txn; sed -n 's/^लेनस्थितिः | \([0-9]*\) .*/\1/p' "$TEST_DIR/lim.out"; }
lim_size() { wc -c < "$1" | tr -d ' '; }
# rows stored in all page files of a directory (live or dead), and how many of them are not created by id 1
lim_rows() {
    python3 - "$1" "$2" <<'PY'
import glob, struct, sys
total = other = 0
for f in glob.glob(sys.argv[1] + '/कोषपृष्ठम्*'):
    d = open(f, 'rb').read()
    n = struct.unpack_from('<Q', d, 16)[0]
    total += n
    for i in range(n):
        k, cx, dx = struct.unpack_from('<3Q', d, 32 + 40 * i)
        if cx != 1 or dx != 0:
            other += 1
print(total if sys.argv[2] == 'total' else other)
PY
}
# set the state of one transaction id in a manifest and re-seal it (Castagnoli CRC-32C over all but the last word)
lim_state() {
    python3 - "$1" "$2" "$3" <<'PY'
import struct, sys
def crc32c(b):
    c = 0xFFFFFFFF
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ (0x82F63B78 if c & 1 else 0)
    return c ^ 0xFFFFFFFF
d = bytearray(open(sys.argv[1], 'rb').read())
assert struct.unpack_from('<Q', d, len(d) - 8)[0] == crc32c(bytes(d[:-8]))
struct.pack_into('<Q', d, 40 + 8 * int(sys.argv[2]), int(sys.argv[3]))
struct.pack_into('<Q', d, len(d) - 8, crc32c(bytes(d[:-8])))
open(sys.argv[1], 'wb').write(d)
PY
}

# --- 1a. the counter climbs to the threshold; nothing happens before it
lim_has "$LIM_DIR" "निवेशाः 300 " bench-ops 300
lim_has "$LIM_DIR" "निवेशःसफलः 9001" insert 9001 11 1
lim_has "$LIM_DIR" "निवेशःसफलः 9002" insert 9002 22 1
lim_has "$LIM_DIR" "निवेशःसफलः 9003" insert 9003 33 2
LIM_DEL1=$(lim_next "$LIM_DIR")                               # id of the transaction that deletes 9002
lim_has "$LIM_DIR" "उन्मूलनम्सफलम् 9002" delete 9002
lim_has "$LIM_DIR" "संशोधनम्सफलम् 9003" update 9003 777
LIM_N=$(lim_next "$LIM_DIR")
lim_has "$LIM_DIR" "^लेनस्थितिः | 1020 | 16384" txn $((1020 - LIM_N))
for i in 1 2 3 4; do lim_has "$LIM_DIR" "निवेशःसफलः $((9100 + i))" insert $((9100 + i)) "$i" 2; done
[ "$(lim_next "$LIM_DIR")" -eq 1024 ]
# v0.9.23: the CLI puts the first rows (101..103) on pages 37..39, so the manifest has the format-2 word (8 octets)
[ "$(lim_size "$LIM_DIR/कोषसूची")" -eq 8248 ]
LIM_BEFORE=$(lim_sum "$LIM_DIR")
[ "$(lim_rows "$LIM_DIR" total)" -gt "$(echo "$LIM_BEFORE" | sed 's/पङ्क्तिगणः \([0-9]*\) .*/\1/')" ]   # dead versions still stored
[ "$(lim_rows "$LIM_DIR" other)" -gt 6 ]
cp -R "$LIM_DIR" "$TEST_DIR/lim_pre"

# --- 1b. the next write command freezes: same rows, ids restart, manifest back to a few words, dead rows gone
lim_has "$LIM_DIR" "निवेशःसफलः 9200" insert 9200 5 3
[ "$(lim_next "$LIM_DIR")" -eq 3 ]
[ "$(lim_size "$LIM_DIR/कोषसूची")" -eq 80 ]
[ "$(xxd -p -l 4 "$LIM_DIR/कोषसूची")" = "49534f4b" ]
LIM_AFTER=$(lim_sum "$LIM_DIR")
LIM_BC=$(echo "$LIM_BEFORE" | sed 's/पङ्क्तिगणः \([0-9]*\) | योगफलम् \([0-9]*\).*/\1/')
LIM_BS=$(echo "$LIM_BEFORE" | sed 's/पङ्क्तिगणः \([0-9]*\) | योगफलम् \([0-9]*\).*/\2/')
[ "$LIM_AFTER" = "पङ्क्तिगणः $((LIM_BC + 1)) | योगफलम् $((LIM_BS + 5))" ]
[ "$(lim_rows "$LIM_DIR" total)" -eq $((LIM_BC + 1)) ]
[ "$(lim_rows "$LIM_DIR" other)" -eq 1 ]                      # only the row inserted after the freeze (id 2)
lim_has "$LIM_DIR" "वृक्षप्राप्तम् 9001 | पृष्ठम् 41 | मानम् 11 " find 9001
lim_has "$LIM_DIR" "वृक्षप्राप्तम् 9003 | पृष्ठम् 43 | मानम् 777 " find 9003
lim_has "$LIM_DIR" "वृक्षप्राप्तम् 9104 | पृष्ठम् 16 | मानम् 4 " find 9104
lim_run "$LIM_DIR" find 9002; ! grep -q "वृक्षप्राप्तम् 9002" "$TEST_DIR/lim.out"
# writes keep working after the freeze, including on rows that were frozen
lim_has "$LIM_DIR" "संशोधनम्सफलम् 9001" update 9001 12
lim_has "$LIM_DIR" "उन्मूलनम्सफलम् 9101" delete 9101
[ "$(lim_sum "$LIM_DIR")" = "पङ्क्तिगणः $LIM_BC | योगफलम् $((LIM_BS + 5 + 1 - 1))" ]

# --- 1c. many more transactions than the old limit of 16,383, in one database: the counter never passes 1,024
lim_has "$LIM_DIR" "^लेनस्थितिः | " txn 20000
[ "$(lim_next "$LIM_DIR")" -lt 1025 ]
[ "$(lim_size "$LIM_DIR/कोषसूची")" -lt 8300 ]
if grep -q "लेनदेनसीमा" "$TEST_DIR/lim.out"; then false; fi
[ "$(lim_sum "$LIM_DIR")" = "पङ्क्तिगणः $LIM_BC | योगफलम् $((LIM_BS + 5))" ]
lim_has "$LIM_DIR" "निवेशःसफलः 9300" insert 9300 1 1
[ "$(lim_sum "$LIM_DIR")" = "पङ्क्तिगणः $((LIM_BC + 1)) | योगफलम् $((LIM_BS + 6))" ]

# --- 1d. real pass (about a minute, so only with KOSHA_SLOW_TESTS=1): 1,040 separate write commands on a
#         fresh database cross the threshold on their own, with no test command involved
if [ "${KOSHA_SLOW_TESTS:-0}" = "1" ]; then
    LIM_REAL="$TEST_DIR/lim_real"
    mkdir -p "$LIM_REAL"
    lim_run "$LIM_REAL"
    LIM_RBASE=$(lim_sum "$LIM_REAL" | sed 's/पङ्क्तिगणः \([0-9]*\) .*/\1/')
    LIM_MAXN=0
    for i in $(seq 1 1040); do
        YANTRA_STEPS=200000000 YANTRA_FILES="$LIM_REAL" sassembly-run build/kosha_t1.elf insert $((20000 + i)) "$i" 1 >/dev/null 2>&1
        if [ "$i" -eq 1017 ] || [ "$i" -eq 1022 ]; then
            s=$(lim_size "$LIM_REAL/कोषसूची"); [ "$s" -gt "$LIM_MAXN" ] && LIM_MAXN=$s
        fi
    done
    [ "$LIM_MAXN" -gt 8000 ]
    [ "$(lim_next "$LIM_REAL")" -lt 40 ]
    [ "$(lim_size "$LIM_REAL/कोषसूची")" -lt 400 ]
    [ "$(lim_sum "$LIM_REAL")" = "पङ्क्तिगणः $((LIM_RBASE + 1040)) | योगफलम् $((75500 + 1040 * 1041 / 2))" ]
    lim_has "$LIM_REAL" "वृक्षप्राप्तम् 20001 | पृष्ठम् 1 | मानम् 1 " find 20001
    lim_has "$LIM_REAL" "वृक्षप्राप्तम् 21040 | पृष्ठम् 0 | मानम् 1040 " find 21040
fi

# --- 1e. a freeze abandoned after any of its steps (as a crash would) leaves the same rows, and completes later
LIM_TRUTH=$(lim_sum "$TEST_DIR/lim_pre")
for stop in 1 2 3 4; do
    d="$TEST_DIR/lim_stop$stop"
    cp -R "$TEST_DIR/lim_pre" "$d"
    lim_has "$d" "^लेनहिमः | 0" txn 0 "$stop"
    [ "$(lim_sum "$d")" = "$LIM_TRUTH" ]
    [ "$(lim_next "$d")" -eq 1024 ]
    lim_has "$d" "^लेनहिमः | 1" txn 0 9
    [ "$(lim_sum "$d")" = "$LIM_TRUTH" ]
    [ "$(lim_next "$d")" -eq 2 ]
    [ "$(lim_rows "$d" other)" -eq 0 ]
done
# the same with transaction 1 aborted and a deleting transaction aborted (the deleted row must stay visible)
LIM_AB="$TEST_DIR/lim_aborted"
cp -R "$TEST_DIR/lim_pre" "$LIM_AB"
lim_state "$LIM_AB/कोषसूची" 1 3              # the bulk load: its 300 rows are dead now
lim_state "$LIM_AB/कोषसूची" "$LIM_DEL1" 3    # the transaction that deleted 9002: the row is back
LIM_ABT=$(lim_sum "$LIM_AB")
[ "$LIM_ABT" != "$LIM_TRUTH" ]
lim_has "$LIM_AB" "वृक्षप्राप्तम् 9002 " find 9002
for stop in 1 2 3 4 9; do
    d="$TEST_DIR/lim_ab$stop"
    cp -R "$LIM_AB" "$d"
    lim_run "$d" txn 0 "$stop"
    [ "$(lim_sum "$d")" = "$LIM_ABT" ]
    lim_has "$d" "^लेनहिमः | 1" txn 0 9
    [ "$(lim_sum "$d")" = "$LIM_ABT" ]
    lim_has "$d" "वृक्षप्राप्तम् 9002 " find 9002
    [ "$(lim_rows "$d" other)" -eq 0 ]
done

# --- 1f. pages 8..63 (manifest format 2) freeze the same way; an open transaction postpones the freeze
LIM_BIG="$TEST_DIR/lim_big"
mkdir -p "$LIM_BIG"
lim_has "$LIM_BIG" "निवेशाः 6000 " bench-ops 6000
lim_has "$LIM_BIG" "निवेशःसफलः 9001" insert 9001 4242 3
LIM_BIGT=$(lim_sum "$LIM_BIG")
lim_has "$LIM_BIG" "^लेनहिमः | 1" txn 0 9
[ "$(xxd -p -l 4 "$LIM_BIG/कोषसूची")" = "49534f4b" ]
[ "$(lim_size "$LIM_BIG/कोषसूची")" -eq 72 ]
[ "$(lim_sum "$LIM_BIG")" = "$LIM_BIGT" ]
lim_has "$LIM_BIG" "वृक्षप्राप्तम् 5999 | पृष्ठम् 47 | मानम् 99985 " find 5999
lim_has "$LIM_BIG" "वृक्षकुञ्ज्यः 6001 " status
[ "$(lim_rows "$LIM_BIG" other)" -eq 0 ]
# crash-sim leaves a transaction open in the WAL: recovery aborts it, so the freeze right after is allowed and
# the committed insert it recovered is kept
lim_has "$LIM_BIG" "दुर्घटनाप्रयोगः" crash-sim
lim_has "$LIM_BIG" "^लेनहिमः | 1" txn 0 9
lim_has "$LIM_BIG" "वृक्षकुञ्ज्यः 6002 " status
# key 201 is there twice (bench-ops wrote 13015; the row crash-sim recovered has 99000): since v0.9.28 the
# index orders equal keys by page and slot, so find returns the row stored first (before, the sort's gaps decided)
lim_has "$LIM_BIG" "वृक्षप्राप्तम् 201 | पृष्ठम् 9 | मानम् 13015 " find 201

# --- 1g. psql reads a frozen database, writes to it, and the CLI freezes rows the server wrote
if [ -n "$PG_BIN" ]; then
    lim_psql() {  # lim_psql <dir> <port> <statement>...
        local dir="$1" port="$2"; shift 2
        local args=() s
        for s in "$@"; do args+=(-c "$s"); done
        : > "$TEST_DIR/lim.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/lim.log" --listen "127.0.0.1:$port" build/kosha_pg.elf > "$TEST_DIR/lim.pgout" 2> "$TEST_DIR/lim.err" &
        local pid=$!
        for _ in $(seq 1 100); do
            if grep -q "socket: listening" "$TEST_DIR/lim.err" 2>/dev/null; then break; fi
            sleep 0.05
        done
        "$PG_BIN/psql" "host=127.0.0.1 port=$port user=paramtatv dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    LIM_PGC=$((LIM_BC + 1)); LIM_PGS=$((LIM_BS + 6))
    LIM_PG=$(lim_psql "$LIM_DIR" 15730 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 9001;" \
        "INSERT INTO t VALUES (9400, 40, 4);" "UPDATE t SET val1 = 13 WHERE id = 9001;" "DELETE FROM t WHERE id = 9300;" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$LIM_PG" | grep -qx "$LIM_PGC|$LIM_PGS"
    echo "$LIM_PG" | grep -qx "9001|12|1"
    echo "$LIM_PG" | grep -qx "$LIM_PGC|$((LIM_PGS + 40 + 1 - 1))"
    [ "$(lim_sum "$LIM_DIR")" = "पङ्क्तिगणः $LIM_PGC | योगफलम् $((LIM_PGS + 40))" ]
    # push the counter over the threshold again: the rows the server wrote are frozen with the rest
    lim_has "$LIM_DIR" "^लेनस्थितिः | " txn 1100
    lim_has "$LIM_DIR" "^लेनहिमः | 1" txn 0 9
    [ "$(lim_rows "$LIM_DIR" other)" -eq 0 ]
    [ "$(lim_sum "$LIM_DIR")" = "पङ्क्तिगणः $LIM_PGC | योगफलम् $((LIM_PGS + 40))" ]
    LIM_PG2=$(lim_psql "$LIM_DIR" 15731 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 9400;" "SELECT * FROM t WHERE id = 9300;" "INSERT INTO t VALUES (9401, 1, 4);" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$LIM_PG2" | grep -qx "$LIM_PGC|$((LIM_PGS + 40))"
    echo "$LIM_PG2" | grep -qx "9400|40|4"
    if echo "$LIM_PG2" | grep -q "^9300|"; then false; fi
    echo "$LIM_PG2" | grep -qx "$((LIM_PGC + 1))|$((LIM_PGS + 41))"
    # a database at the id threshold but not yet frozen (the CLI has not written since) is served as it is
    LIM_PG3=$(lim_psql "$TEST_DIR/lim_pre" 15732 "SELECT COUNT(*), SUM(val1) FROM t;" "INSERT INTO t VALUES (9500, 9, 1);" "SELECT COUNT(*), SUM(val1) FROM t;")
    echo "$LIM_PG3" | grep -qx "$LIM_BC|$LIM_BS"
    echo "$LIM_PG3" | grep -qx "$((LIM_BC + 1))|$((LIM_BS + 9))"
    lim_has "$TEST_DIR/lim_pre" "निवेशःसफलः 9501" insert 9501 1 1      # this CLI write freezes
    [ "$(lim_next "$TEST_DIR/lim_pre")" -eq 3 ]
    [ "$(lim_sum "$TEST_DIR/lim_pre")" = "पङ्क्तिगणः $((LIM_BC + 2)) | योगफलम् $((LIM_BS + 10))" ]
fi

# --- 2. WAL: more than 73 and more than 128 records are recovered; at 1,024 the engine checkpoints, losing none.
#        Each crash-sim adds 5 records (one committed insert of id 201, one insert left open) without a checkpoint.
lim_wal() {  # lim_wal <dir> <count>: fresh database, <count> crash-sims in a row
    mkdir -p "$1"
    lim_run "$1"
    for _ in $(seq 1 "$2"); do YANTRA_STEPS=200000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf crash-sim >/dev/null 2>&1; done
}
lim_wal "$TEST_DIR/lim_wal16" 16
[ "$(lim_size "$TEST_DIR/lim_wal16/कोषअग्रलेखः")" -eq 4492 ]          # 80 records + torn tail: past the old 4,096-octet read
lim_has "$TEST_DIR/lim_wal16" "पुनर्प्राप्तिः | पुनःकृतम् 16 | प्रत्यावर्तितम् 16 " recover
lim_has "$TEST_DIR/lim_wal16" "वृक्षकुञ्ज्यः 19 " status
lim_wal "$TEST_DIR/lim_wal30" 30
[ "$(lim_size "$TEST_DIR/lim_wal30/कोषअग्रलेखः")" -eq 8412 ]          # 150 records: past the old 128-record staging area
lim_has "$TEST_DIR/lim_wal30" "पुनर्प्राप्तिः | पुनःकृतम् 30 | प्रत्यावर्तितम् 30 " recover
lim_has "$TEST_DIR/lim_wal30" "वृक्षकुञ्ज्यः 33 " status
lim_wal "$TEST_DIR/lim_wal204" 204
[ "$(lim_size "$TEST_DIR/lim_wal204/कोषअग्रलेखः")" -eq 57132 ]        # 1,020 records
cp -R "$TEST_DIR/lim_wal204" "$TEST_DIR/lim_wal205"
lim_has "$TEST_DIR/lim_wal204" "पुनर्प्राप्तिः | पुनःकृतम् 204 | प्रत्यावर्तितम् 204 " recover
lim_has "$TEST_DIR/lim_wal204" "वृक्षकुञ्ज्यः 207 " status
# the 205th fills the staging area: the engine checkpoints (all 204 earlier inserts + its own committed one
# reach the page files) and the WAL holds only what came after
lim_has "$TEST_DIR/lim_wal205" "दुर्घटनाप्रयोगः" crash-sim
[ "$(lim_size "$TEST_DIR/lim_wal205/कोषअग्रलेखः")" -eq 68 ]
lim_has "$TEST_DIR/lim_wal205" "वृक्षकुञ्ज्यः 208 " status
for _ in 1 2 3; do YANTRA_STEPS=200000000 YANTRA_FILES="$TEST_DIR/lim_wal205" sassembly-run build/kosha_t1.elf crash-sim >/dev/null 2>&1; done
lim_has "$TEST_DIR/lim_wal205" "पुनर्प्राप्तिः | पुनःकृतम् 3 " recover
lim_has "$TEST_DIR/lim_wal205" "वृक्षकुञ्ज्यः 211 " status

echo "✓ Test 34: transaction-id freeze (20,000+ transactions, crash at each step, aborted ids, pages 8..63, psql) & WAL beyond 73 / 128 / 1,024 records verified!"
