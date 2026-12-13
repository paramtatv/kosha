# Test group "d14_durable" (v0.9.14): commits flushed to the disk under kosha-front --durable.
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19740-19749.
# 1. Power-loss sweep (tools/crash/powerloss.py): at every flush the front end keeps a copy of the data
#    directory; every mixture of old and new files a power loss between two flushes can leave opens and shows
#    table t as at one of the two flushes. The control run (only the flushes at the end of a statement, as if
#    the server did not wait for the journal) must find torn states, so the sweep can see them.
# 2. A COMMIT in the middle of an extended-protocol batch: the messages after it, already sent on while the
#    server waited for the flush, are kept and run in order.
# 3. --durable off flushes nothing; --durable full answers as fsync does.
if [ -n "$PG_BIN" ]; then
    D14_D="$TEST_DIR/d14"
    rm -rf "$D14_D"; mkdir -p "$D14_D"
    python3 tools/crash/powerloss.py --psql "$PG_BIN" --work "$D14_D/pl" --port 19740 > "$D14_D/pl.out" 2>&1
    grep -q "states checked, 0 failed" "$D14_D/pl.out"
    python3 tools/crash/powerloss.py --psql "$PG_BIN" --work "$D14_D/plc" --port 19741 --control > "$D14_D/plc.out" 2>&1
    if grep -q "states checked, 0 failed" "$D14_D/plc.out"; then
        echo "FAIL: the power-loss control found no torn state"; exit 1
    fi

    d14_front() {  # d14_front <dir> <port> <mode>: pid in D14_FRONT
        : > "$D14_D/front_$2.err"
        ./scripts/kosha-front --listen "127.0.0.1:$2" --sessions 2 --data "$1" --stats-file "$1/.stats" --durable "$3" \
            > /dev/null 2> "$D14_D/front_$2.err" &
        D14_FRONT=$!
        for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$D14_D/front_$2.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$D14_D/front_$2.err"
    }
    d14_stop() { kill "$D14_FRONT" 2>/dev/null || true; wait "$D14_FRONT" 2>/dev/null || true; }
    cat > "$D14_D/x.txt" <<'D14_EOF'
X ["BEGIN"]
X ["INSERT INTO t VALUES ($1, 7, 1)", "8001"]
X ["COMMIT"]
X ["INSERT INTO t VALUES ($1, 7, 2)", "8002"]
X ["SELECT id, val1 FROM t WHERE id = $1", "8001"]
S
XS ["SELECT id, val1 FROM t WHERE id = $1", "8002"]
Q SELECT COUNT(*) FROM t;
D14_EOF
    cat > "$D14_D/x.exp" <<'D14_EOF'
tag BEGIN
tag INSERT 0 1
tag COMMIT
tag INSERT 0 1
row 8001|7
tag SELECT 1
ready I
row 8002|7
tag SELECT 1
ready I
row 5
tag SELECT 1
ready I
D14_EOF
    for D14_MODE in fsync full off; do
        mkdir -p "$D14_D/$D14_MODE"
        YANTRA_STEPS=20000000000 YANTRA_FILES="$D14_D/$D14_MODE" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
        d14_front "$D14_D/$D14_MODE" 19742 "$D14_MODE"
        python3 tools/proto/ext_client.py 127.0.0.1 19742 "$D14_D/x.txt" > "$D14_D/x_$D14_MODE.out" 2>&1 || true
        sleep 0.6
        d14_stop
        diff "$D14_D/x.exp" "$D14_D/x_$D14_MODE.out"
        D14_J=$(grep '^durable_journal ' "$D14_D/$D14_MODE/.stats" | cut -d' ' -f2)
        if [ "$D14_MODE" = off ]; then [ "$D14_J" = 0 ]; else [ "$D14_J" -ge 2 ]; fi
    done

    # 4. (v0.9.15) 8 clients, 20 one-row commits each (and one before them), under --durable full: every commit is counted, and
    #    there is at most one F_FULLFSYNC per commit (v0.9.14 made three). On macOS a barrier waits for an
    #    F_FULLFSYNC under way, so the commits of several sessions are seldom flushed together.
    mkdir -p "$D14_D/group"
    YANTRA_STEPS=20000000000 YANTRA_FILES="$D14_D/group" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
    : > "$D14_D/front_19743.err"
    ./scripts/kosha-front --listen "127.0.0.1:19743" --sessions 8 --data "$D14_D/group" --stats-file "$D14_D/group/.stats" \
        --durable full > /dev/null 2> "$D14_D/front_19743.err" &
    D14_FRONT=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$D14_D/front_19743.err" 2>/dev/null && break; sleep 0.05; done
    D14_CONN="host=127.0.0.1 port=19743 user=x dbname=kosha sslmode=disable"
    # v0.9.22: in a directory written by an older CLI this first UPDATE moves row 102 from page 6 to page 38
    # (two pages and the manifest, journaled: two flushes); from v0.9.23 the CLI puts it on page 38 itself.
    # The 160 one-row commits after it make at most one flush each.
    "$PG_BIN/psql" "$D14_CONN" -Atqc "UPDATE t SET val1 = val1 + 0 WHERE id = 102;"
    D14_V0=$("$PG_BIN/psql" "$D14_CONN" -Atc "SELECT SUM(val1) FROM t;")
    : > "$D14_D/g.sql"
    for _ in $(seq 1 20); do echo "UPDATE t SET val1 = val1 + 1 WHERE id = 102;" >> "$D14_D/g.sql"; done
    D14_PIDS=""
    for c in 1 2 3 4 5 6 7 8; do
        "$PG_BIN/psql" "$D14_CONN" -At -v ON_ERROR_STOP=1 -f "$D14_D/g.sql" > "$D14_D/g_$c.out" 2>&1 &
        D14_PIDS="$D14_PIDS $!"
    done
    for p in $D14_PIDS; do wait "$p"; done
    D14_V1=$("$PG_BIN/psql" "$D14_CONN" -Atc "SELECT SUM(val1) FROM t;")
    sleep 0.6
    d14_stop
    [ "$D14_V1" = "$((D14_V0 + 160))" ]
    D14_FULL=$(grep '^durable_full_flushes ' "$D14_D/group/.stats" | cut -d' ' -f2)
    [ "$D14_FULL" -gt 0 ]
    [ "$D14_FULL" -le 162 ]
fi
echo "✓ Test 70 (d14_durable): power-loss sweep (every mixture of flushed and unflushed files opens as one of two flushed states; the control without the journal flush finds torn states); a COMMIT inside an extended-protocol batch keeps the messages after it in order; --durable fsync, full and off"
