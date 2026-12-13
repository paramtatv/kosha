# Test group "lazy2" (v0.9.8; sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 16300-16349).
# Lazy page loading (a session reads only the pages of table t its statements need) in the three cases
# where v0.9.7 loaded everything:
#  42a. with a master key: a page is recognised by the tag of its encrypted file, nothing is decrypted
#  42b. without overflow pages: a table of 1,024 rows or more gets a summary file; a small table gets none
#  42c. under kosha-front --sessions with a master key: 8 sessions writing at once (Test 41 does this
#       without a key), and a commit of several pages by one session is seen by a session that has left
#       those pages on disk
if [ -n "$PG_BIN" ]; then
    # lz_one <dir> <psql args...>: one server process, one psql run; output in $LZ_OUT, instructions in $LZ_STEPS
    lz_one() {
        local dir="$1"; shift
        : > "$TEST_DIR/lz.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/lz.log" --listen "127.0.0.1:16300" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/lz.err" &
        local pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/lz.err" 2>/dev/null && break; sleep 0.05; done
        LZ_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=16300 user=x dbname=kosha sslmode=disable" -At "$@" 2>&1 || true)
        wait "$pid" || true
        LZ_STEPS=$(awk '/^steps:/{print $2}' "$TEST_DIR/lz.err")
    }
    lz_cli() { local dir="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" 2>&1 || true; }
    lz_sum() { lz_cli "$1" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*'; }

    # --- 42a. master key, 6,000 rows = 12 pages (four overflow pages), every file encrypted
    LZ_K="$TEST_DIR/lz_keyed"; mkdir -p "$LZ_K"
    lz_cli "$LZ_K" tde-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" | grep -q "मुख्यकुञ्जीनिर्माणम् | 1"
    lz_cli "$LZ_K" bench-ops 6000 | grep -q "निवेशाः 6000 "
    LZ_SUM0=$(lz_sum "$LZ_K" | sed -n 's/.*योगफलम् \([0-9]*\).*/\1/p')
    lz_one "$LZ_K" -c "SELECT * FROM t WHERE id = 5000;"            # first session: every page is read, the summary is written
    if [ "$LZ_OUT" != "5000|85000|1" ]; then false; fi
    LZ_KFULL=$LZ_STEPS
    if [ "$(xxd -p -l 8 "$LZ_K/कोषपृष्ठसार")" != "4b4f534841544445" ]; then false; fi     # the summary is encrypted too
    lz_one "$LZ_K" -c "SELECT * FROM t WHERE id = 5000;"
    if [ "$LZ_OUT" != "5000|85000|1" ]; then false; fi
    if [ "$((LZ_STEPS * 4))" -ge "$LZ_KFULL" ]; then false; fi      # one page decrypted instead of twelve
    LZ_KPOINT=$LZ_STEPS
    # writes on a partly loaded table (one page written directly; then three pages in one commit, through the journal)
    lz_one "$LZ_K" -c "UPDATE t SET val1 = 5 WHERE id = 5000;" -c "INSERT INTO t VALUES (5001, 1, 1);" -c "INSERT INTO t VALUES (70001, 9, 2);" -c "SELECT * FROM t WHERE id = 5000;"
    if [ "$(grep -c "duplicate key" <<< "$LZ_OUT")" -ne 1 ]; then false; fi
    if [ "$(tail -1 <<< "$LZ_OUT")" != "5000|5|1" ]; then false; fi
    lz_one "$LZ_K" -c "BEGIN;" -c "UPDATE t SET val1 = 6 WHERE id = 1500;" -c "UPDATE t SET val1 = 7 WHERE id = 3;" -c "DELETE FROM t WHERE id = 4000;" -c "COMMIT;"
    if grep -q "ERROR" <<< "$LZ_OUT"; then false; fi
    LZ_WANT=$((LZ_SUM0 - 85000 + 5 + 9 - 32500 + 6 - 10045 + 7 - 70000))
    lz_one "$LZ_K" -c "SELECT val1 FROM t WHERE id = 1500;" -c "SELECT val1 FROM t WHERE id = 3;" -c "SELECT COUNT(*) FROM t WHERE id = 4000;" -c "SELECT val1 FROM t WHERE id = 70001;"
    if [ "$LZ_OUT" != "6
7
0
9" ]; then false; fi
    lz_one "$LZ_K" -c "SELECT * FROM t WHERE id = 5000;"
    if [ "$LZ_OUT" != "5000|5|1" ]; then false; fi
    if [ "$((LZ_STEPS * 4))" -ge "$LZ_KFULL" ]; then false; fi      # lazy again once the written pages have been read once
    lz_one "$LZ_K" -c "SELECT COUNT(*), SUM(val1) FROM t;"
    if [ "$LZ_OUT" != "6000|$LZ_WANT" ]; then false; fi
    if [ "$(lz_sum "$LZ_K")" != "पङ्क्तिगणः 6000 | योगफलम् $LZ_WANT" ]; then false; fi
    # a change made by the CLI is seen (the tag of the page file differs from the summary's)
    lz_cli "$LZ_K" update 5000 4242 | grep -q "संशोधनम्सफलम् 5000"
    lz_one "$LZ_K" -c "SELECT * FROM t WHERE id = 5000;"
    if [ "$LZ_OUT" != "5000|4242|1" ]; then false; fi
    # a page file changed underneath (one octet of its body): a statement that needs the page gets no row from
    # it and the session stops answering from that directory, exactly as without lazy loading
    cp "$LZ_K/कोषपृष्ठम्३" "$TEST_DIR/lz_page3"
    python3 - "$LZ_K/कोषपृष्ठम्३" <<'PY'
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
d[200] ^= 0x01
open(sys.argv[1], 'wb').write(d)
PY
    lz_one "$LZ_K" -c "SELECT * FROM t WHERE id = 5000;" -c "SELECT * FROM t WHERE id = 3;"
    if grep -q "^3|" <<< "$LZ_OUT"; then false; fi
    cp "$TEST_DIR/lz_page3" "$LZ_K/कोषपृष्ठम्३"
    lz_one "$LZ_K" -c "SELECT val1 FROM t WHERE id = 3;"
    if [ "$LZ_OUT" != "7" ]; then false; fi

    # --- 42b. no pages above 7: 2,000 rows on the eight home pages (v0.9.23: the CLI places rows on page id mod 64,
    #     so this directory is one the v0.9.22 CLI wrote, tests/fixtures/rows8_2000_v0922.tgz: bench-ops 2000)
    LZ_S="$TEST_DIR/lz_small"; mkdir -p "$LZ_S"
    tar -C "$LZ_S" -xzf tests/fixtures/rows8_2000_v0922.tgz
    if [ -e "$LZ_S/कोषपृष्ठम्८" ]; then false; fi
    lz_one "$LZ_S" -c "SELECT * FROM t WHERE id = 1500;"            # starts the summary file
    if [ "$LZ_OUT" != "1500|32500|1" ]; then false; fi
    LZ_SFULL=$LZ_STEPS
    if [ ! -f "$LZ_S/कोषपृष्ठसार" ]; then false; fi
    lz_one "$LZ_S" -c "SELECT * FROM t WHERE id = 1500;"            # reads every page once more and records the files
    lz_one "$LZ_S" -c "SELECT * FROM t WHERE id = 1500;"
    if [ "$LZ_OUT" != "1500|32500|1" ]; then false; fi
    if [ "$((LZ_STEPS * 3))" -ge "$LZ_SFULL" ]; then false; fi
    LZ_SPOINT=$LZ_STEPS
    lz_one "$LZ_S" -c "UPDATE t SET val1 = 5 WHERE id = 1500;" -c "INSERT INTO t VALUES (1501, 1, 1);" -c "DELETE FROM t WHERE id = 7;" -c "INSERT INTO t VALUES (90001, 3, 1);"
    if [ "$(grep -c "duplicate key" <<< "$LZ_OUT")" -ne 1 ]; then false; fi
    lz_one "$LZ_S" -c "SELECT val1 FROM t WHERE id = 1500;" -c "SELECT COUNT(*) FROM t WHERE id = 7;" -c "SELECT val1 FROM t WHERE id = 90001;" -c "SELECT COUNT(*) FROM t;"
    if [ "$LZ_OUT" != "5
0
3
2000" ]; then false; fi
    lz_one "$LZ_S" -c "SELECT COUNT(*), SUM(val1) FROM t;"
    if [ "$(lz_sum "$LZ_S")" != "पङ्क्तिगणः $(cut -d'|' -f1 <<< "$LZ_OUT") | योगफलम् $(cut -d'|' -f2 <<< "$LZ_OUT")" ]; then false; fi
    # a small table gets no summary file (v0.9.23: not even with rows on pages 8..63, where the CLI now
    # puts them)
    LZ_T="$TEST_DIR/lz_tiny"; mkdir -p "$LZ_T"
    lz_cli "$LZ_T" bench-ops 500 | grep -q "निवेशाः 500 "
    lz_one "$LZ_T" -c "SELECT COUNT(*) FROM t;" -c "UPDATE t SET val1 = 1 WHERE id = 64;"
    lz_one "$LZ_T" -c "SELECT COUNT(*) FROM t;"
    if [ "$LZ_OUT" != "500" ]; then false; fi
    if [ -e "$LZ_T/कोषपृष्ठसार" ]; then false; fi

    # --- 42c. kosha-front --sessions on the keyed directory
    : > "$TEST_DIR/lz_front.err"
    ./scripts/kosha-front --listen 127.0.0.1:16310 --sessions 8 --data "$LZ_K" --stats-file "$TEST_DIR/lz_stats" > /dev/null 2> "$TEST_DIR/lz_front.err" &
    LZ_F=$!
    for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/lz_front.err" 2>/dev/null && break; sleep 0.05; done
    grep -q "kosha-front: listening" "$TEST_DIR/lz_front.err"
    LZ_C="host=127.0.0.1 port=16310 user=x dbname=kosha sslmode=disable"
    # session A has looked at one row only; session B then commits rows on three other pages in one
    # transaction (and one new row); A must see all of it
    LZ_AB=$(python3 tools/sessions/lazy_pair.py 127.0.0.1 16310 2>&1 || true)
    if [ "$LZ_AB" != "ok" ]; then echo "lazy_pair: $LZ_AB" >&2; false; fi
    python3 tools/sessions/stale_check.py 127.0.0.1 16310 8 3 4 800000 > "$TEST_DIR/lz_stale1.out" 2>&1 || true
    python3 tools/sessions/stale_check.py 127.0.0.1 16310 8 2 4 900000 extended > "$TEST_DIR/lz_stale2.out" 2>&1 || true
    grep -q "failures 0 " "$TEST_DIR/lz_stale1.out"
    grep -q "failures 0 " "$TEST_DIR/lz_stale2.out"
    LZ_KEYS=$(( $(sed -n 's/.*| keys \([0-9]*\) |.*/\1/p' "$TEST_DIR/lz_stale1.out") + $(sed -n 's/.*| keys \([0-9]*\) |.*/\1/p' "$TEST_DIR/lz_stale2.out") ))
    if [ "$LZ_KEYS" -le 0 ]; then false; fi
    LZ_W=$("$PG_BIN/psql" "$LZ_C" -Atc 'SELECT COUNT(*), SUM(val1) FROM t;')
    kill "$LZ_F" 2>/dev/null || true; wait "$LZ_F" 2>/dev/null || true
    if [ "$(cut -d'|' -f1 <<< "$LZ_W")" -ne $((6000 + 1 + LZ_KEYS)) ]; then false; fi
    if [ "$(lz_sum "$LZ_K")" != "पङ्क्तिगणः $(cut -d'|' -f1 <<< "$LZ_W") | योगफलम् $(cut -d'|' -f2 <<< "$LZ_W")" ]; then false; fi
    for LZ_FILE in "$LZ_K"/कोषपृष्ठम्* "$LZ_K/कोषपृष्ठसार" "$LZ_K/कोषसूची"; do
        if [ "$(xxd -p -l 8 "$LZ_FILE")" != "4b4f534841544445" ]; then echo "not encrypted: $LZ_FILE" >&2; false; fi
    done
    echo "  (lazy loading, point lookup session: master key, 6,000 rows $LZ_KFULL -> $LZ_KPOINT instructions; no overflow pages, 2,000 rows $LZ_SFULL -> $LZ_SPOINT)"
    echo "✓ Test 47: lazy page loading with a master key (pages recognised by their tags), without overflow pages (summary from 1,024 rows) and under --sessions with a key (8 sessions writing, a several-page commit seen by a session that left those pages on disk; $(cut -d'|' -f1 <<< "$LZ_W") rows, the CLI reads the same count and sum) verified!"
else
    echo "✓ Test 47: lazy page loading with a key, without overflow pages and under --sessions skipped (needs psql)"
fi
