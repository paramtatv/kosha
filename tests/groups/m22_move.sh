# Test group "m22_move" (v0.9.22): rows written before v0.9.21 move to their page under the 64-page placement.
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19760-19769.
# 1. A directory the v0.9.22 CLI filled (rows on page id mod 8, then the overflow pages): an UPDATE through the server
#    moves the row to page id mod 64; the CLI then finds it there with the new value, counts and sums agree,
#    and the old page holds one row fewer.
# 2. Under kosha-front --sessions 4, pgbench UPDATEs from 4 clients on such a directory: the sum of val1 grows
#    by exactly the number of transactions (the moves reach every other session as a delete and an insert),
#    and the eight old pages get smaller.
M22_D="$TEST_DIR/m22"
rm -rf "$M22_D"; mkdir -p "$M22_D/a"
m22_cli() { local d="$1"; shift; YANTRA_STEPS=8000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
# tests/fixtures/rows8_v0922.tgz: a directory the v0.9.22 CLI filled with ids 200..263 (and its first rows
# 101..103), every row on page id mod 8; from v0.9.23 the CLI places rows on page id mod 64 itself
tar -C "$M22_D/a" -xzf tests/fixtures/rows8_v0922.tgz
m22_cli "$M22_D/a" find 201 | grep -q "वृक्षप्राप्तम् 201 | पृष्ठम् 1 | मानम् 201 "
m22_cli "$M22_D/a" find 250 | grep -q "वृक्षप्राप्तम् 250 | पृष्ठम् 2 | मानम् 250 "
M22_P1=$(wc -c < "$M22_D/a/कोषपृष्ठम्१" | tr -d ' ')
m22_cli "$M22_D/a" select 0 | grep "पङ्क्तिगणः" > "$M22_D/before.txt"
if [ -n "$PG_BIN" ]; then
    : > "$M22_D/a.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$M22_D/a" --record-events "$M22_D/a.log" --listen 127.0.0.1:19760 build/kosha_pg.elf > /dev/null 2> "$M22_D/a.err" &
    M22_PID=$!
    for _ in $(seq 1 200); do grep -q "socket: listening" "$M22_D/a.err" 2>/dev/null && break; sleep 0.05; done
    M22_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=19760 user=x dbname=kosha sslmode=disable" -At \
        -c "UPDATE t SET val1 = 7201 WHERE id = 201;" -c "UPDATE t SET val1 = val1 + 1 WHERE id = 250;" \
        -c "UPDATE t SET val1 = 7202 WHERE id = 201;" -c "SELECT * FROM t WHERE id = 201;" 2>&1 || true)
    wait "$M22_PID" || true
    echo "$M22_OUT" | grep -qx "201|7202|1"
    # 201 mod 64 = 9, 250 mod 64 = 58: moved; page 1 lost row 201
    m22_cli "$M22_D/a" find 201 | grep -q "वृक्षप्राप्तम् 201 | पृष्ठम् 9 | मानम् 7202 "
    m22_cli "$M22_D/a" find 250 | grep -q "वृक्षप्राप्तम् 250 | पृष्ठम् 58 | मानम् 251 "
    [ "$(wc -c < "$M22_D/a/कोषपृष्ठम्१" | tr -d ' ')" -eq $((M22_P1 - 40)) ]
    M22_AFTER=$(m22_cli "$M22_D/a" select 0 | grep "पङ्क्तिगणः")
    [ "$(echo "$M22_AFTER" | sed 's/.*पङ्क्तिगणः \([0-9]*\) .*/\1/')" = "$(sed 's/.*पङ्क्तिगणः \([0-9]*\) .*/\1/' "$M22_D/before.txt")" ]

    # 2. four sessions at once on the same directory (ids 200..263 all exist; most still on pages 0..7)
    M22_B0=$(cat "$M22_D"/a/कोषपृष्ठम्[०-७] | wc -c | tr -d ' ')
    printf '\\set a random(200, 263)\nUPDATE t SET val1 = val1 + 1 WHERE id = :a;\n' > "$M22_D/upd.sql"
    : > "$M22_D/front.err"
    ./scripts/kosha-front --listen 127.0.0.1:19761 --sessions 4 --data "$M22_D/a" --durable off > /dev/null 2> "$M22_D/front.err" &
    M22_FRONT=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$M22_D/front.err" 2>/dev/null && break; sleep 0.05; done
    M22_L="host=127.0.0.1 port=19761 user=x dbname=kosha sslmode=disable"
    M22_S0=$("$PG_BIN/psql" "$M22_L" -Atc "SELECT SUM(val1) FROM t;")
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19761 -U x -n -c 4 -j 4 -T 6 -f "$M22_D/upd.sql" kosha > "$M22_D/pgb.out" 2>&1
    M22_N=$(sed -n 's/^number of transactions actually processed: \([0-9]*\).*/\1/p' "$M22_D/pgb.out")
    M22_S1=$("$PG_BIN/psql" "$M22_L" -Atc "SELECT SUM(val1) FROM t;")
    kill "$M22_FRONT" 2>/dev/null || true; wait "$M22_FRONT" 2>/dev/null || true
    [ "${M22_N:-0}" -gt 100 ]
    [ "$M22_S1" -eq $((M22_S0 + M22_N)) ]
    [ "$(cat "$M22_D"/a/कोषपृष्ठम्[०-७] | wc -c | tr -d ' ')" -lt "$M22_B0" ]
    m22_cli "$M22_D/a" select 0 | grep -q "पङ्क्तिगणः 67 | योगफलम् $M22_S1"
fi
echo "✓ Test 72 (m22_move): rows written before v0.9.21 move to page id mod 64 when an UPDATE changes them (the CLI finds them there), and 4 sessions under kosha-front keep the sum exact while rows move"
