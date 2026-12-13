# Test group "j25_journal" (v0.9.25): with kosha-front --sessions --durable off a server process leaves the
# journal of its commit on disk instead of emptying it (one file write fewer per commit). Sourced by
# tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19780-19789.
# 1. An UPDATE leaves a whole journal under --durable off, and an emptied one under --durable fsync (the second
#    UPDATE of the session: after its first commit a process writes the WAL file once, outside a journal).
# 2. tools/sessions/journal_check.py: session A commits a transaction that changes table t and a dynamic
#    table (its journal is left); session B writes the dynamic table outside a transaction; a new session,
#    whose process finishes any journal it finds at its login, must still read B's value. Without the front
#    end's flag 65536 (the last write turn left a journal) B's write is undone.
# 3. tools/crash/sweep_sessions.py --durable off: a session's process ended at points inside its COMMIT; the
#    session connected throughout and a new server see the same state, all of the commit or none.
J25_D="$TEST_DIR/j25"
rm -rf "$J25_D"; mkdir -p "$J25_D"
if [ -n "$PG_BIN" ]; then
    j25_front() {  # j25_front <dir> <port> [extra flags]: start kosha-front, stats in $J25_D/<port>.stats
        local dir="$1" port="$2"; shift 2
        mkdir -p "$dir"
        YANTRA_STEPS=200000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
        : > "$J25_D/$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" \
            --stats-file "$J25_D/$port.stats" "$@" > /dev/null 2> "$J25_D/$port.err" &
        J25_FRONT=$!
        for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$J25_D/$port.err" 2>/dev/null && break; sleep 0.05; done
    }
    j25_stop() { kill "$J25_FRONT" 2>/dev/null || true; wait "$J25_FRONT" 2>/dev/null || true; }
    j25_stat() { sed -n "s/^$2 \([0-9]*\)$/\1/p" "$J25_D/$1.stats"; }
    j25_size() { wc -c < "$1/कोषदैनिकी" | tr -d ' '; }

    # 1. the journal after the second UPDATE of a session
    for J25_M in off fsync; do
        j25_front "$J25_D/u_$J25_M" 19780 --durable "$J25_M"
        "$PG_BIN/psql" "host=127.0.0.1 port=19780 user=x dbname=kosha sslmode=disable" -At -c "UPDATE t SET val1 = 7 WHERE id = 101;" -c "UPDATE t SET val1 = 8 WHERE id = 101;" > "$J25_D/u_$J25_M.out" 2>&1 || true
        j25_stop
        [ "$(grep -c "^UPDATE 1$" "$J25_D/u_$J25_M.out")" -eq 2 ]
    done
    [ "$(j25_size "$J25_D/u_off")" -gt 64 ]
    [ "$(j25_size "$J25_D/u_fsync")" -le 64 ]

    # 2. a left journal never undoes a later write
    j25_front "$J25_D/a" 19781 --durable off
    python3 tools/sessions/journal_check.py 127.0.0.1 19781 12 > "$J25_D/a.out" 2>&1 || true
    j25_stop
    grep -q "| failures 0 |" "$J25_D/a.out"
    [ "$(j25_stat 19781 stopped_writes)" -eq 0 ]

    # 3. a process ended inside its COMMIT
    python3 tools/crash/sweep_sessions.py --psql "$PG_BIN/psql" --port 19784 --work "$J25_D/sess" --durable off --from 0 --to 1200 --step 400 > "$J25_D/sess.out" 2>&1 || { cat "$J25_D/sess.out" >&2; false; }
    grep -q "^failures 0$" "$J25_D/sess.out"
    grep -Eq "A ended \| journal left by A [0-9]{3,} b*a?b+ \| B sees after \| journal then [0-9]+ \| new server sees after" "$J25_D/sess.out"
fi
echo "✓ Test 74 (j25_journal): with --durable off a commit leaves its journal (one write fewer); a left journal never undoes a later write outside a journal; a process ended inside its COMMIT is finished by the others"
