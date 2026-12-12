# Test group: several sessions at once (kosha-front --sessions), named prepared statements, and the
# ROLLBACK identity fix. Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 15790-15799.
if [ -n "$PG_BIN" ]; then
    MS_DIR="$TEST_DIR/sessions"
    mkdir -p "$MS_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$MS_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    ms_front() {  # ms_front <dir> <port> <sessions>
        : > "$TEST_DIR/ms_front.err"
        ./scripts/kosha-front --listen "127.0.0.1:$2" --sessions "$3" --data "$1" > /dev/null 2> "$TEST_DIR/ms_front.err" &
        MS_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/ms_front.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/ms_front.err"
    }
    MS_CONN="host=127.0.0.1 port=15790 user=x dbname=kosha sslmode=disable"
    ms_front "$MS_DIR" 15790 8
    [ -s "$MS_DIR/.turn" ]
    MS_BASE=$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t;" | cut -d'|' -f1)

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

    # (b) v0.9.8: a reader beside an open transaction is not held up and sees none of its rows (before, it
    #     waited for the COMMIT); once A has committed, both rows are there
    printf 'BEGIN;\nINSERT INTO t VALUES (7001, 1, 7);\n\\! sleep 1\nINSERT INTO t VALUES (7002, 1, 7);\nCOMMIT;\n' > "$TEST_DIR/ms_a.sql"
    "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_a.sql" > "$TEST_DIR/ms_a.out" 2>&1 &
    MS_A=$!
    sleep 0.4
    MS_B=$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 7001 AND 7002;" | cut -d'|' -f1)
    wait "$MS_A"
    [ "$MS_B" = "0" ]
    [ "$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 7001 AND 7002;" | cut -d'|' -f1)" = "2" ]
    # a rolled-back transaction leaves nothing behind for the others
    printf 'BEGIN;\nINSERT INTO t VALUES (7003, 1, 7);\nROLLBACK;\n' > "$TEST_DIR/ms_r.sql"
    "$PG_BIN/psql" "$MS_CONN" -At -f "$TEST_DIR/ms_r.sql" > /dev/null 2>&1
    [ "$("$PG_BIN/psql" "$MS_CONN" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 7001 AND 7003;" | cut -d'|' -f1)" = "2" ]

    # (c) a session that is already open sees what another session writes afterwards: rows, a dynamic table,
    #     a vector and a graph vertex (each kind of store is re-read at the start of a turn)
    printf 'SELECT COUNT(*), SUM(val1) FROM t WHERE id = 8001;\n\\! sleep 1.2\nSELECT COUNT(*), SUM(val1) FROM t WHERE id = 8001;\nSELECT * FROM ms_notes;\nSELECT id FROM vecs ORDER BY emb <-> '"'"'[1, 2, 3, 4]'"'"' LIMIT 1;\n' > "$TEST_DIR/ms_old.sql"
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
    if echo "$MS_RB" | grep -q "INSERT 0 1"; then false; fi
    [ "$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_ADM" -Atc "SELECT * FROM pg_roles;" | grep -c "^evil|")" -eq 0 ]
    # bob stays connected while the admin drops the role: bob's next statement ends his session
    printf 'SELECT current_user;\n\\! sleep 1.5\nSELECT current_user;\nSELECT COUNT(*), SUM(val1) FROM t;\n' > "$TEST_DIR/ms_bob.sql"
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
    : > "$TEST_DIR/ms_one.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$MS_SEC" --record-events "$TEST_DIR/ms_one.log" --listen "127.0.0.1:15792" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/ms_one.err" &
    MS_ONE=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/ms_one.err" 2>/dev/null && break; sleep 0.05; done
    MS_RB1=$(PGPASSWORD=secret123 "$PG_BIN/psql" "host=127.0.0.1 port=15792 user=paramtatv dbname=kosha sslmode=disable" -At \
        -c "CREATE ROLE carol READER DEPT 3 PASSWORD 'carolpw';" -c "ROLLBACK;" -c "SELECT current_user;" 2>&1 || true)
    wait "$MS_ONE" || true
    echo "$MS_RB1" | grep -qx "paramtatv"
    : > "$TEST_DIR/ms_one.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$MS_SEC" --record-events "$TEST_DIR/ms_one.log" --listen "127.0.0.1:15793" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/ms_one.err" &
    MS_ONE=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/ms_one.err" 2>/dev/null && break; sleep 0.05; done
    MS_RB2=$(PGPASSWORD=carolpw "$PG_BIN/psql" "host=127.0.0.1 port=15793 user=carol dbname=kosha sslmode=disable" -At \
        -c "ROLLBACK;" -c "SELECT current_user;" -c "INSERT INTO t VALUES (953, 1, 3);" 2>&1 || true)
    wait "$MS_ONE" || true
    echo "$MS_RB2" | grep -qx "carol"
    echo "$MS_RB2" | grep -q "ERROR:  access denied"
    if echo "$MS_RB2" | grep -q "INSERT 0 1"; then false; fi
    # (f) the launcher starts the same thing (kosha-serve --front .. --sessions N), anchors the audit head
    #     between turns, and takes every server process down with it when it is stopped
    MS_ANCHOR="$TEST_DIR/ms_anchor/heads"
    ./scripts/kosha-serve --data "$MS_SEC" --port 15794 --front 127.0.0.1:15795 --sessions 3 --anchor "$MS_ANCHOR" > "$TEST_DIR/ms_serve.out" 2> "$TEST_DIR/ms_serve.err" &
    MS_SERVE=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/ms_serve.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "up to 3 sessions at once" "$TEST_DIR/ms_serve.out"
    # v0.9.21: the front end measured the file clock of the data directory and removed its probe file
    for _ in $(seq 1 100); do grep -q "are compared by content at the next look" "$TEST_DIR/ms_serve.err" && break; sleep 0.05; done
    grep -q "files changed in the last [0-9]* ms are compared by content at the next look (file clock \(fine\|coarse\))" "$TEST_DIR/ms_serve.err"
    [ ! -e "$MS_SEC/.front-clock.tmp" ]
    MS_L="host=127.0.0.1 port=15795 user=paramtatv dbname=kosha sslmode=disable"
    printf 'SELECT current_user;\n\\! sleep 1\nINSERT INTO t VALUES (961, 1, 0);\n' > "$TEST_DIR/ms_l1.sql"
    PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -At -f "$TEST_DIR/ms_l1.sql" > "$TEST_DIR/ms_l1.out" 2>&1 &
    MS_L1=$!
    sleep 0.4
    MS_L2=$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -At -c "SELECT current_user;" -c "INSERT INTO t VALUES (962, 1, 0);" 2>&1 || true)
    wait "$MS_L1"
    echo "$MS_L2" | grep -qx "paramtatv" && echo "$MS_L2" | grep -q "INSERT 0 1"
    grep -qx "paramtatv" "$TEST_DIR/ms_l1.out"
    grep -q "INSERT 0 1" "$TEST_DIR/ms_l1.out"
    [ "$(PGPASSWORD=secret123 "$PG_BIN/psql" "$MS_L" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 961 AND 962;" | cut -d'|' -f1)" = "2" ]
    for _ in $(seq 1 160); do [ -s "$MS_ANCHOR" ] && break; sleep 0.05; done
    grep -Eq '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$MS_ANCHOR"
    [ -s "$MS_SEC/.clock" ]
    [ -s "$MS_SEC/.turn" ]
    kill "$MS_SERVE" 2>/dev/null || true
    wait "$MS_SERVE" 2>/dev/null || true
    sleep 0.3
    if pgrep -f "yantra-run --files $MS_SEC " > /dev/null; then false; fi
    [ ! -e "$MS_SEC/.clock" ]
    [ ! -e "$MS_SEC/.turn" ]
    echo "✓ Test 31: several sessions at once (6 psql + 8 pgbench clients, a reader beside an open transaction sees committed rows only, stores re-read per turn, named prepared statements, kosha-serve --sessions) & ROLLBACK keeps the session's role verified!"
fi

# Test group (continued): one query string with several statements, and the statement length limit
if [ -n "$PG_BIN" ]; then
    MQ_DIR="$TEST_DIR/multi_query"
    mkdir -p "$MQ_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$MQ_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    : > "$TEST_DIR/mq.err"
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
    # an over-long statement is refused, not cut short; the statements after it in the string do not run, and
    # since v0.9.7 the one before it is taken back too (a query string is one transaction, as in PostgreSQL)
    echo "$MQ_OUT" | grep -q "ERROR:  statement too long"
    echo "$MQ_OUT" | grep -qx "3|6"
    echo "$MQ_OUT" | grep -qx "8"
    YANTRA_STEPS=200000000 YANTRA_FILES="$MQ_DIR" sassembly-run build/kosha_t1.elf find 2003 2>&1 | grep -q "वृक्षप्राप्तम् 2003 "
    if YANTRA_STEPS=200000000 YANTRA_FILES="$MQ_DIR" sassembly-run build/kosha_t1.elf find 2004 2>&1 | grep -q "वृक्षप्राप्तम् 2004 "; then false; fi
    echo "✓ Test 31b: query strings with several statements, quoted ';', empty statements & statement length limit verified!"
fi

# Test group (continued, v0.9.7): a query string is one transaction, SELECTs run side by side, another
# session's writes arrive as row changes, clients may stay idle, and the front end's private messages are
# its alone. Ports 16600-16609. The idle clients wait 45 s; everything else runs meanwhile.
if [ -n "$PG_BIN" ]; then
    V7_PLAIN="$TEST_DIR/v97_plain"; V7_SEC="$TEST_DIR/v97_sec"; V7_Q="$TEST_DIR/v97_queue"; V7_CC="$TEST_DIR/v97_cc"; V7_TX="$TEST_DIR/v97_tx"
    for d in "$V7_PLAIN" "$V7_SEC" "$V7_Q" "$V7_CC" "$V7_TX"; do
        mkdir -p "$d"
        YANTRA_STEPS=20000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    done
    YANTRA_STEPS=1000000000 YANTRA_FILES="$V7_SEC" sassembly-run build/kosha_t1.elf auth-init paramtatv secret123 64 >/dev/null 2>&1
    v7_front() {  # v7_front <dir> <port> <sessions> [args]: starts kosha-front, pid in V7_FRONT
        local dir="$1" port="$2" n="$3"; shift 3
        : > "$TEST_DIR/v97_front_$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions "$n" --data "$dir" --stats-file "$dir/.stats" "$@" > /dev/null 2> "$TEST_DIR/v97_front_$port.err" &
        V7_FRONT=$!
        for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/v97_front_$port.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/v97_front_$port.err"
    }
    v7_stat() { sed -n "s/^$2 //p" "$1/.stats"; }
    v7_conn() { echo "host=127.0.0.1 port=$1 user=${2:-x} dbname=kosha sslmode=disable"; }

    # (a) idle clients: started now, checked at the end of this group
    v7_front "$V7_PLAIN" 16600 4
    V7_FPLAIN=$V7_FRONT
    v7_front "$V7_SEC" 16601 4
    V7_FSEC=$V7_FRONT
    ./scripts/kosha-serve --data "$V7_Q" --port 16602 --front 127.0.0.1:16603 --idle-timeout 0 > "$TEST_DIR/v97_q.out" 2> "$TEST_DIR/v97_q.err" &
    V7_QPID=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/v97_q.err" 2>/dev/null && break; sleep 0.05; done
    printf 'INSERT INTO t VALUES (41, 1, 1);\n\\! sleep 45\nSELECT * FROM t WHERE id = 41;\n' > "$TEST_DIR/v97_idle.sql"
    printf 'BEGIN;\nINSERT INTO t VALUES (42, 2, 1);\n\\! sleep 45\nINSERT INTO t VALUES (43, 3, 1);\nCOMMIT;\nSELECT COUNT(*) FROM t WHERE id BETWEEN 42 AND 43;\n' > "$TEST_DIR/v97_idle_tx.sql"
    "$PG_BIN/psql" "$(v7_conn 16600)" -At -f "$TEST_DIR/v97_idle.sql" > "$TEST_DIR/v97_idle_plain.out" 2>&1 &
    V7_I1=$!
    "$PG_BIN/psql" "$(v7_conn 16600)" -At -f "$TEST_DIR/v97_idle_tx.sql" > "$TEST_DIR/v97_idle_tx.out" 2>&1 &
    V7_I2=$!
    PGPASSWORD=secret123 "$PG_BIN/psql" "$(v7_conn 16601 paramtatv)" -At -f "$TEST_DIR/v97_idle.sql" > "$TEST_DIR/v97_idle_sec.out" 2>&1 &
    V7_I3=$!
    "$PG_BIN/psql" "$(v7_conn 16603)" -At -f "$TEST_DIR/v97_idle.sql" > "$TEST_DIR/v97_idle_q.out" 2>&1 &
    V7_I4=$!

    # (b) one query string = one transaction, as PostgreSQL 17 does it (the expected lines are what
    #     PostgreSQL 17 printed for the same commands, without its ERROR and WARNING lines)
    : > "$TEST_DIR/v97_tx.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$V7_TX" --record-events "$TEST_DIR/v97_tx.log" --listen "127.0.0.1:16604" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/v97_tx.err" &
    V7_TXPID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/v97_tx.err" 2>/dev/null && break; sleep 0.05; done
    "$PG_BIN/psql" "$(v7_conn 16604)" -At \
        -c "INSERT INTO t VALUES (3001, 1, 1); INSERT INTO t VALUES (3002, 2, 1); SELECT nosuchcol FROM t; INSERT INTO t VALUES (3003, 3, 1);" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3001 AND 3003;" \
        -c "INSERT INTO t VALUES (3011, 1, 1); INSERT INTO t VALUES (3012, 2, 1);" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3011 AND 3012;" \
        -c "BEGIN; INSERT INTO t VALUES (3021, 1, 1); SELECT nosuchcol FROM t; INSERT INTO t VALUES (3022, 1, 1);" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3021 AND 3022;" \
        -c "INSERT INTO t VALUES (3023, 1, 1);" \
        -c "COMMIT;" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3021 AND 3023;" \
        -c "INSERT INTO t VALUES (3031, 1, 1); COMMIT; INSERT INTO t VALUES (3032, 1, 1); SELECT nosuchcol FROM t;" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3031 AND 3032;" \
        -c "INSERT INTO t VALUES (3041, 1, 1); BEGIN; INSERT INTO t VALUES (3042, 1, 1);" \
        -c "ROLLBACK;" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3041 AND 3042;" \
        -c "BEGIN; INSERT INTO t VALUES (3051, 1, 1); COMMIT; INSERT INTO t VALUES (3052, 1, 1);" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3051 AND 3052;" \
        -c "BEGIN;" -c "INSERT INTO t VALUES (3061, 1, 1);" -c "SELECT nosuchcol FROM t;" -c "SELECT COUNT(*) FROM t WHERE id = 3061;" -c "END;" \
        -c "SELECT COUNT(*) FROM t WHERE id = 3061;" \
        -c "BEGIN; INSERT INTO t VALUES (3071, 1, 1); ROLLBACK; INSERT INTO t VALUES (3072, 1, 1);" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3071 AND 3072;" \
        -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 3001 AND 3099;" > "$TEST_DIR/v97_tx.raw" 2>&1 || true
    wait "$V7_TXPID" || true
    V7_GOT=$(grep -v '^ERROR' "$TEST_DIR/v97_tx.raw" | grep -v '^LINE' | grep -v '^ *^' | grep -v '^$' | sed 's/|.*$//' | tr '\n' ' ')
    V7_WANT="INSERT 0 1 INSERT 0 1 0 INSERT 0 1 INSERT 0 1 2 BEGIN INSERT 0 1 ROLLBACK 0 INSERT 0 1 COMMIT INSERT 0 1 1 INSERT 0 1 BEGIN INSERT 0 1 ROLLBACK 0 BEGIN INSERT 0 1 COMMIT INSERT 0 1 2 BEGIN INSERT 0 1 ROLLBACK 0 BEGIN INSERT 0 1 ROLLBACK INSERT 0 1 1 6 "
    [ "$V7_GOT" = "$V7_WANT" ]
    [ "$(grep -c 'current transaction is aborted, commands ignored until end of transaction block' "$TEST_DIR/v97_tx.raw")" -eq 3 ]
    # the files hold what the session was told (read by the CLI engine): 3031 was committed by the COMMIT
    # in the middle of its string, 3001 and 3032 were taken back with the rest of theirs
    YANTRA_STEPS=200000000 YANTRA_FILES="$V7_TX" sassembly-run build/kosha_t1.elf find 3031 2>&1 | grep -q "वृक्षप्राप्तम् 3031 "
    if YANTRA_STEPS=200000000 YANTRA_FILES="$V7_TX" sassembly-run build/kosha_t1.elf find 3001 2>&1 | grep -q "वृक्षप्राप्तम् 3001 "; then false; fi
    if YANTRA_STEPS=200000000 YANTRA_FILES="$V7_TX" sassembly-run build/kosha_t1.elf find 3032 2>&1 | grep -q "वृक्षप्राप्तम् 3032 "; then false; fi

    # (c) SELECTs share the turn; writers are alone; an open session is brought up to date by row changes
    v7_front "$V7_CC" 16605 10
    V7_FCC=$V7_FRONT
    for i in $(seq 1 60); do echo "INSERT INTO t VALUES ($((50000 + i)), 0, 1);"; echo "INSERT INTO t VALUES ($((51000 + i)), 0, 1);"; done > "$TEST_DIR/v97_seed.sql"
    "$PG_BIN/psql" "$(v7_conn 16605)" -At -f "$TEST_DIR/v97_seed.sql" > /dev/null 2>&1
    # three SELECTs queue behind a transaction and then run together
    printf 'BEGIN;\nUPDATE t SET val1 = 0 WHERE id = 50001;\n\\! sleep 1\nCOMMIT;\n' > "$TEST_DIR/v97_hold.sql"
    "$PG_BIN/psql" "$(v7_conn 16605)" -At -f "$TEST_DIR/v97_hold.sql" > /dev/null 2>&1 &
    V7_HOLD=$!
    sleep 0.4
    V7_RP=""
    for c in 1 2 3; do
        "$PG_BIN/psql" "$(v7_conn 16605)" -At -c "SELECT COUNT(*) FROM t WHERE id BETWEEN 50001 AND 51060;" > "$TEST_DIR/v97_r$c.out" 2>&1 &
        V7_RP="$V7_RP $!"
    done
    wait "$V7_HOLD"
    for p in $V7_RP; do wait "$p"; done
    for c in 1 2 3; do [ "$(cut -d'|' -f1 "$TEST_DIR/v97_r$c.out")" = "120" ]; done
    if [ -x "$PG_BIN/pgbench" ]; then
        # 8 pgbench clients mix SELECTs with a transaction that gives rows a and a+1000 the same value; an
        # observer that stays connected must never see half of one (the sum over both ranges stays even)
        # and must end with exactly what a new session reads from the files
        printf '\\set a random(50001, 50060)\n\\set b :a + 1000\n\\set v random(1, 100000)\nSELECT * FROM t WHERE id = :a;\nSELECT * FROM t WHERE id = :b;\nBEGIN;\nUPDATE t SET val1 = :v WHERE id = :a;\nUPDATE t SET val1 = :v WHERE id = :b;\nCOMMIT;\nSELECT * FROM t WHERE id = :a;\n' > "$TEST_DIR/v97_mix.sql"
        { for i in 1 2 3 4 5 6 7 8 9 10; do echo "SELECT SUM(val1) FROM t WHERE id BETWEEN 50001 AND 51060;"; echo '\! sleep 0.3'; done
          echo "\\! while [ ! -e '$TEST_DIR/v97_done' ]; do sleep 0.1; done"
          echo "SELECT SUM(val1) FROM t WHERE id BETWEEN 50001 AND 50060;"
          echo "SELECT SUM(val1) FROM t WHERE id BETWEEN 51001 AND 51060;"; } > "$TEST_DIR/v97_watch.sql"
        "$PG_BIN/psql" "$(v7_conn 16605)" -At -f "$TEST_DIR/v97_watch.sql" > "$TEST_DIR/v97_watch.out" 2>&1 &
        V7_WATCH=$!
        "$PG_BIN/pgbench" -h 127.0.0.1 -p 16605 -U x -n -c 8 -j 4 -t 20 -f "$TEST_DIR/v97_mix.sql" kosha > "$TEST_DIR/v97_pgb.out" 2>&1
        grep -q "number of transactions actually processed: 160/160" "$TEST_DIR/v97_pgb.out"
        "$PG_BIN/pgbench" -h 127.0.0.1 -p 16605 -U x -n -c 8 -j 4 -t 5 -M prepared -f "$TEST_DIR/v97_mix.sql" kosha > "$TEST_DIR/v97_pgb2.out" 2>&1
        grep -q "number of transactions actually processed: 40/40" "$TEST_DIR/v97_pgb2.out"
        touch "$TEST_DIR/v97_done"
        wait "$V7_WATCH"
        [ "$(wc -l < "$TEST_DIR/v97_watch.out" | tr -d ' ')" -eq 12 ]
        for v in $(sed -n '1,10p' "$TEST_DIR/v97_watch.out" | cut -d'|' -f1); do [ $((v % 2)) -eq 0 ]; done
        V7_A=$("$PG_BIN/psql" "$(v7_conn 16605)" -Atc "SELECT SUM(val1) FROM t WHERE id BETWEEN 50001 AND 50060;")
        V7_B=$("$PG_BIN/psql" "$(v7_conn 16605)" -Atc "SELECT SUM(val1) FROM t WHERE id BETWEEN 51001 AND 51060;")
        [ "$(echo "$V7_A" | cut -d'|' -f1)" = "$(echo "$V7_B" | cut -d'|' -f1)" ]
        [ "$(echo "$V7_A" | cut -d'|' -f1)" != "0" ]
        [ "$(sed -n 11p "$TEST_DIR/v97_watch.out")" = "$V7_A" ]
        [ "$(sed -n 12p "$TEST_DIR/v97_watch.out")" = "$V7_B" ]
    fi
    # every read returns at least the last value its own session was told was written (8 sessions, simple
    # and extended protocol)
    python3 tools/sessions/stale_check.py 127.0.0.1 16605 8 3 > "$TEST_DIR/v97_stale1.out" 2>&1
    python3 tools/sessions/stale_check.py 127.0.0.1 16605 8 2 4 600000 extended > "$TEST_DIR/v97_stale2.out" 2>&1
    python3 tools/sessions/private_messages.py front 127.0.0.1 16605 > "$TEST_DIR/v97_private1.out" 2>&1
    sleep 0.6
    [ "$(v7_stat "$V7_CC" max_readers)" -ge 2 ]
    [ "$(v7_stat "$V7_CC" row_change_turns)" -ge 50 ]
    kill "$V7_FCC" 2>/dev/null || true; wait "$V7_FCC" 2>/dev/null || true
    # row changes that are wrong (the front end is told to spoil them) are caught by the page checksum
    v7_front "$V7_CC" 16606 10 --spoil-row-changes
    python3 tools/sessions/stale_check.py 127.0.0.1 16606 6 2 4 700000 > "$TEST_DIR/v97_stale3.out" 2>&1
    kill "$V7_FRONT" 2>/dev/null || true; wait "$V7_FRONT" 2>/dev/null || true
    # a server process reached directly takes no private message from its client
    : > "$TEST_DIR/v97_tx.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$V7_TX" --record-events "$TEST_DIR/v97_tx.log" --listen "127.0.0.1:16607" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/v97_tx.err" &
    V7_TXPID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/v97_tx.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/sessions/private_messages.py direct 127.0.0.1 16607 > "$TEST_DIR/v97_private2.out" 2>&1
    wait "$V7_TXPID" || true

    # (d) with a master key the per-session event logs (plain text) are not left in the data directory
    V7_KD="$TEST_DIR/v97_keyed"
    mkdir -p "$V7_KD"
    YANTRA_STEPS=20000000 YANTRA_FILES="$V7_KD" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=50000000 YANTRA_FILES="$V7_KD" sassembly-run build/kosha_t1.elf tde-init "v97-test-master-secret-0123456789" >/dev/null 2>&1
    mv "$V7_KD/kosha_master.pem" "$TEST_DIR/v97_master.pem"
    ./scripts/kosha-serve --data "$V7_KD" --port 16608 --front 127.0.0.1:16609 --sessions 2 --key-file "$TEST_DIR/v97_master.pem" > "$TEST_DIR/v97_k.out" 2> "$TEST_DIR/v97_k.err" &
    V7_KPID=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/v97_k.err" 2>/dev/null && break; sleep 0.05; done
    [ "$("$PG_BIN/psql" "$(v7_conn 16609)" -At -c "INSERT INTO t VALUES (81, 8, 1);" -c "SELECT * FROM t WHERE id = 81;" 2>&1 | tail -1)" = "81|8|1" ]
    kill "$V7_KPID" 2>/dev/null || true; wait "$V7_KPID" 2>/dev/null || true
    [ -z "$(find "$V7_KD" -name 'pg.*.log')" ]
    [ -n "$(find "$V7_CC" -name 'pg.*.log')" ]

    # (a, continued) the idle clients: 45 s of silence, then the session goes on as if nothing had happened
    wait "$V7_I1" || true; wait "$V7_I2" || true; wait "$V7_I3" || true; wait "$V7_I4" || true
    for f in plain sec q; do
        [ "$(sed -n 1p "$TEST_DIR/v97_idle_$f.out")" = "INSERT 0 1" ]
        [ "$(sed -n 2p "$TEST_DIR/v97_idle_$f.out")" = "41|1|1" ]
    done
    [ "$(sed 's/|.*$//' "$TEST_DIR/v97_idle_tx.out" | tr '\n' ' ')" = "BEGIN INSERT 0 1 INSERT 0 1 COMMIT 2 " ]
    sleep 0.6
    [ "$(v7_stat "$V7_PLAIN" keepalives)" -ge 6 ]
    kill "$V7_FPLAIN" "$V7_FSEC" "$V7_QPID" 2>/dev/null || true
    wait "$V7_FPLAIN" 2>/dev/null || true; wait "$V7_FSEC" 2>/dev/null || true; wait "$V7_QPID" 2>/dev/null || true
    YANTRA_STEPS=1000000000 YANTRA_FILES="$V7_SEC" sassembly-run build/kosha_t1.elf audit-verify 2>/dev/null | grep -q "लेखपरीक्षा | 1 | "
    echo "✓ Test 31c: query string = one transaction (as PostgreSQL 17), shared read turns, row changes between sessions (pgbench -c 8 + stale-read check), private messages refused & 45 s idle clients (plain, SCRAM, in a transaction, queueing) verified!"
fi
