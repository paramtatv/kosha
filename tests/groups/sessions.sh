# Test group: several sessions at once (kosha-front --sessions), named prepared statements, and the
# ROLLBACK identity fix. Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 15790-15799.
if [ -n "$PG_BIN" ]; then
    MS_DIR="$TEST_DIR/sessions"
    mkdir -p "$MS_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$MS_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    ms_front() {  # ms_front <dir> <port> <sessions>
        ./scripts/kosha-front --listen "127.0.0.1:$2" --sessions "$3" --data "$1" > /dev/null 2> "$TEST_DIR/ms_front.err" &
        MS_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/ms_front.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/ms_front.err"
    }
    MS_CONN="host=127.0.0.1 port=15790 user=x dbname=kosha sslmode=disable"
    ms_front "$MS_DIR" 15790 8
    [ -s "$MS_DIR/.turn" ]
    MS_BASE=$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*) FROM t;" | cut -d'|' -f1)

    # (a) 6 psql sessions connected at the same time, each inserting 15 rows of its own in separate statements
    MS_PIDS=""
    for c in 1 2 3 4 5 6; do
        for i in $(seq 1 15); do echo "INSERT INTO t VALUES ($((c * 1000 + i)), $((c * 100 + i)), $c);"; done > "$TEST_DIR/ms_c$c.sql"
        "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_c$c.sql" > "$TEST_DIR/ms_c$c.out" 2>&1 &
        MS_PIDS="$MS_PIDS $!"
    done
    for p in $MS_PIDS; do wait "$p"; done
    for c in 1 2 3 4 5 6; do [ "$(grep -c '^INSERT 0 1$' "$TEST_DIR/ms_c$c.out")" -eq 15 ]; done
    # every row of every session is there, with its own value (sum of c*100+i over c=1..6, i=1..15 = 32220)
    MS_ALL=$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 1001 AND 6015;")
    [ "$MS_ALL" = "90|32220" ]
    [ "$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT * FROM t WHERE id = 4007;")" = "4007|407|4" ]

    # (b) a transaction is not interleaved: B, started while A is inside BEGIN..COMMIT, waits and then sees A's rows
    printf 'BEGIN;\nINSERT INTO t VALUES (7001, 1, 7);\n\\! sleep 1\nINSERT INTO t VALUES (7002, 1, 7);\nCOMMIT;\n' > "$TEST_DIR/ms_a.sql"
    "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_a.sql" > "$TEST_DIR/ms_a.out" 2>&1 &
    MS_A=$!
    sleep 0.4
    MS_B=$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*) FROM t WHERE id BETWEEN 7001 AND 7002;" | cut -d'|' -f1)
    wait "$MS_A"
    [ "$MS_B" = "2" ]
    # a rolled-back transaction leaves nothing behind for the others
    printf 'BEGIN;\nINSERT INTO t VALUES (7003, 1, 7);\nROLLBACK;\n' > "$TEST_DIR/ms_r.sql"
    "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_r.sql" > /dev/null 2>&1
    [ "$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*) FROM t WHERE id BETWEEN 7001 AND 7003;" | cut -d'|' -f1)" = "2" ]

    # (c) a session that is already open sees what another session writes afterwards: rows, a dynamic table,
    #     a vector and a graph vertex (each kind of store is re-read at the start of a turn)
    printf 'SELECT COUNT(*) FROM t WHERE id = 8001;\n\\! sleep 1.2\nSELECT COUNT(*) FROM t WHERE id = 8001;\nSELECT * FROM ms_notes;\nSELECT id FROM vecs ORDER BY emb <-> '"'"'[1, 2, 3, 4]'"'"' LIMIT 1;\n' > "$TEST_DIR/ms_old.sql"
    "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_old.sql" > "$TEST_DIR/ms_old.out" 2>&1 &
    MS_OLD=$!
    sleep 0.4
    "$PG_BIN/psql" "$MS_CONN" -At -c "INSERT INTO t VALUES (8001, 5, 2);" -c "CREATE TABLE ms_notes (id INT, note TEXT);" \
        -c "INSERT INTO ms_notes VALUES (1, 'seen-by-the-other-session');" -c "INSERT INTO vecs VALUES (901, '[1, 2, 3, 4]');" > /dev/null 2>&1
    wait "$MS_OLD"
    [ "$(sed -n 1p "$TEST_DIR/ms_old.out" | cut -d'|' -f1)" = "0" ]
    [ "$(sed -n 2p "$TEST_DIR/ms_old.out" | cut -d'|' -f1)" = "1" ]
    grep -q "seen-by-the-other-session" "$TEST_DIR/ms_old.out"
    grep -q "^901" "$TEST_DIR/ms_old.out"

    # (d) pgbench with 8 clients on 2 threads, in all three protocol modes; -M prepared uses named statements,
    #     and every transaction must have executed ITS statements (before v0.9.6 all names shared one slot)
    if [ -x "$PG_BIN/pgbench" ]; then
        printf '\\set k :client_id * 1000 + 20000 + :scale\nBEGIN;\nINSERT INTO t VALUES (:k, 11, 9);\nUPDATE t SET val1 = :k WHERE id = :k;\nSELECT * FROM t WHERE id = :k;\nCOMMIT;\n' > "$TEST_DIR/ms_pgb.sql"
        MS_SCALE=0
        for mode in simple extended prepared; do
            for round in 1 2 3; do
                MS_SCALE=$((MS_SCALE + 1))
                "$PG_BIN/pgbench" -h 127.0.0.1 -p 15790 -U x -n -c 8 -j 2 -t 1 -s "$MS_SCALE" -M "$mode" -f "$TEST_DIR/ms_pgb.sql" kosha > "$TEST_DIR/ms_pgb.out" 2>&1
                grep -q "number of transactions actually processed: 8/8" "$TEST_DIR/ms_pgb.out"
                grep -q "number of failed transactions: 0 " "$TEST_DIR/ms_pgb.out"
            done
        done
        # 9 rounds x 8 clients = 72 rows, each updated to val1 = its own key: sum of keys = sum of val1
        MS_KEYS=0
        for c in 0 1 2 3 4 5 6 7; do for r in 1 2 3 4 5 6 7 8 9; do MS_KEYS=$((MS_KEYS + c * 1000 + 20000 + r)); done; done
        [ "$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 20000 AND 27999;")" = "72|$MS_KEYS" ]
    fi
    kill "$MS_FRONT" 2>/dev/null || true
    wait "$MS_FRONT" 2>/dev/null || true
    # the CLI engine reads the same files afterwards
    YANTRA_STEPS=200000000 YANTRA_FILES="$MS_DIR" sassembly-run build/kosha_t1.elf find 4007 2>&1 | grep -q "वृक्षप्राप्तम् 4007 | .* | मानम् 407 "

    # (e) with roles: privileges are kept across ROLLBACK and across turns, role changes made by another
    #     session take effect in an open one, and a dropped role's open session ends
    MS_SEC="$TEST_DIR/sessions_sec"
    mkdir -p "$MS_SEC"
    YANTRA_STEPS=20000000 YANTRA_FILES="$MS_SEC" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=1000000000 YANTRA_FILES="$MS_SEC" sassembly-run build/kosha_t1.elf auth-init paramtatv secret123 64 >/dev/null 2>&1
    ms_front "$MS_SEC" 15791 4
    MS_ADM="host=127.0.0.1 port=15791 user=paramtatv dbname=kosha sslmode=disable"
    MS_BOB="host=127.0.0.1 port=15791 user=bob dbname=kosha sslmode=disable"
    PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_ADM" -At -c "CREATE ROLE bob READER DEPT 2 PASSWORD 'bobpw';" > /dev/null 2>&1
    # ROLLBACK used to reset the session to the built-in full-privilege identity (a READER could then write
    # and create roles); the same must hold in a single server process, checked further down
    MS_RB=$(PGPASSWORD=bobpw "$PG_BIN/psql" "$MS_BOB" -At -c "ROLLBACK;" -c "SELECT current_user;" -c "INSERT INTO t VALUES (951, 1, 2);" \
        -c "CREATE ROLE evil ADMIN DEPT 0 PASSWORD 'evilpw';" -c "BEGIN;" -c "ROLLBACK;" -c "INSERT INTO t VALUES (952, 1, 2);" 2>&1 || true)
    echo "$MS_RB" | grep -qx "bob"
    [ "$(echo "$MS_RB" | grep -c "ERROR:  access denied")" -eq 3 ]
    ! echo "$MS_RB" | grep -q "INSERT 0 1"
    [ "$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_ADM" -Atc "SELECT * FROM pg_roles;" | grep -c "^evil|")" -eq 0 ]
    # bob stays connected while the admin drops the role: bob's next statement ends his session
    printf 'SELECT current_user;\n\\! sleep 1.5\nSELECT current_user;\nSELECT COUNT(*) FROM t;\n' > "$TEST_DIR/ms_bob.sql"
    PGPASSWORD=bobpw "$PG_BIN/psql" "$MS_BOB" -At -f "$TEST_DIR/ms_bob.sql" > "$TEST_DIR/ms_bob.out" 2>&1 &
    MS_BOBPID=$!
    sleep 0.5
    PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_ADM" -At -c "DROP ROLE bob;" > /dev/null 2>&1
    wait "$MS_BOBPID" || true
    [ "$(grep -cx "bob" "$TEST_DIR/ms_bob.out")" -eq 1 ]
    grep -q "access denied\|server closed\|terminat" "$TEST_DIR/ms_bob.out"
    kill "$MS_FRONT" 2>/dev/null || true
    wait "$MS_FRONT" 2>/dev/null || true
    # single server process, no front end: the same ROLLBACK check
    PGPASSWORD=x YANTRA_STEPS=1000000000 YANTRA_FILES="$MS_SEC" sassembly-run build/kosha_t1.elf auth-unlock paramtatv >/dev/null 2>&1 || true
    YANTRA_STEPS=4000000000 yantra-run --files "$MS_SEC" --record-events "$TEST_DIR/ms_one.log" --listen "127.0.0.1:15792" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/ms_one.err" &
    MS_ONE=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/ms_one.err" 2>/dev/null && break; sleep 0.05; done
    MS_RB1=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15792 user=paramtatv dbname=kosha sslmode=disable" -At \
        -c "CREATE ROLE carol READER DEPT 3 PASSWORD 'carolpw';" -c "ROLLBACK;" -c "SELECT current_user;" 2>&1 || true)
    wait "$MS_ONE" || true
    echo "$MS_RB1" | grep -qx "paramtatv"
    YANTRA_STEPS=4000000000 yantra-run --files "$MS_SEC" --record-events "$TEST_DIR/ms_one.log" --listen "127.0.0.1:15793" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/ms_one.err" &
    MS_ONE=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/ms_one.err" 2>/dev/null && break; sleep 0.05; done
    MS_RB2=$(PGPASSWORD=carolpw "$PG_BIN/psql" "host=127.0.0.1 port=15793 user=carol dbname=kosha sslmode=disable" -At \
        -c "ROLLBACK;" -c "SELECT current_user;" -c "INSERT INTO t VALUES (953, 1, 3);" 2>&1 || true)
    wait "$MS_ONE" || true
    echo "$MS_RB2" | grep -qx "carol"
    echo "$MS_RB2" | grep -q "ERROR:  access denied"
    ! echo "$MS_RB2" | grep -q "INSERT 0 1"
    # (f) the launcher starts the same thing (kosha-serve --front .. --sessions N), anchors the audit head
    #     between turns, and takes every server process down with it when it is stopped
    MS_ANCHOR="$TEST_DIR/ms_anchor/heads"
    ./scripts/kosha-serve --data "$MS_SEC" --port 15794 --front 127.0.0.1:15795 --sessions 3 --anchor "$MS_ANCHOR" > "$TEST_DIR/ms_serve.out" 2> "$TEST_DIR/ms_serve.err" &
    MS_SERVE=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/ms_serve.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "up to 3 sessions at once" "$TEST_DIR/ms_serve.out"
    MS_L="host=127.0.0.1 port=15795 user=paramtatv dbname=kosha sslmode=disable"
    printf 'SELECT current_user;\n\\! sleep 1\nINSERT INTO t VALUES (961, 1, 0);\n' > "$TEST_DIR/ms_l1.sql"
    PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -At -f "$TEST_DIR/ms_l1.sql" > "$TEST_DIR/ms_l1.out" 2>&1 &
    MS_L1=$!
    sleep 0.4
    MS_L2=$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -At -c "SELECT current_user;" -c "INSERT INTO t VALUES (962, 1, 0);" 2>&1 || true)
    wait "$MS_L1"
    echo "$MS_L2" | grep -qx "paramtatv" && echo "$MS_L2" | grep -q "INSERT 0 1"
    grep -qx "paramtatv" "$TEST_DIR/ms_l1.out" && grep -q "INSERT 0 1" "$TEST_DIR/ms_l1.out"
    [ "$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -Atc "SELECT COUNT(*) FROM t WHERE id BETWEEN 961 AND 962;" | cut -d'|' -f1)" = "2" ]
    for _ in $(seq 1 160); do [ -s "$MS_ANCHOR" ] && break; sleep 0.05; done
    grep -Eq '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$MS_ANCHOR"
    [ -s "$MS_SEC/.clock" ] && [ -s "$MS_SEC/.turn" ]
    kill "$MS_SERVE" 2>/dev/null || true
    wait "$MS_SERVE" 2>/dev/null || true
    sleep 0.3
    ! pgrep -f "yantra-run --files $MS_SEC " > /dev/null
    [ ! -e "$MS_SEC/.clock" ] && [ ! -e "$MS_SEC/.turn" ]
    echo "✓ Test 31: several sessions at once (6 psql + 8 pgbench clients, transactions not interleaved, stores re-read per turn, named prepared statements, kosha-serve --sessions) & ROLLBACK keeps the session's role verified!"
fi

# Test group (continued): one query string with several statements, and the statement length limit
if [ -n "$PG_BIN" ]; then
    MQ_DIR="$TEST_DIR/multi_query"
    mkdir -p "$MQ_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$MQ_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=4000000000 yantra-run --files "$MQ_DIR" --record-events "$TEST_DIR/mq.log" --listen "127.0.0.1:15796" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/mq.err" &
    MQ_PID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/mq.err" 2>/dev/null && break; sleep 0.05; done
    MQ_LONG=$(printf 'x%.0s' $(seq 1 600))
    MQ_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=15796 user=x dbname=kosha sslmode=disable" -At \
        -c "BEGIN; INSERT INTO t VALUES (2001, 1, 1); INSERT INTO t VALUES (2002, 2, 1); COMMIT;" \
        -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 2001 AND 2002;" \
        -c "UPDATE t SET name = 'a;b' WHERE id = 2001; SELECT id, val1, name FROM t WHERE id = 2001;" \
        -c "INSERT INTO t VALUES (2003, 3, 1);; ;" \
        -c "INSERT INTO t VALUES (2004, 4, 1); UPDATE t SET name = '$MQ_LONG' WHERE id = 2001; INSERT INTO t VALUES (2005, 5, 1);" \
        -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 2001 AND 2005;" -c ";" -c "SELECT 7; SELECT 8;" 2>&1 || true)
    wait "$MQ_PID" || true
    # every statement of the string ran (before v0.9.6: only BEGIN, leaving the session inside a transaction)
    [ "$(echo "$MQ_OUT" | grep -c '^INSERT 0 1$')" -eq 4 ]
    echo "$MQ_OUT" | grep -qx "COMMIT"
    echo "$MQ_OUT" | grep -qx "2|3"
    echo "$MQ_OUT" | grep -qx "2001|1|a;b"
    # an over-long statement is refused, not cut short, and the statements after it in the string do not run
    echo "$MQ_OUT" | grep -q "ERROR:  statement too long"
    echo "$MQ_OUT" | grep -qx "4|10"
    echo "$MQ_OUT" | grep -qx "8"
    YANTRA_STEPS=200000000 YANTRA_FILES="$MQ_DIR" sassembly-run build/kosha_t1.elf find 2004 2>&1 | grep -q "वृक्षप्राप्तम् 2004 "
    echo "✓ Test 31b: query strings with several statements, quoted ';', empty statements & statement length limit verified!"
fi
