# Test group "a10_sessions" (v0.9.10): table t under kosha-front --sessions.
#  (a) inserts of open transactions into the same nearly full page: both commit (v0.9.9: one of them got
#      40001); pgbench with two INSERTs per transaction on 3,900 rows (the home pages fill up, then overflow
#      pages), and the transfer checker with inserts: every committed row is there, no other
#  (b) a manifest over 1,280 octets (next transaction id above 150) is re-read alone when it changes under
#      open transactions (v0.9.9's server read every page again instead, and open transactions got 40001)
#  (c) UPDATE t SET val2 = val2 + n | val2 - n WHERE id = k: simple and extended protocol, 22003 out of range,
#      other expressions still refused (v0.9.11: val2 = n, val1 = val2 ± n, val2 = val1 ± n work), ROLLBACK, the CLI reads the same rows; a role below ADMIN
#      cannot move a row out of its department (42501); under --sessions it is a single-row statement
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19150-19159.
if [ -n "$PG_BIN" ]; then
    a10_front() {  # a10_front <dir> <port> [args]: starts a front end with 8 sessions, pid in A10_FRONT
        local dir="$1" port="$2"; shift 2
        : > "$TEST_DIR/a10_front_$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" --stats-file "$dir/.stats" "$@" > /dev/null 2> "$TEST_DIR/a10_front_$port.err" &
        A10_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/a10_front_$port.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/a10_front_$port.err"
    }
    a10_stop() { kill "$A10_FRONT" 2>/dev/null || true; wait "$A10_FRONT" 2>/dev/null || true; }
    a10_conn() { echo "host=127.0.0.1 port=$1 user=x dbname=kosha sslmode=disable"; }
    a10_stat() { sed -n "s/^$2 //p" "$1/.stats"; }
    a10_q() { "$PG_BIN/psql" "$(a10_conn "$1")" -At "${@:2}" 2>&1 || true; }
    a10_cli() { local dir="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" 2>&1 || true; }
    a10_count() { a10_cli "$1" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*'; }

    # --- (a) 3,900 rows: 487 or 488 in each home page, so the first inserts fill them and the rest go to
    #     overflow pages, all eight clients into the same page at a time
    A10_I="$TEST_DIR/a10_ins"; mkdir -p "$A10_I"
    a10_cli "$A10_I" bench-ops 3900 | grep -q "निवेशाः 3900 "
    a10_front "$A10_I" 19150
    printf '%s\n' '\set k random(1000000, 1999999999)' '\set k2 :k + 1' 'BEGIN;' 'INSERT INTO t VALUES (:k, 1, 1);' 'INSERT INTO t VALUES (:k2, 1, 1);' 'COMMIT;' > "$TEST_DIR/a10_ins.sql"
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19150 -U x -n -c 8 -j 8 -t 60 --failures-detailed -f "$TEST_DIR/a10_ins.sql" kosha > "$TEST_DIR/a10_ins.out" 2>&1 || true
    grep -q "number of transactions actually processed: 480/480" "$TEST_DIR/a10_ins.out"
    if grep -q "number of failed transactions: [1-9]" "$TEST_DIR/a10_ins.out"; then false; fi
    A10_SUM=$(a10_q 19150 -c "SELECT COUNT(*), SUM(val1) FROM t;")
    [ "$(echo "$A10_SUM" | cut -d'|' -f1)" = "4860" ]
    # the transfer checker, each transfer with two inserts: committed rows all there, refused ones not
    python3 tools/sessions/txn_check.py 127.0.0.1 19150 8 6 6 900000 insert > "$TEST_DIR/a10_chk.out" 2>&1 || true
    grep -q "| failures 0 |" "$TEST_DIR/a10_chk.out"
    grep -q "| serialization failures 0 |" "$TEST_DIR/a10_chk.out"
    grep -q "^rows inserted [1-9]" "$TEST_DIR/a10_chk.out"
    A10_SUM=$(a10_q 19150 -c "SELECT COUNT(*), SUM(val1) FROM t;")
    sleep 0.6
    [ "$(a10_stat "$A10_I" full_reloads)" -eq 0 ]
    a10_stop
    # no page holds more than 512 rows: the CLI loads every page and counts the same rows
    [ "$(a10_count "$A10_I")" = "पङ्क्तिगणः $(echo "$A10_SUM" | cut -d'|' -f1) | योगफलम् $(echo "$A10_SUM" | cut -d'|' -f2)" ]

    # --- (b) a manifest over 1,280 octets: 160 CLI writes (one transaction id each), then 3,900 rows (v0.9.11; was 3,500)
    A10_M="$TEST_DIR/a10_manifest"; mkdir -p "$A10_M"
    # v0.9.11: 3,900 (with the 160 rows above about 507 in each home page), so the first few inserts bring an
    # overflow page into use while the 7 updating clients run (see tests/groups/sessions3.sh (f)).
    # v0.9.23: the CLI places rows on page id mod 64, where all 64 pages are in use from the start, so the
    # directory is one the v0.9.22 CLI wrote this way: tests/fixtures/rows8_4060_v0922.tgz
    tar -C "$A10_M" -xzf tests/fixtures/rows8_4060_v0922.tgz
    [ "$(wc -c < "$A10_M/कोषसूची" | tr -d ' ')" -gt 1280 ]
    A10_BASE=$(a10_cli "$A10_M" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]*' | cut -d' ' -f2)
    [ "$A10_BASE" -ge 4060 ]
    a10_front "$A10_M" 19151
    seq 100001 101500 | sed 's/.*/INSERT INTO t VALUES (&, 1, 1);/' > "$TEST_DIR/a10_manifest_ins.sql"
    printf '%s\n' '\set a random(1, 950)' '\set b :a + random(1, 50)' '\set d random(1, 5000)' 'BEGIN;' 'UPDATE t SET val1 = :d WHERE id = :a;' 'SELECT * FROM t WHERE id = :a;' 'UPDATE t SET val1 = :d WHERE id = :b;' 'COMMIT;' > "$TEST_DIR/a10_manifest.sql"
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19151 -U x -n -c 1 -j 1 -t 1 -f "$TEST_DIR/a10_manifest_ins.sql" kosha > "$TEST_DIR/a10_manifest_ins.out" 2>&1 &
    A10_INS=$!
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19151 -U x -n -c 7 -j 7 -t 300 --failures-detailed -f "$TEST_DIR/a10_manifest.sql" kosha > "$TEST_DIR/a10_manifest.out" 2>&1 || true
    wait "$A10_INS" || true
    grep -q "number of transactions actually processed: 1/1" "$TEST_DIR/a10_manifest_ins.out"
    grep -q "number of transactions actually processed: 2100/2100" "$TEST_DIR/a10_manifest.out"
    grep -q "number of failed transactions: 0 " "$TEST_DIR/a10_manifest.out"
    A10_SUM=$(a10_q 19151 -c "SELECT COUNT(*), SUM(val1) FROM t;")
    sleep 0.6
    [ "$(a10_stat "$A10_M" manifest_reloads)" -ge 1 ]
    [ "$(a10_stat "$A10_M" full_reloads)" -eq 0 ]
    a10_stop
    [ "$(echo "$A10_SUM" | cut -d'|' -f1)" = "$((A10_BASE + 1500))" ]
    [ "$(a10_count "$A10_M")" = "पङ्क्तिगणः $((A10_BASE + 1500)) | योगफलम् $(echo "$A10_SUM" | cut -d'|' -f2)" ]

    # --- (c) val2 + n / val2 - n
    A10_V="$TEST_DIR/a10_val2"; mkdir -p "$A10_V"
    a10_cli "$A10_V" > /dev/null
    a10_front "$A10_V" 19152
    for i in 1 2 3 4 5 6 7 8; do echo "INSERT INTO t VALUES ($((66000 + i)), 100, 10);"; done > "$TEST_DIR/a10_seed.sql"
    a10_q 19152 -f "$TEST_DIR/a10_seed.sql" > /dev/null
    A10_OUT=$(a10_q 19152 -c "UPDATE t SET val2 = val2 + 5 WHERE id = 66001;" -c "UPDATE t SET val2 = val2 - 12 WHERE id = 66001;" -c "UPDATE t SET val2 = val2 + -1 WHERE id = 66001;" -c "SELECT * FROM t WHERE id = 66001;" | tr '\n' ' ')
    [ "$A10_OUT" = "UPDATE 1 UPDATE 1 UPDATE 1 66001|100|2 " ]
    [ "$(a10_q 19152 -c "UPDATE t SET val2 = val2 + 1 WHERE id = 66999;")" = "UPDATE 0" ]
    [[ "$(a10_q 19152 -c "UPDATE t SET val2 = val2 - 11 WHERE id = 66002;")" == *"integer out of range"* ]]
    [[ "$(a10_q 19152 -c "UPDATE t SET val2 = val2 + 2147483647 WHERE id = 66002;")" == *"integer out of range"* ]]
    # still refused: the other column without +/- n, other operators (v0.9.11 accepts val2 = n and
    # val2 = val1 +/- n, val1 = val2 +/- n: tests/groups/x11_sessions.sh)
    [[ "$(a10_q 19152 -c "UPDATE t SET val2 = val1 WHERE id = 66002;")" == *"ERROR"* ]]
    [[ "$(a10_q 19152 -c "UPDATE t SET val1 = val2 WHERE id = 66002;")" == *"ERROR"* ]]
    [[ "$(a10_q 19152 -c "UPDATE t SET val2 = val1 * 2 WHERE id = 66002;")" == *"ERROR"* ]]
    [[ "$(a10_q 19152 -c "UPDATE t SET val2 = val2 * 2 WHERE id = 66002;")" == *"ERROR"* ]]
    [ "$(a10_q 19152 -c "SELECT * FROM t WHERE id = 66002;")" = "66002|100|10" ]
    A10_OUT=$(a10_q 19152 -c "BEGIN;" -c "UPDATE t SET val2 = val2 + 7 WHERE id = 66003;" -c "SELECT val2 FROM t WHERE id = 66003;" -c "ROLLBACK;" -c "SELECT val2 FROM t WHERE id = 66003;" | tr '\n' ' ')
    [ "$A10_OUT" = "BEGIN UPDATE 1 17 ROLLBACK 10 " ]
    printf 'UPDATE t SET val2 = val2 + $1 WHERE id = $2 \\bind 20 66004 \\g\nUPDATE t SET val2 = val2 - $1 WHERE id = $2 \\bind 5 66004 \\g\nSELECT val2 FROM t WHERE id = $1 \\bind 66004 \\g\n' > "$TEST_DIR/a10_ext.sql"
    [ "$(a10_q 19152 -f "$TEST_DIR/a10_ext.sql" | tr '\n' ' ')" = "UPDATE 1 UPDATE 1 25 " ]
    # 8 clients add 1 to val2 of 4 rows and 1 to val1 of 4 others, in transactions that overlap: nothing lost
    printf '%s\n' '\set a random(66005, 66008)' '\set b random(66001, 66004)' 'BEGIN;' 'UPDATE t SET val2 = val2 + 1 WHERE id = :a;' 'UPDATE t SET val1 = val1 + 1 WHERE id = :b;' 'COMMIT;' > "$TEST_DIR/a10_v2.sql"
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19152 -U x -n -c 8 -j 8 -t 25 --failures-detailed -f "$TEST_DIR/a10_v2.sql" kosha > "$TEST_DIR/a10_v2.out" 2>&1 || true
    grep -q "number of transactions actually processed: 200/200" "$TEST_DIR/a10_v2.out"
    # SUM(val2) is not supported: the four rows one by one, added up here
    [ "$(a10_q 19152 -c "SELECT val2 FROM t WHERE id = 66005;" -c "SELECT val2 FROM t WHERE id = 66006;" -c "SELECT val2 FROM t WHERE id = 66007;" -c "SELECT val2 FROM t WHERE id = 66008;" | awk '{s += $1} END {print s}')" = "240" ]
    [ "$(a10_q 19152 -c "SELECT SUM(val1) FROM t WHERE id BETWEEN 66001 AND 66004;")" = "600" ]
    sleep 0.6
    [ "$(a10_stat "$A10_V" full_reloads)" -eq 0 ]
    a10_stop
    # new server processes read the same values from the files
    a10_front "$A10_V" 19154
    [ "$(a10_q 19154 -c "SELECT val2 FROM t WHERE id = 66004;" | tr '\n' ' ')" = "25 " ]
    [ "$(a10_q 19154 -c "SELECT val2 FROM t WHERE id = 66005;" -c "SELECT val2 FROM t WHERE id = 66006;" -c "SELECT val2 FROM t WHERE id = 66007;" -c "SELECT val2 FROM t WHERE id = 66008;" | awk '{s += $1} END {print s}')" = "240" ]
    a10_stop
    # a role below ADMIN: within its own department, val2 + 0 only; moving the row out is 42501
    A10_R="$TEST_DIR/a10_rls"; mkdir -p "$A10_R"
    a10_cli "$A10_R" > /dev/null
    a10_cli "$A10_R" auth-init root 'A10-Root-1' 64 | grep -q "अधिकारप्रारम्भः | 1"
    a10_front "$A10_R" 19153
    PGPASSWORD='A10-Root-1' "$PG_BIN/psql" "host=127.0.0.1 port=19153 user=root dbname=kosha sslmode=disable" -At -c "CREATE ROLE dan WRITER DEPT 1 PASSWORD 'dan-pass-1';" -c "INSERT INTO t VALUES (67001, 5, 1);" -c "INSERT INTO t VALUES (67002, 5, 2);" > "$TEST_DIR/a10_rls0.out" 2>&1 || true
    if grep -q "ERROR" "$TEST_DIR/a10_rls0.out"; then false; fi
    A10_OUT=$(PGPASSWORD='dan-pass-1' "$PG_BIN/psql" "host=127.0.0.1 port=19153 user=dan dbname=kosha sslmode=disable" -At -c "UPDATE t SET val2 = val2 + 0 WHERE id = 67001;" -c "UPDATE t SET val2 = val2 + 1 WHERE id = 67001;" -c "UPDATE t SET val2 = val2 - 1 WHERE id = 67002;" 2>&1 | tr '\n' ' ' || true)
    [ "$A10_OUT" = "UPDATE 1 ERROR:  access denied UPDATE 0 " ]
    A10_OUT=$(PGPASSWORD='A10-Root-1' "$PG_BIN/psql" "host=127.0.0.1 port=19153 user=root dbname=kosha sslmode=disable" -At -c "UPDATE t SET val2 = val2 + 1 WHERE id = 67001;" -c "SELECT val2 FROM t WHERE id = 67001;" 2>&1 | tr '\n' ' ' || true)
    [ "$A10_OUT" = "UPDATE 1 2 " ]
    a10_stop
    echo "✓ Test 60 (a10_sessions): table t under kosha-front --sessions: inserts of open transactions into the same nearly full page all commit (pgbench 8 clients, transfer checker with inserts), a manifest over 1,280 octets re-read alone (no full reload, no 40001), UPDATE t SET val2 = val2 ± n (simple & extended protocol, 22003, department rule 42501, 8 clients overlapping) verified!"
else
    echo "✓ Test 60 (a10_sessions): table t under kosha-front --sessions skipped (needs psql)"
fi
