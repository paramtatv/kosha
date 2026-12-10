# Test group "merge" (v0.9.7): features of this release used together.
# Test 41: several sessions (kosha-front --sessions) writing at once on a table with overflow pages, where a
# single server would leave pages on disk (lazy page loading). The first merged build lost rows here: a session
# applied the other sessions' row changes to pages it had not loaded. Since v0.9.8 lazy loading is on under
# --sessions: changes to a page left on disk go to its summary, and the page is read when a statement needs it.
if [ -n "$PG_BIN" ]; then
    MG_D="$TEST_DIR/mg_data"; mkdir -p "$MG_D"
    YANTRA_STEPS=20000000000 YANTRA_FILES="$MG_D" sassembly-run build/kosha_t1.elf bench-ops 6000 >/dev/null 2>&1
    : > "$TEST_DIR/mg_front.err"
    ./scripts/kosha-front --listen 127.0.0.1:16691 --sessions 8 --data "$MG_D" > /dev/null 2> "$TEST_DIR/mg_front.err" &
    MG_F=$!
    for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/mg_front.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "kosha-front: listening" "$TEST_DIR/mg_front.err"
    MG_C="host=127.0.0.1 port=16691 user=x dbname=kosha sslmode=disable"
    [ "$("$PG_BIN/psql" "$MG_C" -Atc 'SELECT * FROM t WHERE id = 5500;')" = "5500|92500|1" ]
    [ "$("$PG_BIN/psql" "$MG_C" -Atc 'SELECT id, val1 FROM t WHERE id = 100;')" = "100|11500" ]
    python3 tools/sessions/stale_check.py 127.0.0.1 16691 8 3 4 600000 > "$TEST_DIR/mg_stale1.out" 2>&1
    python3 tools/sessions/stale_check.py 127.0.0.1 16691 8 2 4 700000 extended > "$TEST_DIR/mg_stale2.out" 2>&1
    grep -q "failures 0 " "$TEST_DIR/mg_stale1.out"
    grep -q "failures 0 " "$TEST_DIR/mg_stale2.out"
    MG_KEYS=$(( $(sed -n 's/.*| keys \([0-9]*\) |.*/\1/p' "$TEST_DIR/mg_stale1.out") + $(sed -n 's/.*| keys \([0-9]*\) |.*/\1/p' "$TEST_DIR/mg_stale2.out") ))
    [ "$MG_KEYS" -gt 0 ]
    MG_W=$("$PG_BIN/psql" "$MG_C" -Atc 'SELECT COUNT(*), SUM(val1) FROM t;')
    kill "$MG_F" 2>/dev/null || true; wait "$MG_F" 2>/dev/null || true
    [ "$(echo "$MG_W" | cut -d'|' -f1)" -eq $((6000 + MG_KEYS)) ]
    MG_CLI=$(YANTRA_STEPS=20000000000 YANTRA_FILES="$MG_D" sassembly-run build/kosha_t1.elf select 0 2>/dev/null | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*')
    [ "$MG_CLI" = "पङ्क्तिगणः $(echo "$MG_W" | cut -d'|' -f1) | योगफलम् $(echo "$MG_W" | cut -d'|' -f2)" ]
    [ -f "$MG_D/कोषपृष्ठसार" ]
    echo "✓ Test 41: 8 sessions writing at once on a 6,000-row table with overflow pages - no stale read, no lost row ($((6000 + MG_KEYS)) rows, the CLI reads the same count and sum), with lazy page loading under --sessions!"
else
    echo "✓ Test 41: sessions on a table with overflow pages skipped (needs psql)"
fi
