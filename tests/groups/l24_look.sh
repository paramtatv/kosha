# Test group "l24_look" (v0.9.24): after a write turn the front end takes the table-t pages from the server's
# report instead of listing and re-reading the data files. Sourced by tests/run_tests.sh; uses TEST_DIR and
# PG_BIN. Ports 19770-19779.
# 1. tools/sessions/look_check.py: two sessions; one writes, the other reads at its next statement. The same row
#    updated 30 times each way (the page keeps its size), a row on each of the 64 pages (new page files), a
#    dynamic table made and filled row by row, deletes and DROP TABLE. The light look was used (stats
#    light_looks > 30); the same checks pass with --full-looks, which lists every file as up to v0.9.23.
# 2. stale_check.py with 8 sessions for 3 s, and pgbench UPDATEs from 4 clients: no stale read, the sum of val1
#    grows by exactly the number of transactions, and most write turns took the light look.
L24_D="$TEST_DIR/l24"
rm -rf "$L24_D"; mkdir -p "$L24_D"
if [ -n "$PG_BIN" ]; then
    l24_front() {  # l24_front <dir> <port> [extra flags]: start kosha-front, stats in $L24_D/<port>.stats
        local dir="$1" port="$2"; shift 2
        mkdir -p "$dir"
        YANTRA_STEPS=200000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
        : > "$L24_D/$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" --durable off \
            --stats-file "$L24_D/$port.stats" "$@" > /dev/null 2> "$L24_D/$port.err" &
        L24_FRONT=$!
        for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$L24_D/$port.err" 2>/dev/null && break; sleep 0.05; done
    }
    l24_stop() { kill "$L24_FRONT" 2>/dev/null || true; wait "$L24_FRONT" 2>/dev/null || true; }
    l24_stat() { sed -n "s/^$2 \([0-9]*\)$/\1/p" "$L24_D/$1.stats"; }

    # 1. the light look, then the full one
    l24_front "$L24_D/a" 19770
    python3 tools/sessions/look_check.py 127.0.0.1 19770 30 > "$L24_D/a.out" 2>&1 || true
    l24_stop
    grep -q "^look_check: ok" "$L24_D/a.out"
    [ "$(l24_stat 19770 light_looks)" -gt 30 ]
    l24_front "$L24_D/b" 19771 --full-looks
    python3 tools/sessions/look_check.py 127.0.0.1 19771 30 > "$L24_D/b.out" 2>&1 || true
    l24_stop
    grep -q "^look_check: ok" "$L24_D/b.out"
    [ "$(l24_stat 19771 light_looks)" -eq 0 ]

    # 2. many sessions
    l24_front "$L24_D/c" 19772
    python3 tools/sessions/stale_check.py 127.0.0.1 19772 8 3 > "$L24_D/stale.out" 2>&1 || true
    grep -q "| failures 0 |" "$L24_D/stale.out"
    L24_L="host=127.0.0.1 port=19772 user=x dbname=kosha sslmode=disable"
    for i in $(seq 1 64); do echo "INSERT INTO t VALUES ($((730000 + i)), $i, 1);"; done > "$L24_D/fill.sql"
    "$PG_BIN/psql" "$L24_L" -Atq -f "$L24_D/fill.sql" > /dev/null
    printf '\\set a random(730001, 730064)\nUPDATE t SET val1 = val1 + 1 WHERE id = :a;\n' > "$L24_D/upd.sql"
    L24_S0=$("$PG_BIN/psql" "$L24_L" -Atc "SELECT SUM(val1) FROM t WHERE id BETWEEN 730001 AND 730064;")
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19772 -U x -n -c 4 -j 4 -T 5 -f "$L24_D/upd.sql" kosha > "$L24_D/pgb.out" 2>&1
    L24_N=$(sed -n 's/^number of transactions actually processed: \([0-9]*\).*/\1/p' "$L24_D/pgb.out")
    L24_S1=$("$PG_BIN/psql" "$L24_L" -Atc "SELECT SUM(val1) FROM t WHERE id BETWEEN 730001 AND 730064;")
    sleep 0.6
    "$PG_BIN/psql" "$L24_L" -Atc "SELECT 1;" > /dev/null
    l24_stop
    [ "${L24_N:-0}" -gt 100 ]
    [ "$L24_S1" -eq $((L24_S0 + L24_N)) ]
    # nearly every one of the pgbench write turns took the light look (full scans: logins, new files, stats)
    [ "$(l24_stat 19772 light_looks)" -gt $((L24_N * 9 / 10)) ]
fi
echo "✓ Test 73 (l24_look): after a write turn the front end takes the changed pages from the server's report (two sessions see each other's row, page, dynamic-table and DROP changes; 8 sessions read nothing stale; pgbench sums exact), and --full-looks still lists every file"
