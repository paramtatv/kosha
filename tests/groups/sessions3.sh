# Test group "sessions3" (v0.9.9): table t under kosha-front --sessions.
#  (a) UPDATE t SET val1 = val1 + n | val1 - n WHERE id = k: simple and extended protocol, inside and outside
#      BEGIN..; a result outside 0..2147483647 is refused with 22003 and fails the transaction
#  (b) the transfer checker with such UPDATEs (one row each, no lock upgrade): no failure, few deadlocks
#  (c) with a master key, a transaction does not make the other sessions read every page again
#  (d) lazy loading stays on inside an overlapping transaction (6,000 rows)
#  (e) a SELECT of another store and a one-row join inside overlapping transactions: no 40P01
#  (f) one session's inserts bring pages into use (the manifest is rewritten) while 7 other sessions' transactions
#      have written rows: those sessions read the manifest alone (no full reload, no 40001); the CLI reads the same rows
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 18150-18159.
if [ -n "$PG_BIN" ]; then
    s3_front() {  # s3_front <dir> <port> [args]: starts a front end with 8 sessions, pid in S3_FRONT
        local dir="$1" port="$2"; shift 2
        : > "$TEST_DIR/s3_front_$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" --stats-file "$dir/.stats" "$@" > /dev/null 2> "$TEST_DIR/s3_front_$port.err" &
        S3_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/s3_front_$port.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/s3_front_$port.err"
    }
    s3_stop() { kill "$S3_FRONT" 2>/dev/null || true; wait "$S3_FRONT" 2>/dev/null || true; }
    s3_conn() { echo "host=127.0.0.1 port=$1 user=x dbname=kosha sslmode=disable"; }
    s3_stat() { sed -n "s/^$2 //p" "$1/.stats"; }
    s3_q() { "$PG_BIN/psql" "$(s3_conn "$1")" -At "${@:2}" 2>&1 || true; }
    s3_cli() { local dir="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" 2>&1 || true; }

    # --- (a) val1 + n / val1 - n
    S3_D="$TEST_DIR/s3_data"; mkdir -p "$S3_D"
    s3_cli "$S3_D" > /dev/null
    s3_front "$S3_D" 18150
    for i in 1 2 3 4; do echo "INSERT INTO t VALUES ($((63000 + i)), 100, 1);"; done > "$TEST_DIR/s3_seed.sql"
    s3_q 18150 -f "$TEST_DIR/s3_seed.sql" > /dev/null
    S3_OUT=$(s3_q 18150 -c "UPDATE t SET val1 = val1 + 5 WHERE id = 63001;" -c "UPDATE t SET val1 = val1 - 25 WHERE id = 63001;" -c "UPDATE t SET val1 = val1 + -3 WHERE id = 63001;" -c "SELECT * FROM t WHERE id = 63001;" | tr '\n' ' ')
    [ "$S3_OUT" = "UPDATE 1 UPDATE 1 UPDATE 1 63001|77|1 " ]
    # no such row: nothing changed
    [ "$(s3_q 18150 -c "UPDATE t SET val1 = val1 + 1 WHERE id = 63999;")" = "UPDATE 0" ]
    # out of range, both ways; the row keeps its value
    S3_OUT=$(s3_q 18150 -c "UPDATE t SET val1 = val1 + 2147483647 WHERE id = 63002;")
    [[ "$S3_OUT" == *"integer out of range"* ]]
    S3_OUT=$(s3_q 18150 -c "UPDATE t SET val1 = val1 - 101 WHERE id = 63002;")
    [[ "$S3_OUT" == *"integer out of range"* ]]
    [ "$(s3_q 18150 -c "SELECT val1 FROM t WHERE id = 63002;")" = "100" ]
    # inside BEGIN..: the refusal fails the transaction until ROLLBACK; the earlier UPDATE is undone
    S3_OUT=$(s3_q 18150 -c "BEGIN;" -c "UPDATE t SET val1 = val1 + 7 WHERE id = 63003;" -c "UPDATE t SET val1 = val1 - 1000 WHERE id = 63003;" -c "SELECT 1;" -c "ROLLBACK;" | tr '\n' ' ')
    [[ "$S3_OUT" == *"integer out of range"* ]]
    [[ "$S3_OUT" == *"current transaction is aborted"* ]]
    [ "$(s3_q 18150 -c "SELECT val1 FROM t WHERE id = 63003;")" = "100" ]
    S3_OUT=$(s3_q 18150 -c "BEGIN;" -c "UPDATE t SET val1 = val1 + 7 WHERE id = 63003;" -c "SELECT val1 FROM t WHERE id = 63003;" -c "COMMIT;" | tr '\n' ' ')
    [ "$S3_OUT" = "BEGIN UPDATE 1 107 COMMIT " ]
    # extended protocol with bound values
    printf 'UPDATE t SET val1 = val1 + $1 WHERE id = $2 \\bind -20 63004 \\g\nUPDATE t SET val1 = val1 - $1 WHERE id = $2 \\bind 10 63004 \\g\nSELECT val1 FROM t WHERE id = $1 \\bind 63004 \\g\n' > "$TEST_DIR/s3_ext.sql"
    [ "$(s3_q 18150 -f "$TEST_DIR/s3_ext.sql" | tr '\n' ' ')" = "UPDATE 1 UPDATE 1 70 " ]
    # other expressions are still refused as before
    [[ "$(s3_q 18150 -c "UPDATE t SET val1 = val1 * 7 WHERE id = 63004;")" == *"ERROR"* ]]
    [[ "$(s3_q 18150 -c "UPDATE t SET val1 = val2 WHERE id = 63004;")" == *"ERROR"* ]]
    [ "$(s3_q 18150 -c "SELECT val1 FROM t WHERE id = 63004;")" = "70" ]
    S3_SUM=$(s3_q 18150 -c "SELECT COUNT(*), SUM(val1) FROM t;")
    s3_stop
    # the CLI engine reads the same rows from the files
    [ "$(s3_cli "$S3_D" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*')" = "पङ्क्तिगणः $(echo "$S3_SUM" | cut -d'|' -f1) | योगफलम् $(echo "$S3_SUM" | cut -d'|' -f2)" ]

    # --- (b) the checker with val1 - x / val1 + x: no failure; taken in key order, (almost) no deadlock
    s3_front "$S3_D" 18151
    # v0.9.11: 8 s and "commits happen" instead of 4 s and at least 50 commits: at a load average of 50 the eight
    # sessions committed nothing in 4 s (their server processes were still starting), and the suite stopped here
    # without a message
    python3 tools/sessions/txn_check.py 127.0.0.1 18151 8 8 6 860000 increment > "$TEST_DIR/s3_chk1.out" 2>&1
    python3 tools/sessions/txn_check.py 127.0.0.1 18151 8 3 6 870000 increment extended > "$TEST_DIR/s3_chk2.out" 2>&1
    python3 tools/sessions/txn_check.py 127.0.0.1 18151 8 3 6 880000 increment ordered > "$TEST_DIR/s3_chk3.out" 2>&1
    for n in 1 2 3; do grep -q "| failures 0 |" "$TEST_DIR/s3_chk$n.out"; done
    [ "$(sed -n 's/^transfers committed \([0-9]*\) .*/\1/p' "$TEST_DIR/s3_chk1.out")" -ge 1 ]
    # a scan transaction of the checker may still upgrade its table lock, so not exactly 0
    [ "$(sed -n 's/.*| deadlocks \([0-9]*\) |.*/\1/p' "$TEST_DIR/s3_chk3.out")" -le 20 ]
    s3_stop

    # --- (c) master key: the key marker rewritten by a session is not a change of the data
    S3_K="$TEST_DIR/s3_keyed"; mkdir -p "$S3_K"
    s3_cli "$S3_K" tde-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" | grep -q "मुख्यकुञ्जीनिर्माणम् | 1"
    s3_cli "$S3_K" > /dev/null
    s3_front "$S3_K" 18152
    python3 tools/sessions/txn_check.py 127.0.0.1 18152 8 4 6 890000 forupdate > "$TEST_DIR/s3_chk4.out" 2>&1
    grep -q "| failures 0 |" "$TEST_DIR/s3_chk4.out"
    sleep 0.6
    [ "$(s3_stat "$S3_K" full_reloads)" -eq 0 ]
    s3_stop

    # --- (d) 6,000 rows: a transaction (BEGIN; SELECT; UPDATE; COMMIT) in a new session reads a few pages,
    #     not all twelve (v0.9.8 loaded every page at the first overlapping BEGIN: about 6 times the cost)
    S3_L="$TEST_DIR/s3_lazy"; mkdir -p "$S3_L"
    s3_cli "$S3_L" bench-ops 6000 | grep -q "निवेशाः 6000 "
    s3_steps() { cat "$1"/session.*.err 2>/dev/null | awk '/^steps:/{n++; s+=$2} END{if (n) printf "%d", s / n; else print 0}'; }
    for S3_PH in warm point txn; do
        mkdir -p "$TEST_DIR/s3_log_$S3_PH"
        s3_front "$S3_L" 18153 --session-log-dir "$TEST_DIR/s3_log_$S3_PH"
        for i in 1 2 3 4 5 6 7 8 9 10; do
            k=$((i * 550))
            if [ "$S3_PH" = txn ]; then
                S3_OUT=$(s3_q 18153 -c "BEGIN;" -c "SELECT val2 FROM t WHERE id = $k;" -c "UPDATE t SET val1 = 7 WHERE id = $k;" -c "COMMIT;" | tr '\n' ' ')
                [ "$S3_OUT" = "BEGIN 1 UPDATE 1 COMMIT " ]
            else
                [ "$(s3_q 18153 -c "SELECT val2 FROM t WHERE id = $k;")" = "1" ]
            fi
            if [ "$S3_PH" = warm ] && [ "$i" -ge 3 ]; then break; fi
        done
        sleep 0.5
        s3_stop
    done
    S3_POINT=$(s3_steps "$TEST_DIR/s3_log_point"); S3_TXN=$(s3_steps "$TEST_DIR/s3_log_txn")
    [ "$S3_POINT" -gt 0 ]
    [ "$S3_TXN" -gt 0 ]
    [ "$S3_TXN" -lt $((S3_POINT * 4)) ]
    [ "$(s3_cli "$S3_L" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]*')" = "पङ्क्तिगणः 6000" ]
    # --- (e) inside overlapping transactions that have written rows, a SELECT of a dynamic table (it does not
    #     name table t) and a join that keeps one row of t by its id take no lock on table t as a whole; 4
    #     clients at once, simple / extended / prepared (v0.9.8: 30 of 40 transactions refused with 40P01)
    S3_E="$TEST_DIR/s3_mix"; mkdir -p "$S3_E"
    s3_cli "$S3_E" > /dev/null
    s3_front "$S3_E" 18154
    S3_OUT=$(s3_q 18154 -c "CREATE TABLE pa (aid INT, abal INT);" -c "INSERT INTO pa VALUES (1, 10);" -c "INSERT INTO t VALUES (64001, 1, 1);" -c "INSERT INTO t VALUES (64002, 1, 1);" -c "INSERT INTO t VALUES (64003, 1, 2);" -c "INSERT INTO t VALUES (64004, 1, 2);")
    if grep -q "ERROR" <<< "$S3_OUT"; then false; fi
    printf '%s\n' '\set k 64001 + :client_id' 'BEGIN;' 'UPDATE t SET val1 = val1 + 1 WHERE id = :k;' 'SELECT abal FROM pa WHERE aid = 1;' 'SELECT t.id, d.budget FROM t JOIN depts d ON t.val2 = d.id WHERE t.id = :k;' 'COMMIT;' > "$TEST_DIR/s3_mix.sql"
    for S3_M in simple extended prepared; do
        "$PG_BIN/pgbench" -h 127.0.0.1 -p 18154 -U x -n -c 4 -j 2 -t 10 -M "$S3_M" --failures-detailed -f "$TEST_DIR/s3_mix.sql" kosha > "$TEST_DIR/s3_mix_$S3_M.out" 2>&1 || true
        grep -q "number of transactions actually processed: 40/40" "$TEST_DIR/s3_mix_$S3_M.out"
    done
    [ "$(s3_q 18154 -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 64001 AND 64004;")" = "4|124" ]
    sleep 0.6
    [ "$(s3_stat "$S3_E" deadlocks)" -eq 0 ]
    s3_stop
    # a scan of table t inside such a transaction still runs alone (Test 49 (d)); here: it is answered
    s3_front "$S3_E" 18155
    [ "$(s3_q 18155 -c "BEGIN;" -c "UPDATE t SET val1 = 1 WHERE id = 64001;" -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 64001 AND 64004;" -c "SELECT abal FROM pa WHERE aid = 1;" -c "COMMIT;" | tr '\n' ' ')" = "BEGIN UPDATE 1 4 10 COMMIT " ]
    s3_stop
    # --- (f) 4,060 rows (v0.9.11; was 3,500); one client inserts 1,500 new keys (they bring overflow pages into use, i.e. the manifest
    #     changes under open transactions) while 7 clients each update two rows per transaction. v0.9.8 read
    #     everything again in every other session (full_reloads) and failed those that had written with 40001
    S3_M="$TEST_DIR/s3_manifest"; mkdir -p "$S3_M"
    # v0.9.11: 4,060 rows (507-508 in each home page), so the first few inserts already bring an overflow page into
    # use. With 3,500 that took about 600 inserts, and on a loaded machine the inserting client (each INSERT takes the
    # turn alone, behind the COMMITs of the 7 others, which are served first) could reach them only after the 7 had
    # finished: no manifest change under open transactions, manifest_reloads 0, and the suite stopped here silently
    # v0.9.23: the CLI places rows on page id mod 64 (all 64 pages in use from the start), so the directory is
    # one the v0.9.22 CLI wrote: 160 single inserts, then bench-ops 3900 (tests/fixtures/rows8_4060_v0922.tgz,
    # shared with tests/groups/a10_sessions.sh (b)): 4,060 rows, about 507 on each home page
    tar -C "$S3_M" -xzf tests/fixtures/rows8_4060_v0922.tgz
    s3_front "$S3_M" 18156
    seq 100001 101500 | sed 's/.*/INSERT INTO t VALUES (&, 1, 1);/' > "$TEST_DIR/s3_manifest_ins.sql"
    printf '%s\n' '\set a random(1, 950)' '\set b :a + random(1, 50)' '\set d random(1, 5000)' 'BEGIN;' 'UPDATE t SET val1 = :d WHERE id = :a;' 'SELECT * FROM t WHERE id = :a;' 'UPDATE t SET val1 = :d WHERE id = :b;' 'COMMIT;' > "$TEST_DIR/s3_manifest.sql"
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 18156 -U x -n -c 1 -j 1 -t 1 -f "$TEST_DIR/s3_manifest_ins.sql" kosha > "$TEST_DIR/s3_manifest_ins.out" 2>&1 &
    S3_INS=$!
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 18156 -U x -n -c 7 -j 7 -t 300 --failures-detailed -f "$TEST_DIR/s3_manifest.sql" kosha > "$TEST_DIR/s3_manifest.out" 2>&1 || true
    wait "$S3_INS" || true
    grep -q "number of transactions actually processed: 1/1" "$TEST_DIR/s3_manifest_ins.out"
    grep -q "number of transactions actually processed: 2100/2100" "$TEST_DIR/s3_manifest.out"
    grep -q "number of failed transactions: 0 " "$TEST_DIR/s3_manifest.out"
    S3_SUM=$(s3_q 18156 -c "SELECT COUNT(*), SUM(val1) FROM t;")
    sleep 0.6
    [ "$(s3_stat "$S3_M" manifest_reloads)" -ge 1 ]
    [ "$(s3_stat "$S3_M" full_reloads)" -eq 0 ]
    s3_stop
    [ "$(echo "$S3_SUM" | cut -d'|' -f1)" = "5560" ]
    [ "$(s3_cli "$S3_M" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*')" = "पङ्क्तिगणः 5560 | योगफलम् $(echo "$S3_SUM" | cut -d'|' -f2)" ]
    # the per-process figures, for the log
    echo "  (6,000 rows under --sessions 8, instructions per session: point lookup $S3_POINT, BEGIN; SELECT; UPDATE; COMMIT $S3_TXN)"
    echo "✓ Test 51 (sessions3): table t under kosha-front --sessions: UPDATE t SET val1 = val1 ± n (simple & extended protocol, 22003 out of range), transfer checker with such UPDATEs (no failure), no full reloads with a master key, lazy loading inside overlapping transactions (6,000 rows), dynamic-table SELECTs & one-row joins inside overlapping transactions without 40P01 (pgbench -c 4, three protocols), pages coming into use under open transactions without 40001!"
else
    echo "✓ Test 51 (sessions3): table t under kosha-front --sessions skipped (needs psql)"
fi
