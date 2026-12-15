# Test group "sessions2" (v0.9.8): transactions of several sessions that overlap (kosha-front --sessions),
# row locks kept by the front end, and the keep-alive of a TLS pass-through session.
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 16520-16539.
if [ -n "$PG_BIN" ]; then
    S2_D="$TEST_DIR/s2_data"; mkdir -p "$S2_D"
    YANTRA_STEPS=20000000 YANTRA_FILES="$S2_D" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    s2_front() {  # s2_front <dir> <port> [args]: starts a front end with 8 sessions, pid in S2_FRONT
        local dir="$1" port="$2"; shift 2
        : > "$TEST_DIR/s2_front_$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" --stats-file "$dir/.stats" "$@" > /dev/null 2> "$TEST_DIR/s2_front_$port.err" &
        S2_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/s2_front_$port.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/s2_front_$port.err"
    }
    s2_conn() { echo "host=127.0.0.1 port=$1 user=x dbname=kosha sslmode=disable"; }
    s2_stat() { sed -n "s/^$2 //p" "$1/.stats"; }
    s2_q() { "$PG_BIN/psql" "$(s2_conn "$1")" -Atc "$2" 2>&1; }
    # wait (at most 20 s) until the transaction started in the background has run its first statement
    s2_go() { for _ in $(seq 1 400); do [ -e "$TEST_DIR/s2_go" ] && break; sleep 0.05; done; rm -f "$TEST_DIR/s2_go"; sleep 0.2; }

    s2_front "$S2_D" 16520
    for i in 1 2 3 4 5 6; do echo "INSERT INTO t VALUES ($((60000 + i)), 100, 1);"; done > "$TEST_DIR/s2_seed.sql"
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_seed.sql" > /dev/null 2>&1

    # (a) two transactions on different rows run side by side: B begins, writes and commits while A, which
    #     began first and has written another row, is still open; nobody sees A's row before its COMMIT.
    #     A commits only when the test releases it (v0.9.29): a fixed 3 s sleep ran out before the checks
    #     on a loaded machine, and the check of A's row then saw it committed
    printf 'BEGIN;\nUPDATE t SET val1 = 111 WHERE id = 60001;\n\\! touch %s\n\\! for i in $(seq 1 600); do [ -e %s ] && break; sleep 0.05; done\nCOMMIT;\n' "$TEST_DIR/s2_go" "$TEST_DIR/s2_release" > "$TEST_DIR/s2_a.sql"
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_a.sql" > "$TEST_DIR/s2_a.out" 2>&1 &
    S2_A=$!
    s2_go
    S2_B=$("$PG_BIN/psql" "$(s2_conn 16520)" -At -c "BEGIN;" -c "UPDATE t SET val1 = 222 WHERE id = 60002;" -c "SELECT val1 FROM t WHERE id = 60002;" -c "COMMIT;" 2>&1 | tr '\n' ' ')
    [ "$S2_B" = "BEGIN UPDATE 1 222 COMMIT " ]
    # A is still open: B's row is committed and visible, A's is not
    [ "$(s2_q 16520 'SELECT id, val1 FROM t WHERE id = 60002;')" = "60002|222" ]
    [ "$(s2_q 16520 'SELECT id, val1 FROM t WHERE id = 60001;')" = "60001|100" ]
    kill -0 "$S2_A"
    touch "$TEST_DIR/s2_release"
    wait "$S2_A"
    rm -f "$TEST_DIR/s2_release"
    [ "$(tr '\n' ' ' < "$TEST_DIR/s2_a.out")" = "BEGIN UPDATE 1 COMMIT " ]
    [ "$(s2_q 16520 'SELECT id, val1 FROM t WHERE id = 60001;')" = "60001|111" ]

    # (b) the same row: B's UPDATE waits for A's COMMIT (a row lock), then runs on the committed row. A
    #     single-row SELECT inside B sees A's value once B has the row; SELECT .. FOR UPDATE is accepted.
    #     In (b) to (f) B waits in the foreground, so A still holds its rows for a fixed time; v0.9.29 made
    #     those times 2.5-3x longer (a psql call took 1.3-1.6 s on a loaded machine instead of 0.7 s)
    printf 'BEGIN;\nUPDATE t SET val1 = 333 WHERE id = 60003;\n\\! touch %s\n\\! sleep 8\nCOMMIT;\n' "$TEST_DIR/s2_go" > "$TEST_DIR/s2_a.sql"
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_a.sql" > "$TEST_DIR/s2_a.out" 2>&1 &
    S2_A=$!
    s2_go
    S2_T0=$(python3 -c 'import time; print(int(time.time() * 1000))')
    S2_B=$("$PG_BIN/psql" "$(s2_conn 16520)" -At -c "BEGIN;" -c "SELECT val1 FROM t WHERE id = 60003 FOR UPDATE;" -c "UPDATE t SET val1 = 334 WHERE id = 60003;" -c "COMMIT;" 2>&1 | tr '\n' ' ')
    S2_T1=$(python3 -c 'import time; print(int(time.time() * 1000))')
    wait "$S2_A"
    [ "$S2_B" = "BEGIN 333 UPDATE 1 COMMIT " ]
    [ $((S2_T1 - S2_T0)) -ge 500 ]
    [ "$(s2_q 16520 'SELECT id, val1 FROM t WHERE id = 60003;')" = "60003|334" ]
    sleep 0.6
    [ "$(s2_stat "$S2_D" lock_waits)" -ge 1 ]
    # a statement outside BEGIN.. waits for the row in the same way
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_a.sql" > /dev/null 2>&1 &
    S2_A=$!
    s2_go
    [ "$(s2_q 16520 'UPDATE t SET val1 = 335 WHERE id = 60003;')" = "UPDATE 1" ]
    wait "$S2_A"
    [ "$(s2_q 16520 'SELECT id, val1 FROM t WHERE id = 60003;')" = "60003|335" ]

    # (c) deadlock: A holds 60004 and wants 60005, B holds 60005 and wants 60004. One of them is refused
    #     with 40P01 and its transaction is failed until ROLLBACK; the other commits
    printf 'BEGIN;\nUPDATE t SET val1 = 1 WHERE id = 60004;\n\\! touch %s\n\\! sleep 6\nUPDATE t SET val1 = 1 WHERE id = 60005;\nCOMMIT;\n' "$TEST_DIR/s2_go" > "$TEST_DIR/s2_d1.sql"
    printf 'BEGIN;\nUPDATE t SET val1 = 2 WHERE id = 60005;\n\\! sleep 6\nUPDATE t SET val1 = 2 WHERE id = 60004;\nSELECT 1;\nCOMMIT;\n' > "$TEST_DIR/s2_d2.sql"
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_d1.sql" > "$TEST_DIR/s2_d1.out" 2>&1 &
    S2_A=$!
    s2_go
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_d2.sql" > "$TEST_DIR/s2_d2.out" 2>&1 || true
    wait "$S2_A" || true
    [ "$(cat "$TEST_DIR/s2_d1.out" "$TEST_DIR/s2_d2.out" | grep -c 'deadlock detected')" -eq 1 ]
    [ "$(cat "$TEST_DIR/s2_d1.out" "$TEST_DIR/s2_d2.out" | grep -c '^COMMIT$')" -eq 1 ]
    [ "$(cat "$TEST_DIR/s2_d1.out" "$TEST_DIR/s2_d2.out" | grep -c '^ROLLBACK$')" -eq 1 ]
    S2_V4=$(s2_q 16520 'SELECT val1 FROM t WHERE id = 60004;'); S2_V5=$(s2_q 16520 'SELECT val1 FROM t WHERE id = 60005;')
    [ "$S2_V4" = "$S2_V5" ]
    [ "$S2_V4" != "100" ]
    sleep 0.6
    [ "$(s2_stat "$S2_D" deadlocks)" -ge 1 ]

    # (d) a statement that cannot be tied to one row runs alone: inside BEGIN.. it waits for the open
    #     transactions of other sessions, and they for it
    printf 'BEGIN;\nUPDATE t SET val1 = 600 WHERE id = 60006;\n\\! touch %s\n\\! sleep 6\nCOMMIT;\n' "$TEST_DIR/s2_go" > "$TEST_DIR/s2_a.sql"
    "$PG_BIN/psql" "$(s2_conn 16520)" -At -f "$TEST_DIR/s2_a.sql" > /dev/null 2>&1 &
    S2_A=$!
    s2_go
    S2_B=$("$PG_BIN/psql" "$(s2_conn 16520)" -At -c "BEGIN;" -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 60006 AND 60006;" -c "COMMIT;" 2>&1 | tr '\n' ' ')
    wait "$S2_A"
    [ "$S2_B" = "BEGIN 1|600 COMMIT " ]
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true

    # (e) --lock-timeout: a statement that waits longer for a row is refused with 55P03
    s2_front "$S2_D" 16521 --lock-timeout 1
    printf 'BEGIN;\nUPDATE t SET val1 = 601 WHERE id = 60006;\n\\! touch %s\n\\! sleep 10\nCOMMIT;\n' "$TEST_DIR/s2_go" > "$TEST_DIR/s2_a.sql"
    "$PG_BIN/psql" "$(s2_conn 16521)" -At -f "$TEST_DIR/s2_a.sql" > /dev/null 2>&1 &
    S2_A=$!
    s2_go
    S2_B=$(s2_q 16521 'UPDATE t SET val1 = 602 WHERE id = 60006;' || true)
    [[ "$S2_B" == *"canceling statement due to lock timeout"* ]]
    wait "$S2_A"
    [ "$(s2_q 16521 'SELECT val1 FROM t WHERE id = 60006;')" = "601" ]
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true

    # (f) --serial-transactions keeps the behaviour of v0.9.7: a reader waits for an open transaction
    s2_front "$S2_D" 16522 --serial-transactions
    printf 'BEGIN;\nINSERT INTO t VALUES (60011, 1, 7);\n\\! touch %s\n\\! sleep 6\nINSERT INTO t VALUES (60012, 1, 7);\nCOMMIT;\n' "$TEST_DIR/s2_go" > "$TEST_DIR/s2_a.sql"
    "$PG_BIN/psql" "$(s2_conn 16522)" -At -f "$TEST_DIR/s2_a.sql" > /dev/null 2>&1 &
    S2_A=$!
    s2_go
    [ "$(s2_q 16522 'SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 60011 AND 60012;' | cut -d'|' -f1)" = "2" ]
    wait "$S2_A"
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true

    # (g) the checker: 8 sessions move amounts between a few rows in transactions that meet on the same
    #     rows, with readers beside them. No lost update, no dirty read, no half transaction; simple and
    #     extended protocol; also with row changes that are wrong (caught by the page checksum: the page is
    #     read again and the transaction's own changes are made once more) and with no row changes at all
    s2_front "$S2_D" 16523
    python3 tools/sessions/txn_check.py 127.0.0.1 16523 8 4 6 810000 forupdate ordered > "$TEST_DIR/s2_chk1.out" 2>&1
    python3 tools/sessions/txn_check.py 127.0.0.1 16523 8 3 4 820000 > "$TEST_DIR/s2_chk2.out" 2>&1
    python3 tools/sessions/txn_check.py 127.0.0.1 16523 8 4 6 830000 extended forupdate > "$TEST_DIR/s2_chk3.out" 2>&1
    for n in 1 2 3; do grep -q "| failures 0 |" "$TEST_DIR/s2_chk$n.out"; done
    [ "$(sed -n 's/^transfers committed \([0-9]*\) .*/\1/p' "$TEST_DIR/s2_chk1.out")" -ge 50 ]
    [ "$(sed -n 's/^transfers committed \([0-9]*\) .*/\1/p' "$TEST_DIR/s2_chk3.out")" -ge 20 ]
    grep -q "| serialization failures 0 |" "$TEST_DIR/s2_chk1.out"
    sleep 0.6
    [ "$(s2_stat "$S2_D" row_change_turns)" -ge 50 ]
    [ "$(s2_stat "$S2_D" page_reloads)" -eq 0 ]
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true
    s2_front "$S2_D" 16524 --spoil-row-changes
    python3 tools/sessions/txn_check.py 127.0.0.1 16524 8 3 6 840000 forupdate ordered > "$TEST_DIR/s2_chk4.out" 2>&1
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true
    s2_front "$S2_D" 16525 --no-row-changes
    python3 tools/sessions/txn_check.py 127.0.0.1 16525 8 3 6 850000 forupdate ordered > "$TEST_DIR/s2_chk5.out" 2>&1
    S2_SUM=$(s2_q 16525 'SELECT COUNT(*), SUM(val1) FROM t;')
    kill "$S2_FRONT" 2>/dev/null || true; wait "$S2_FRONT" 2>/dev/null || true
    for n in 4 5; do grep -q "| failures 0 |" "$TEST_DIR/s2_chk$n.out"; grep -q "| serialization failures 0 |" "$TEST_DIR/s2_chk$n.out"; done
    # the CLI engine reads the same rows from the files
    S2_CLI=$(YANTRA_STEPS=2000000000 YANTRA_FILES="$S2_D" sassembly-run build/kosha_t1.elf select 0 2>/dev/null | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*')
    [ "$S2_CLI" = "पङ्क्तिगणः $(echo "$S2_SUM" | cut -d'|' -f1) | योगफलम् $(echo "$S2_SUM" | cut -d'|' -f2)" ]
    if pgrep -f "yantra-run --files $S2_D " > /dev/null; then false; fi

    # (h) TLS passed through to the server: a client that is silent for 40 s is kept (the front end puts an
    #     empty record between the client's TLS records; the server drops it)
    if command -v openssl > /dev/null 2>&1; then
        S2_P="$TEST_DIR/s2_pass"; mkdir -p "$S2_P/d" "$S2_P/c"
        YANTRA_STEPS=20000000 YANTRA_FILES="$S2_P/d" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
        ./scripts/kosha-front --make-cert "$S2_P/c" --cert-type ecdsa > /dev/null 2>&1
        ./scripts/kosha-serve --data "$S2_P/d" --port 16526 --front 127.0.0.1:16527 --engine-tls --tls-cert "$S2_P/c/kosha-front.crt" --tls-key "$S2_P/c/kosha-front.key" --idle-timeout 0 > "$S2_P/out" 2> "$S2_P/err" &
        S2_PID=$!
        for _ in $(seq 1 400); do grep -q "kosha-front: listening" "$S2_P/err" 2>/dev/null && grep -q "socket: listening" "$S2_P/err" 2>/dev/null && break; sleep 0.05; done
        printf 'INSERT INTO t VALUES (61, 6, 1);\n\\! sleep 40\nSELECT * FROM t WHERE id = 61;\n' > "$S2_P/idle.sql"
        S2_IDLE=$("$PG_BIN/psql" "host=127.0.0.1 port=16527 user=x dbname=kosha sslmode=require" -At -f "$S2_P/idle.sql" 2>&1 | tr '\n' ' ')
        kill "$S2_PID" 2>/dev/null || true; wait "$S2_PID" 2>/dev/null || true
        [ "$S2_IDLE" = "INSERT 0 1 61|6|1 " ]
    fi
    echo "✓ Test 49: transactions of several sessions overlap (row locks in the front end, deadlock 40P01, lock timeout 55P03, SELECT .. FOR UPDATE, readers see committed rows only; transfer checker with 8 sessions: no lost update, no dirty read, simple & extended protocol, also with wrong or no row changes) & a TLS pass-through session idle for 40 s is kept!"
else
    echo "✓ Test 49: overlapping transactions skipped (needs psql)"
fi
