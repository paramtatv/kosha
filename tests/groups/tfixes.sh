# Test group "tfixes" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 16100-16199).
# Table t over the wire, v0.9.7:
#  1. the select list is applied (columns and order as written), for rows, JOIN, GROUP BY and aggregates;
#     HAVING is checked; what is not implemented is an error
#  2. id is unique: INSERT of a visible id is ERROR 23505 and changes nothing (simple and extended protocol)
#  3. an empty statement through the extended protocol is an EmptyQueryResponse, not rows of t
#  4. a session on a database with overflow pages loads only the pages a statement needs
#  5. the server and the CLI agree on rows whose deleter id is unknown, and the server no longer declares
#     transaction 1 committed when it saves
#  6. `bench-ops` and `tpcb` on a database that already holds their keys use the keys above the largest one
if [ -n "$PG_BIN" ]; then
    TF_DIR="$TEST_DIR/tf_live"
    mkdir -p "$TF_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$TF_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    # tf_one <dir> <psql args...>: one server process, one psql run; output in $TF_OUT, instructions in $TF_STEPS
    tf_one() {
        local dir="$1"; shift
        : > "$TEST_DIR/tf.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/tf.log" --listen "127.0.0.1:16100" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/tf.err" &
        local pid=$!
        for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/tf.err" 2>/dev/null && break; sleep 0.05; done
        TF_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=16100 user=x dbname=kosha sslmode=disable" -At "$@" 2>&1 || true)
        wait "$pid" || true
        TF_STEPS=$(awk '/^steps:/{print $2}' "$TEST_DIR/tf.err")
    }
    tf_cli() { local dir="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" 2>&1 || true; }

    # --- 1. select list
    tf_one "$TF_DIR" -c "SELECT id, val1 FROM t WHERE id = 101;" -c "SELECT val1, id FROM t WHERE id BETWEEN 101 AND 103;" \
        -c "SELECT val2 FROM t WHERE val1 >= 25000;" -c "SELECT t.val1 FROM t WHERE val1 > 25000 LIMIT 5;" \
        -c "SELECT name, id FROM t LIMIT 2;" -c "SELECT COUNT(*) FROM t;" -c "SELECT SUM(val1), COUNT(*) FROM t;" \
        -c "SELECT MAX(val1), MIN(val1), AVG(val1), COUNT(*) FROM t WHERE id BETWEEN 101 AND 103;" \
        -c "SELECT COUNT(*), SUM(val1), MAX(val1) FROM t WHERE id = 999;" \
        -c "SELECT COUNT(*), val2, AVG(val1) FROM t GROUP BY val2;" \
        -c "SELECT val2 FROM t GROUP BY val2 HAVING COUNT(*) > 1;" -c "SELECT val2, MIN(val1) FROM t GROUP BY val2 HAVING SUM(val1) < 30000;" \
        -c "SELECT val2 FROM t GROUP BY val2 HAVING MAX(val1) = 26500;" -c "SELECT val2 FROM t GROUP BY val2 HAVING AVG(val1) <= 24000;" \
        -c "SELECT val2 FROM t GROUP BY val2 HAVING MIN(val1) >= 30000;" \
        -c "SELECT d.budget, t.id FROM t JOIN depts d ON t.val2 = d.id WHERE t.id = 103;" \
        -c "SELECT t.id, d.id FROM t JOIN depts d ON d.id = t.val2 LIMIT 2;" \
        -c "SELECT id, val1 FROM t ORDER BY val1 DESC LIMIT 2;" -c "SELECT val1 FROM t ORDER BY val1 DESC;" \
        -c "SELECT id FROM t ORDER BY val1 DESC LIMIT 0;" -c "SELECT id, id, val2 FROM t WHERE id = 102"
    if grep -q "ERROR" <<< "$TF_OUT"; then false; fi
    [ "$TF_OUT" = "101|25000
25000|101
26500|102
24000|103
1
1
26500
|101
|102
3
75500|3
26500|24000|25166.6666|3
0||
2|1|25750.0000
1|2|24000.0000
1
2|24000
1
2
80000|103
101|1
102|1
102|26500
101|25000
26500
25000
24000
102|102|1" ]
    # column names follow the list
    tf_one "$TF_DIR" -c "SELECT val1, id FROM t WHERE id = 101" -A -F, --no-psqlrc -P tuples_only=off -P footer=off
    [ "$TF_OUT" = "val1,id
25000,101" ]
    tf_one "$TF_DIR" -c "SELECT COUNT(*), val2, MAX(val1), AVG(val1) FROM t GROUP BY val2 HAVING COUNT(*) >= 2" -A -F, -P tuples_only=off -P footer=off
    [ "$TF_OUT" = "count,val2,max,avg
2,1,26500,25750.0000" ]
    # forms that are not implemented are errors, never a different result
    TF_BAD=(
        "SELECT id, COUNT(*) FROM t;" "SELECT id FROM t GROUP BY val2;" "SELECT * FROM t GROUP BY val2;"
        "SELECT id FROM t JOIN depts d ON t.val2 = d.id;"
        "SELECT val2 FROM t GROUP BY val2 HAVING val1 > 3;" "SELECT val2 FROM t GROUP BY val2 HAVING COUNT(*) <> 1;"
        "SELECT val2 FROM t GROUP BY val2 HAVING SUM(val2) > 1;" "SELECT val2 FROM t GROUP BY val2 HAVING COUNT(*) > 1 AND SUM(val1) > 1;"
        "SELECT COUNT(*) FROM t HAVING COUNT(*) > 1;" "SELECT SUM(val2) FROM t;" "SELECT COUNT(id) FROM t;" "SELECT d.id FROM t;"
        "SELECT t.id FROM t JOIN depts d ON t.id = d.id;"
        "SELECT val2, COUNT(*) FROM t GROUP BY val2 ORDER BY val1 DESC;" "SELECT COUNT(*) FROM t LIMIT 1;"
        "SELECT id FROM t WHERE id = \$1;" "SELECT id val1 FROM t;" "SELECT id, FROM t;"
    )
    TF_ARGS=()
    for TF_Q in "${TF_BAD[@]}"; do TF_ARGS+=(-c "$TF_Q"); done
    tf_one "$TF_DIR" "${TF_ARGS[@]}" -c "SELECT * FROM t;"
    [ "$(grep -c "^ERROR:" <<< "$TF_OUT")" -eq "${#TF_BAD[@]}" ]
    [ "$(grep -c "must appear in the GROUP BY clause or be used in an aggregate function" <<< "$TF_OUT")" -eq 3 ]
    [ "$(grep -c "column reference \"id\" is ambiguous" <<< "$TF_OUT")" -eq 1 ]
    [ "$(grep -c "HAVING form not supported" <<< "$TF_OUT")" -eq 4 ]
    [ "$(grep -v "^ERROR:" <<< "$TF_OUT")" = "101|25000|1
102|26500|1
103|24000|2" ]
    # v0.9.10: an aggregate over the JOIN is answered (it was refused up to v0.9.9)
    tf_one "$TF_DIR" -c "SELECT COUNT(*) FROM t JOIN depts d ON t.val2 = d.id;"
    [ "$TF_OUT" = "3" ]

    # --- 2. unique keys (simple and extended protocol), delete and reinsert, inside a transaction, after ROLLBACK
    # (the duplicate inside BEGIN..COMMIT fails that whole transaction, as in PostgreSQL, so 901 is first stored by
    #  the later INSERT with val1 = 3: four duplicate errors, not five)
    printf '%s\n' "INSERT INTO t VALUES (101, 5, 1);" "INSERT INTO t VALUES (900, 5, 1);" "INSERT INTO t VALUES (900, 6, 1);" \
        "DELETE FROM t WHERE id = 900;" "INSERT INTO t VALUES (900, 7, 1);" "BEGIN;" "INSERT INTO t VALUES (901, 1, 1);" \
        "INSERT INTO t VALUES (901, 2, 1);" "COMMIT;" "BEGIN;" "DELETE FROM t WHERE id = 901;" "ROLLBACK;" \
        "INSERT INTO t VALUES (901, 3, 1);" 'INSERT INTO t VALUES ($1, $2, $3) \bind 902 1 1 \g' \
        'INSERT INTO t VALUES ($1, $2, $3) \bind 902 2 1 \g' "SELECT * FROM t;" > "$TEST_DIR/tf_uq.sql"
    tf_one "$TF_DIR" -q -f "$TEST_DIR/tf_uq.sql"
    [ "$(grep -c 'ERROR:  duplicate key value violates unique constraint "t_pkey"' <<< "$TF_OUT")" -eq 4 ]
    [ "$(grep -v "ERROR:" <<< "$TF_OUT" | sort)" = "101|25000|1
102|26500|1
103|24000|2
900|7|1
901|3|1
902|1|1" ]
    tf_one "$TF_DIR" -c "INSERT INTO t VALUES (902, 9, 1);" -c "SELECT COUNT(*), SUM(val1) FROM t;"
    grep -q "SQLSTATE\|duplicate key" <<< "$TF_OUT"
    [ "$(tail -1 <<< "$TF_OUT")" = "6|75511" ]
    tf_one "$TF_DIR" -v VERBOSITY=verbose -c "INSERT INTO t VALUES (101, 9, 1);"
    grep -q "23505" <<< "$TF_OUT"
    tf_cli "$TF_DIR" select 0 | grep -q "पङ्क्तिगणः 6 | योगफलम् 75511"

    # --- 3. empty statement through the extended protocol; select list through the extended protocol
    printf '%s\n' '\bind \g' 'SELECT id FROM t WHERE id = $1 \bind 102 \g' \
        'SELECT COUNT(*), MAX(val1) FROM t WHERE id BETWEEN $1 AND $2 \bind 101 103 \g' \
        'SELECT name, val1 FROM t WHERE id = $1 \bind 103 \g' 'SELECT * FROM t WHERE id = $1 \bind 103 \g' > "$TEST_DIR/tf_ext.sql"
    tf_one "$TF_DIR" -q -f "$TEST_DIR/tf_ext.sql"
    [ "$TF_OUT" = "102
3|26500
|24000
103|24000|2" ]
    printf '%s\n' '\bind \g' > "$TEST_DIR/tf_empty.sql"
    tf_one "$TF_DIR" -q -f "$TEST_DIR/tf_empty.sql"
    [ -z "$TF_OUT" ]

    # --- more than 256 groups and ORDER BY without a usable LIMIT are refused, not cut short
    TF_GRP="$TEST_DIR/tf_grp"
    mkdir -p "$TF_GRP"
    for TF_I in $(seq 1 300); do echo "INSERT INTO t VALUES ($((2000 + TF_I)), $TF_I, $TF_I);"; done > "$TEST_DIR/tf_grp.sql"
    tf_one "$TF_GRP" -q -f "$TEST_DIR/tf_grp.sql"
    [ -z "$TF_OUT" ]
    tf_one "$TF_GRP" -c "SELECT val2, COUNT(*) FROM t GROUP BY val2;" -c "SELECT val2 FROM t WHERE id BETWEEN 2001 AND 2256 GROUP BY val2;" \
        -c "SELECT * FROM t ORDER BY val1 DESC;" -c "SELECT * FROM t ORDER BY val1 DESC LIMIT 65;" \
        -c "SELECT id FROM t WHERE id BETWEEN 2001 AND 2064 ORDER BY val1 DESC;" -c "SELECT id, val1 FROM t ORDER BY val1 DESC LIMIT 2;"
    [ "$(grep -c "ERROR:  GROUP BY val2 handles at most 256 groups" <<< "$TF_OUT")" -eq 1 ]
    [ "$(grep -c "ERROR:  ORDER BY val1 DESC returns at most 64 rows" <<< "$TF_OUT")" -eq 2 ]
    [ "$(grep -vc "ERROR:" <<< "$TF_OUT")" -eq $((256 + 64 + 2)) ]
    [ "$(tail -2 <<< "$TF_OUT")" = "2300|300
2299|299" ]

    # --- 4. lazy page loading: 6,000 rows on all 64 pages (v0.9.23: the CLI places a row on page id mod 64)
    TF_BIG="$TEST_DIR/tf_big"
    mkdir -p "$TF_BIG"
    tf_cli "$TF_BIG" bench-ops 6000 | grep -q "निवेशाः 6000 "
    TF_SUM0=$(tf_cli "$TF_BIG" select 0 | sed -n 's/.*योगफलम् \([0-9]*\).*/\1/p')
    tf_one "$TF_BIG" -c "SELECT * FROM t WHERE id = 5000;"          # first session: every page is read, the summary is written
    [ "$TF_OUT" = "5000|85000|1" ]
    TF_FULL=$TF_STEPS
    [ -f "$TF_BIG/कोषपृष्ठसार" ]
    tf_one "$TF_BIG" -c "SELECT * FROM t WHERE id = 5000;"
    [ "$TF_OUT" = "5000|85000|1" ]
    [ "$((TF_STEPS * 3))" -lt "$TF_FULL" ]                           # one page instead of 64
    TF_POINT=$TF_STEPS
    tf_one "$TF_BIG" -c "SELECT id, val1 FROM t WHERE id = 7;" -c "SELECT * FROM t WHERE id = 99999;" -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 4990 AND 5010;"
    [ "$TF_OUT" = "7|10105
21" ]
    [ "$((TF_STEPS * 2))" -lt "$TF_FULL" ]
    # writes on a partly loaded table: update, duplicate insert, delete + reinsert, new key; then everything is counted
    tf_one "$TF_BIG" -c "UPDATE t SET val1 = 5 WHERE id = 5000;" -c "INSERT INTO t VALUES (5001, 1, 1);" -c "DELETE FROM t WHERE id = 5002;" \
        -c "INSERT INTO t VALUES (5002, 77, 1);" -c "INSERT INTO t VALUES (70001, 9, 2);" -c "SELECT * FROM t WHERE id = 5000;"
    [ "$(grep -c "duplicate key" <<< "$TF_OUT")" -eq 1 ]
    [ "$(tail -1 <<< "$TF_OUT")" = "5000|5|1" ]
    TF_WANT=$((TF_SUM0 - 85000 + 5 - 85030 + 77 + 9))
    tf_one "$TF_BIG" -c "SELECT COUNT(*), SUM(val1) FROM t;"
    [ "$TF_OUT" = "6001|$TF_WANT" ]
    tf_cli "$TF_BIG" select 0 | grep -q "पङ्क्तिगणः 6001 | योगफलम् $TF_WANT"
    tf_one "$TF_BIG" -c "SELECT id, val1 FROM t WHERE id = 5002;" -c "SELECT val1 FROM t WHERE id = 70001;" -c "SELECT * FROM t WHERE id = 5000;"
    [ "$TF_OUT" = "5002|77
9
5000|5|1" ]
    [ "$((TF_STEPS * 2))" -lt "$TF_FULL" ]
    # a change made by the CLI is seen (the summary no longer matches and is rebuilt), and so is a damaged summary
    tf_cli "$TF_BIG" update 5000 4242 | grep -q "संशोधनम्सफलम् 5000"
    tf_cli "$TF_BIG" insert 70002 11 1 | grep -q "निवेशःसफलः 70002"
    tf_one "$TF_BIG" -c "SELECT * FROM t WHERE id = 5000;" -c "SELECT val1 FROM t WHERE id = 70002;"
    [ "$TF_OUT" = "5000|4242|1
11" ]
    tf_one "$TF_BIG" -c "SELECT * FROM t WHERE id = 5000;"
    [ "$TF_OUT" = "5000|4242|1" ]
    [ "$((TF_STEPS * 2))" -lt "$TF_FULL" ]
    python3 - "$TF_BIG/कोषपृष्ठसार" <<'PY'
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
d[32 + 9 * 56 + 16] ^= 0x40          # smallest key of page 9
open(sys.argv[1], 'wb').write(d)
PY
    tf_one "$TF_BIG" -c "SELECT * FROM t WHERE id = 5000;" -c "SELECT COUNT(*) FROM t;"
    [ "$TF_OUT" = "5000|4242|1
6002" ]
    echo "  (lazy loading, 6,000 rows: first session $TF_FULL instructions, point lookup afterwards $TF_POINT)"

    # --- 5a. deleter id beyond the status table: the delete never committed, the row is visible (server = CLI)
    TF_VIS="$TEST_DIR/tf_vis"
    mkdir -p "$TF_VIS"
    tf_cli "$TF_VIS" insert 9001 11 1 | grep -q "निवेशःसफलः 9001"
    tf_cli "$TF_VIS" insert 9002 22 1 | grep -q "निवेशःसफलः 9002"
    python3 - "$TF_VIS" 9002 <<'PY'
import glob, struct, sys
def crc32c(b):
    c = 0xFFFFFFFF
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ (0x82F63B78 if c & 1 else 0)
    return c ^ 0xFFFFFFFF
done = 0
for f in glob.glob(sys.argv[1] + '/कोषपृष्ठम्*'):
    d = bytearray(open(f, 'rb').read())
    for i in range(struct.unpack_from('<Q', d, 16)[0]):
        if struct.unpack_from('<Q', d, 32 + 40 * i)[0] == int(sys.argv[2]):
            struct.pack_into('<Q', d, 32 + 40 * i + 16, 5000)
            struct.pack_into('<Q', d, len(d) - 8, crc32c(bytes(d[:-8])))
            open(f, 'wb').write(d)
            done += 1
assert done == 1
PY
    tf_cli "$TF_VIS" select 0 | grep -q "पङ्क्तिगणः 2 | योगफलम् 33"
    tf_one "$TF_VIS" -c "SELECT COUNT(*), SUM(val1) FROM t;" -c "SELECT * FROM t WHERE id = 9002;"
    [ "$TF_OUT" = "2|33
9002|22|1" ]

    # --- 5b. no committed transaction in the manifest: a server write takes a new id; the rows of the
    #         uncommitted transactions stay invisible (the server used to mark transaction 1 committed)
    TF_TX="$TEST_DIR/tf_tx"
    mkdir -p "$TF_TX"
    tf_cli "$TF_TX" insert 9001 11 1 | grep -q "निवेशःसफलः 9001"
    python3 - "$TF_TX/कोषसूची" <<'PY'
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
for i in range(struct.unpack_from('<Q', d, 8)[0]):
    if struct.unpack_from('<Q', d, 40 + 8 * i)[0] == 2:
        struct.pack_into('<Q', d, 40 + 8 * i, 3)
struct.pack_into('<Q', d, len(d) - 8, crc32c(bytes(d[:-8])))
open(sys.argv[1], 'wb').write(d)
PY
    tf_cli "$TF_TX" select 0 | grep -q "पङ्क्तिगणः 0 "
    tf_one "$TF_TX" -c "SELECT COUNT(*) FROM t;" -c "INSERT INTO t VALUES (7, 70, 1);" -c "SELECT * FROM t;"
    [ "$TF_OUT" = "0
INSERT 0 1
7|70|1" ]
    tf_one "$TF_TX" -c "SELECT * FROM t;"
    [ "$TF_OUT" = "7|70|1" ]
    tf_cli "$TF_TX" select 0 | grep -q "पङ्क्तिगणः 1 | योगफलम् 70"

    # --- 6. bench-ops on a database that already holds its keys: v0.9.7 refused; v0.9.8 takes the N keys above
    #        the largest one, so no key exists twice. tpcb does the same with its 1,000 accounts. Only a table
    #        without room for N more rows is refused, and nothing is added then.
    TF_BN="$TEST_DIR/tf_bench"
    mkdir -p "$TF_BN"
    tf_cli "$TF_BN" bench-ops 100 | grep -q "निवेशाः 100 "
    tf_cli "$TF_BN" select 0 | grep -q "पङ्क्तिगणः 100 "
    TF_BOUT=$(tf_cli "$TF_BN" bench-ops 100)
    grep -q "वेगपरीक्षा | कुञ्जीमूलम् 100" <<< "$TF_BOUT"
    grep -q "निवेशाः 200 " <<< "$TF_BOUT"
    tf_cli "$TF_BN" bench-ops 40 | grep -q "वेगपरीक्षा | कुञ्जीमूलम् 200"
    tf_cli "$TF_BN" tpcb 200 | grep -q "वेगपरीक्षा | कुञ्जीमूलम् 240"
    TF_BOUT=$(tf_cli "$TF_BN" tpcb 200)
    grep -q "वेगपरीक्षा | कुञ्जीमूलम् 1240" <<< "$TF_BOUT"
    grep -q "टिपिसिबि | लेनदेनानि 200 " <<< "$TF_BOUT"
    TF_BSUM=$(tf_cli "$TF_BN" select 0 | grep "पङ्क्तिगणः")
    grep -q "पङ्क्तिगणः 2240 " <<< "$TF_BSUM"
    tf_cli "$TF_BN" bench-ops 31000 | grep -q "वेगपरीक्षा | निरस्तम् | विद्यमानपङ्क्तयः 2240"
    [ "$(tf_cli "$TF_BN" select 0 | grep "पङ्क्तिगणः")" = "$TF_BSUM" ]
    # every key once: the keys of the five runs, counted one by one by the server
    tf_one "$TF_BN" -c "SELECT COUNT(*) FROM t;" -c "SELECT COUNT(*) FROM t WHERE id = 50;" -c "SELECT COUNT(*) FROM t WHERE id = 150;" \
        -c "SELECT COUNT(*) FROM t WHERE id = 240;" -c "SELECT COUNT(*) FROM t WHERE id = 241;" -c "SELECT COUNT(*) FROM t WHERE id = 2240;" \
        -c "SELECT COUNT(*) FROM t WHERE id = 2241;" -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 1 AND 2240;"
    [ "$TF_OUT" = "2240
1
1
1
1
1
0
2240" ]
    # a fresh database still gets the keys 1..N (the benchmarks depend on it)
    TF_BF="$TEST_DIR/tf_bench_fresh"
    mkdir -p "$TF_BF"
    TF_BOUT=$(tf_cli "$TF_BF" tpcb 300)
    if grep -q "कुञ्जीमूलम्" <<< "$TF_BOUT"; then false; fi
    tf_one "$TF_BF" -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 1 AND 1000;" -c "SELECT COUNT(*) FROM t;"
    [ "$TF_OUT" = "1000
1000" ]
    echo "✓ Test 38: table t over the wire - select list applied (rows, JOIN, GROUP BY, aggregates), HAVING checked, unique id (23505), empty extended statement, lazy page loading, server/CLI visibility rules, bench-ops and tpcb on a non-empty database (own key range, no key twice)!"
fi
