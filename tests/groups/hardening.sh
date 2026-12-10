# Test group: host-supplied strict policy, the front end under many simultaneous clients, and overflow pages
# reached purely through psql. Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 15840-15859.
if [ -n "$PG_BIN" ]; then
    # (a) --strict survives the deletion of the policy file: the launcher hands the policy to the server process
    HD_DIR="$TEST_DIR/hard_policy"
    mkdir -p "$HD_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$HD_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    YANTRA_STEPS=1000000000 YANTRA_FILES="$HD_DIR" sassembly-run build/kosha_t1.elf auth-init root weakpw64 64 >/dev/null 2>&1
    hd_launch() {  # hd_launch <port> <args...>
        local port="$1"; shift
        ./scripts/kosha-serve --data "$HD_DIR" --port "$port" "$@" > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" &
        HD_PID=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/hd.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "socket: listening" "$TEST_DIR/hd.err"
    }
    hd_login() { PGPASSWORD=weakpw64 "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha sslmode=disable" -Atc "SELECT current_user;" 2>&1 || true; }
    hd_launch 15840
    hd_login 15840 | grep -qx "root"
    wait "$HD_PID" || true
    hd_launch 15841 --strict
    [ -s "$HD_DIR/कोषनीतिः" ]
    rm -f "$HD_DIR/कोषनीतिः"
    hd_login 15841 | grep -q "refuses password verifiers below 4096 iterations"
    wait "$HD_PID" || true
    # with the file gone and no --strict the policy is off again (the file is what protects other ways of starting)
    hd_launch 15842
    hd_login 15842 | grep -qx "root"
    wait "$HD_PID" || true
    # the CLI reports the host-supplied policy, and an ordinary name does not switch it on
    printf 'strict\n' > "$TEST_DIR/hd_strict"
    YANTRA_INPUT="$TEST_DIR/hd_strict" YANTRA_INPUT_NAME=policy+strict YANTRA_STEPS=50000000 YANTRA_FILES="$HD_DIR" sassembly-run build/kosha_t1.elf auth-policy 2>/dev/null | grep -q "नीतिः | 1 | 1"
    YANTRA_INPUT="$TEST_DIR/hd_strict" YANTRA_INPUT_NAME=policy YANTRA_STEPS=50000000 YANTRA_FILES="$HD_DIR" sassembly-run build/kosha_t1.elf auth-policy 2>/dev/null | grep -q "नीतिः | 0 | 0"

    # (b) 30 clients connect at the same moment; every one is served, in queueing mode and with --sessions 8
    HD_LOAD="$TEST_DIR/hard_load"
    mkdir -p "$HD_LOAD"
    YANTRA_STEPS=20000000 YANTRA_FILES="$HD_LOAD" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    hd_storm() {  # hd_storm <port> <first key>: 30 psql clients, each inserts one row and reads it back
        local port="$1" base="$2" pids="" c
        for c in $(seq 1 30); do
            "$PG_BIN/psql" "host=127.0.0.1 port=$port user=x dbname=kosha sslmode=disable connect_timeout=90" -At \
                -c "INSERT INTO t VALUES ($((base + c)), $c, 4);" -c "SELECT * FROM t WHERE id = $((base + c));" > "$TEST_DIR/hd_c$c.out" 2>&1 &
            pids="$pids $!"
        done
        for c in $pids; do wait "$c" || true; done
        for c in $(seq 1 30); do grep -qx "$((base + c))|$c|4" "$TEST_DIR/hd_c$c.out"; done
    }
    ./scripts/kosha-serve --data "$HD_LOAD" --port 15843 --front 127.0.0.1:15844 > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" &
    HD_PID=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/hd.err" 2>/dev/null && break; sleep 0.05; done
    hd_storm 15844 30000
    kill "$HD_PID" 2>/dev/null || true; wait "$HD_PID" 2>/dev/null || true
    ./scripts/kosha-serve --data "$HD_LOAD" --port 15845 --front 127.0.0.1:15846 --sessions 8 > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" &
    HD_PID=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/hd.err" 2>/dev/null && break; sleep 0.05; done
    hd_storm 15846 31000
    [ "$("$PG_BIN/psql" "host=127.0.0.1 port=15846 user=x dbname=kosha sslmode=disable" -Atc "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 30001 AND 31030;")" = "60|930" ]
    kill "$HD_PID" 2>/dev/null || true; wait "$HD_PID" 2>/dev/null || true
    sleep 0.2
    if pgrep -f "yantra-run --files $HD_LOAD " > /dev/null; then false; fi

    # (c) the overflow pages are reached through psql alone: 4,300 single-row INSERT statements in one session
    HD_OVR="$TEST_DIR/hard_overflow"
    mkdir -p "$HD_OVR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$HD_OVR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    for i in $(seq 1 4300); do echo "INSERT INTO t VALUES ($((10000 + i)), $i, 6);"; done > "$TEST_DIR/hd_ovr.sql"
    echo "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 10001 AND 14300;" >> "$TEST_DIR/hd_ovr.sql"
    : > "$TEST_DIR/hd_ovr.err"
    YANTRA_STEPS=20000000000 yantra-run --files "$HD_OVR" --record-events "$TEST_DIR/hd_ovr.log" --listen "127.0.0.1:15847" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/hd_ovr.err" &
    HD_PID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/hd_ovr.err" 2>/dev/null && break; sleep 0.05; done
    "$PG_BIN/psql" "host=127.0.0.1 port=15847 user=x dbname=kosha sslmode=disable" -At -f "$TEST_DIR/hd_ovr.sql" > "$TEST_DIR/hd_ovr.out" 2>&1 || true
    wait "$HD_PID" || true
    [ "$(grep -c '^INSERT 0 1$' "$TEST_DIR/hd_ovr.out")" -eq 4300 ]
    [ "$(tail -1 "$TEST_DIR/hd_ovr.out")" = "4300|9247150" ]
    [ -f "$HD_OVR/कोषपृष्ठम्८" ]
    [ "$(xxd -p -l 4 "$HD_OVR/कोषसूची")" = "49534f4b" ]
    HD_CLI=$(YANTRA_STEPS=4000000000 YANTRA_FILES="$HD_OVR" sassembly-run build/kosha_t1.elf status 2>&1 || true)
    echo "$HD_CLI" | grep -q "वृक्षकुञ्ज्यः 4303 "
    # (d) --anchor-check-cmd: the check at start reads the recorded heads back from where --anchor-cmd sent them
    HD_REMOTE="$TEST_DIR/hd_remote.heads"
    hd_launch 15848 --anchor-cmd "cat >> '$HD_REMOTE'" --anchor-check-cmd "cat '$HD_REMOTE'" --force
    hd_login 15848 | grep -qx "root"
    wait "$HD_PID" || true
    [ "$(grep -cE '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$HD_REMOTE")" -eq 1 ]
    cp "$HD_DIR/कोषसुरक्षालेखः" "$TEST_DIR/hd_audit.old"
    hd_launch 15849 --anchor-cmd "cat >> '$HD_REMOTE'" --anchor-check-cmd "cat '$HD_REMOTE'"
    grep -q "audit log matches the anchored head" "$TEST_DIR/hd.out"
    hd_login 15849 | grep -qx "root"
    wait "$HD_PID" || true
    [ "$(grep -cE '^[^ ]+ [0-9]+ [0-9a-f]{64}$' "$HD_REMOTE")" -eq 2 ]
    # the log is rolled back to the earlier state: the off-host head no longer matches, the launcher stops
    cp "$TEST_DIR/hd_audit.old" "$HD_DIR/कोषसुरक्षालेखः"
    HD_RC=0
    ./scripts/kosha-serve --data "$HD_DIR" --port 15850 --anchor-check-cmd "cat '$HD_REMOTE'" > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" || HD_RC=$?
    [ "$HD_RC" -eq 3 ]
    grep -q "does NOT match the head anchored in the copy read by --anchor-check-cmd" "$TEST_DIR/hd.err"
    # a check command that fails, or returns nothing for a log that has entries, also stops the launcher
    HD_RC=0
    ./scripts/kosha-serve --data "$HD_DIR" --port 15850 --anchor-check-cmd "false" > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" || HD_RC=$?
    [ "$HD_RC" -eq 3 ]
    grep -q "anchor-check-cmd failed" "$TEST_DIR/hd.err"
    HD_RC=0
    ./scripts/kosha-serve --data "$HD_DIR" --port 15850 --anchor-check-cmd "true" > "$TEST_DIR/hd.out" 2> "$TEST_DIR/hd.err" || HD_RC=$?
    [ "$HD_RC" -eq 3 ]
    grep -q "returned no recorded head" "$TEST_DIR/hd.err"
    echo "✓ Test 32: --strict survives deletion of the policy file, 30 simultaneous clients (queued and --sessions 8) overflow pages reached by 4,300 psql INSERTs & --anchor-check-cmd verified!"
fi
