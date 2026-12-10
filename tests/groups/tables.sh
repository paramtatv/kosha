# Test group "tables": dynamic CREATE TABLE store beyond 512 rows and large relational tables over pgwire.
# Sourced from tests/run_tests.sh (uses PG_BIN and TEST_DIR). TCP ports 15760-15789.
if [ -n "$PG_BIN" ]; then
    TB_STEPS=20000000000
    # tb_sess <dir> <port> <sqlfile> [user password]: one server process, one psql session (-At -f); the
    # server's standard error (with its "steps:" line) is left in $TEST_DIR/tb.err
    tb_sess() {
        local dir="$1" port="$2" sqlf="$3" user="${4:-x}" pw="${5:-}"
        : > "$TEST_DIR/tb.err"
        YANTRA_STEPS=$TB_STEPS yantra-run --files "$dir" --record-events "$TEST_DIR/tb.log" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$TEST_DIR/tb.out" 2> "$TEST_DIR/tb.err" &
        local pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/tb.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
        PGPASSWORD="$pw" "$PG_BIN/psql" "host=127.0.0.1 port=${port} user=${user} dbname=kosha sslmode=disable" -At -f "$sqlf" 2>&1 || true
        wait "$pid" || true
    }
    tb_steps() { awk '/^steps:/{print $2}' "$TEST_DIR/tb.err"; }
    tb_cli() { YANTRA_STEPS=4000000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf "${@:2}" 2>&1; }
    tb_new() { mkdir -p "$1"; YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1; }

    # ---- A. two tables filled alternately to 32,768 rows in all, every column type, then the full-store error
    TB_A="$TEST_DIR/tb_a"; tb_new "$TB_A"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE big (id INT, v INT, name TEXT);"
        print "CREATE TABLE other (k BIGINT, ok BOOLEAN, amt NUMERIC(12,4), note TEXT, ts TIMESTAMP, u UUID, j JSONB, b BYTEA);"
        print "BEGIN;"
        for (i = 1; i <= 32768; i++) {
            if (i % 4 == 0) {
                printf "INSERT INTO other VALUES (%d, %s, %d.25, %snote %d%s, %s2026-12-09 10:00:00%s, %s00000000-0000-4000-8000-%012d%s, %s{\"n\": %d, \"tag\": \"t%d\"}%s, %s\\x%08x%s);\n", i, (i % 8 == 0 ? "true" : "false"), i, q, i, q, q, q, q, i, q, q, i, i, q, q, i, q
                printf "%d|%s|%d.2500|note %d|2026-12-09 10:00:00|00000000-0000-4000-8000-%012d|{\"n\": %d, \"tag\": \"t%d\"}|\\x%08x\n", i, (i % 8 == 0 ? "t" : "f"), i, i, i, i, i, i > "'"$TEST_DIR"'/tb_other.exp"
            } else {
                printf "INSERT INTO big VALUES (%d, %d, %sname%d%s);\n", i, i * 3, q, i, q
                printf "%d|%d|name%d\n", i, i * 3, i > "'"$TEST_DIR"'/tb_big.exp"
            }
        }
        print "COMMIT;"
        print "INSERT INTO big VALUES (99999, 1, " q "overflow" q ");"
        print "SELECT * FROM pg_tables;"
    }' > "$TEST_DIR/tb_fill.sql"
    tb_sess "$TB_A" 15760 "$TEST_DIR/tb_fill.sql" > "$TEST_DIR/tb_fill.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/tb_fill.out")" -eq 32768 ]
    [ "$(grep -c "ERROR:  dynamic table row store full" "$TEST_DIR/tb_fill.out")" -eq 1 ]
    [ "$(grep -c "ERROR" "$TEST_DIR/tb_fill.out")" -eq 1 ]
    grep -q "^big|3|24576$" "$TEST_DIR/tb_fill.out"
    grep -q "^other|8|8192$" "$TEST_DIR/tb_fill.out"
    # after a restart: every row of both tables, in insertion order, with every column type intact
    printf 'SELECT * FROM big;\n' > "$TEST_DIR/tb_q1.sql"
    tb_sess "$TB_A" 15761 "$TEST_DIR/tb_q1.sql" > "$TEST_DIR/tb_big.out"
    cmp -s "$TEST_DIR/tb_big.out" "$TEST_DIR/tb_big.exp"
    printf 'SELECT * FROM other;\n' > "$TEST_DIR/tb_q2.sql"
    tb_sess "$TB_A" 15762 "$TEST_DIR/tb_q2.sql" > "$TEST_DIR/tb_other.out"
    cmp -s "$TEST_DIR/tb_other.out" "$TEST_DIR/tb_other.exp"
    cat > "$TEST_DIR/tb_q3.sql" <<'TBSQL'
SELECT * FROM big WHERE id = 513;
SELECT * FROM big WHERE id = 32767;
SELECT * FROM other WHERE k = 32768;
SELECT k, j->>'tag' FROM other;
INSERT INTO other VALUES (5, true, 1.5, 'x', '2026-12-09 10:00:00', NULL, '{"n": 1}', '\x01');
INSERT INTO big VALUES (99998, 1, 'overflow');
SELECT * FROM big WHERE id = 99998;
SELECT * FROM pg_tables;
TBSQL
    tb_sess "$TB_A" 15763 "$TEST_DIR/tb_q3.sql" > "$TEST_DIR/tb_q3.out"
    grep -q "^513|1539|name513$" "$TEST_DIR/tb_q3.out"
    grep -q "^32767|98301|name32767$" "$TEST_DIR/tb_q3.out"
    grep -qF '32768|t|32768.2500|note 32768|2026-12-09 10:00:00|00000000-0000-4000-8000-000000032768|{"n": 32768, "tag": "t32768"}|\x00008000' "$TEST_DIR/tb_q3.out"
    [ "$(grep -c '^[0-9]*|t[0-9]*$' "$TEST_DIR/tb_q3.out")" -eq 8192 ]
    grep -q "^32768|t32768$" "$TEST_DIR/tb_q3.out"
    [ "$(grep -c "ERROR:  dynamic table row store full" "$TEST_DIR/tb_q3.out")" -eq 2 ]
    if grep -q "^99998|" "$TEST_DIR/tb_q3.out"; then false; fi
    grep -q "^big|3|24576$" "$TEST_DIR/tb_q3.out"
    grep -q "^other|8|8192$" "$TEST_DIR/tb_q3.out"
    # the CLI engine reads the same store: load ok | 2 active tables | 32,768 rows
    tb_cli "$TB_A" type-test | grep -q "सारणीपरीक्षा | 1 | 2 | 32768"
    # a store whose totals file is missing, or one of whose row files is damaged, is refused loudly on write
    TB_DMG="$TEST_DIR/tb_dmg"; cp -R "$TB_A" "$TB_DMG"; rm "$TB_DMG/कोषसारणीशीर्षम्"
    printf "INSERT INTO big VALUES (7, 7, 'seven');\nCREATE TABLE more (id INT);\n" > "$TEST_DIR/tb_q4.sql"
    tb_sess "$TB_DMG" 15764 "$TEST_DIR/tb_q4.sql" > "$TEST_DIR/tb_q4.out"
    [ "$(grep -c "ERROR:  dynamic table store damaged" "$TEST_DIR/tb_q4.out")" -eq 2 ]
    rm -rf "$TB_DMG"; cp -R "$TB_A" "$TB_DMG"
    printf '\377' | dd of="$TB_DMG/कोषसारणीखण्डः३" bs=1 seek=100 conv=notrunc 2>/dev/null
    tb_sess "$TB_DMG" 15764 "$TEST_DIR/tb_q4.sql" > "$TEST_DIR/tb_q4.out"
    [ "$(grep -c "ERROR:  dynamic table store damaged" "$TEST_DIR/tb_q4.out")" -eq 2 ]
    rm -rf "$TB_DMG"
    # DROP TABLE gives its rows back: the 24,576 rows of `big` become room for a new table; `other` is intact
    awk 'BEGIN {
        q = "\047"
        print "DROP TABLE big;"
        print "CREATE TABLE again (id INT, note TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 24576; i++) printf "INSERT INTO again VALUES (%d, %sre%d%s);\n", i, q, i, q
        print "COMMIT;"
        print "INSERT INTO again VALUES (24577, " q "overflow" q ");"
        print "SELECT * FROM pg_tables;"
    }' > "$TEST_DIR/tb_reuse.sql"
    tb_sess "$TB_A" 15765 "$TEST_DIR/tb_reuse.sql" > "$TEST_DIR/tb_reuse.out"
    grep -q "^DROP TABLE$" "$TEST_DIR/tb_reuse.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/tb_reuse.out")" -eq 24576 ]
    [ "$(grep -c "ERROR:  dynamic table row store full" "$TEST_DIR/tb_reuse.out")" -eq 1 ]
    grep -q "^again|2|24576$" "$TEST_DIR/tb_reuse.out"
    if grep -q "^big|" "$TEST_DIR/tb_reuse.out"; then false; fi
    tb_sess "$TB_A" 15766 "$TEST_DIR/tb_q2.sql" > "$TEST_DIR/tb_other.out"
    cmp -s "$TEST_DIR/tb_other.out" "$TEST_DIR/tb_other.exp"
    printf 'SELECT * FROM again WHERE id = 24576;\nSELECT * FROM again WHERE id = 1;\nSELECT * FROM big;\n' > "$TEST_DIR/tb_q5.sql"
    tb_sess "$TB_A" 15767 "$TEST_DIR/tb_q5.sql" > "$TEST_DIR/tb_q5.out"
    grep -q "^24576|re24576$" "$TEST_DIR/tb_q5.out"
    grep -q "^1|re1$" "$TEST_DIR/tb_q5.out"
    if grep -q "name" "$TEST_DIR/tb_q5.out"; then false; fi
    tb_cli "$TB_A" type-test | grep -q "सारणीपरीक्षा | 1 | 2 | 32768"
    echo "✓ Test 36a: dynamic tables to 32,768 rows (two tables interleaved, all 8 column types, restart, CLI read, full-store error, damaged-store error & DROP TABLE reuse) verified!"

    # ---- B. the other limits answer with an error instead of losing data
    TB_B="$TEST_DIR/tb_b"; tb_new "$TB_B"
    {
        for i in $(seq 1 17); do echo "CREATE TABLE l$i (id INT);"; done
        echo "CREATE TABLE l3 (id INT, x INT);"
        echo "DROP TABLE l16;"
        echo "CREATE TABLE wide (c1 INT, c2 INT, c3 INT, c4 INT, c5 INT, c6 INT, c7 INT, c8 INT, c9 INT);"
        echo "SELECT * FROM pg_tables;"
        for i in $(seq 1 20); do echo "CREATE TABLE re (id INT, note TEXT);"; echo "INSERT INTO re VALUES ($i, 'round $i');"; echo "SELECT * FROM re;"; echo "DROP TABLE re;"; done
        echo "INSERT INTO l3 VALUES (33);"
        echo "SELECT * FROM l3;"
    } > "$TEST_DIR/tb_lim.sql"
    tb_sess "$TB_B" 15768 "$TEST_DIR/tb_lim.sql" > "$TEST_DIR/tb_lim.out"
    [ "$(grep -c "^CREATE TABLE$" "$TEST_DIR/tb_lim.out")" -eq 36 ]
    [ "$(grep -c "ERROR:  too many dynamic tables" "$TEST_DIR/tb_lim.out")" -eq 1 ]
    [ "$(grep -c "ERROR:  relation already exists" "$TEST_DIR/tb_lim.out")" -eq 1 ]
    [ "$(grep -c "ERROR:  tables can have at most 8 columns" "$TEST_DIR/tb_lim.out")" -eq 1 ]
    [ "$(grep -c "ERROR" "$TEST_DIR/tb_lim.out")" -eq 3 ]
    grep -q "^l3|1|0$" "$TEST_DIR/tb_lim.out"
    if grep -q "^wide|" "$TEST_DIR/tb_lim.out"; then false; fi
    if grep -q "^l16|" "$TEST_DIR/tb_lim.out"; then false; fi
    if grep -q "^l17|" "$TEST_DIR/tb_lim.out"; then false; fi
    for i in 1 7 20; do grep -q "^$i|round $i$" "$TEST_DIR/tb_lim.out"; done
    [ "$(grep -c "|round " "$TEST_DIR/tb_lim.out")" -eq 20 ]
    grep -q "^33$" "$TEST_DIR/tb_lim.out"
    tb_cli "$TB_B" type-test | grep -q "सारणीपरीक्षा | 1 | 15 | 1"
    # value store: 4,194,304 octets; the insert that does not fit is refused and leaves no row behind
    TB_PAD=$(printf 'v%.0s' $(seq 1 460))
    awk -v pad="$TB_PAD" 'BEGIN {
        q = "\047"
        print "CREATE TABLE blob (id INT, note TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 9100; i++) {
            printf "INSERT INTO blob VALUES (%d, %s%s%05d%s);\n", i, q, pad, i, q
            # the last 150 run outside the transaction: since v0.9.7 an error inside BEGIN..COMMIT takes the
            # whole transaction back (as in PostgreSQL), and this test is about the rows that fit staying
            if (i == 8950) print "COMMIT;"
        }
        print "SELECT * FROM pg_tables;"
    }' > "$TEST_DIR/tb_val.sql"
    tb_sess "$TB_B" 15769 "$TEST_DIR/tb_val.sql" > "$TEST_DIR/tb_val.out"
    TB_VOK=$(grep -c "^INSERT 0 1$" "$TEST_DIR/tb_val.out")
    [ "$TB_VOK" -gt 8900 ]
    [ "$TB_VOK" -lt 9100 ]
    [ "$(grep -c "ERROR:  dynamic table value store full" "$TEST_DIR/tb_val.out")" -eq $((9100 - TB_VOK)) ]
    grep -q "^blob|2|$TB_VOK$" "$TEST_DIR/tb_val.out"
    printf 'SELECT * FROM blob WHERE id = %d;\nSELECT * FROM blob WHERE id = %d;\nSELECT * FROM blob WHERE id = 600;\nSELECT * FROM pg_tables;\n' "$TB_VOK" "$((TB_VOK + 1))" > "$TEST_DIR/tb_q6.sql"
    tb_sess "$TB_B" 15770 "$TEST_DIR/tb_q6.sql" > "$TEST_DIR/tb_q6.out"
    grep -q "^$TB_VOK|${TB_PAD}$(printf '%05d' "$TB_VOK")$" "$TEST_DIR/tb_q6.out"
    grep -q "^600|${TB_PAD}00600$" "$TEST_DIR/tb_q6.out"
    if grep -q "^$((TB_VOK + 1))|" "$TEST_DIR/tb_q6.out"; then false; fi
    grep -q "^blob|2|$TB_VOK$" "$TEST_DIR/tb_q6.out"
    echo "✓ Test 36b: dynamic table limits (16 tables, 8 columns, existing name, slot reuse after DROP, 4 MB value store) answer with errors, nothing dropped silently!"

    # ---- C. a catalog file written by v0.9.4 loads, and a small store is still written byte for byte as before
    TB_C="$TEST_DIR/tb_c"; tb_new "$TB_C"
    xxd -r -p tests/fixtures/tables_catalog_v094.hex > "$TB_C/कोषसारणयः"
    cat > "$TEST_DIR/tb_old.sql" <<'TBSQL'
INSERT INTO s2 VALUES (4, 'four');
INSERT INTO acc VALUES (7, true, 0.5, 'third', '2026-12-09 01:02:03', '00000000-0000-4000-8000-000000000007', '{"role":"new","tier":3}', '\x07');
SELECT * FROM acc;
SELECT * FROM s2;
SELECT * FROM pg_tables;
TBSQL
    tb_sess "$TB_C" 15771 "$TEST_DIR/tb_old.sql" > "$TEST_DIR/tb_old.out"
    grep -qF '1|t|12345.6789|first owner|2026-12-08 22:15:00|550e8400-e29b-41d4-a716-446655440000|{"role":"architect","tier":1}|\xdeadbeef' "$TEST_DIR/tb_old.out"
    grep -qF -- '-42|f|-99.5000|second|2026-12-08 22:20:00||{"role":"mathematician","tier":2}|\x010203' "$TEST_DIR/tb_old.out"
    grep -q "^3|three$" "$TEST_DIR/tb_old.out"
    grep -q "^acc|8|3$" "$TEST_DIR/tb_old.out"
    grep -q "^s2|2|4$" "$TEST_DIR/tb_old.out"
    xxd -r -p tests/fixtures/tables_catalog_v094_after.hex | cmp -s - "$TB_C/कोषसारणयः"
    [ ! -e "$TB_C/कोषसारणीशीर्षम्" ]
    echo "✓ Test 36c: v0.9.4 dynamic-table catalog file loads and a small catalog is written byte-identically (no extra files)!"

    # ---- D. department boundary on a table that has grown past 512 rows
    TB_D="$TEST_DIR/tb_d"; tb_new "$TB_D"
    YANTRA_STEPS=100000000 YANTRA_FILES="$TB_D" sassembly-run build/kosha_t1.elf auth-init root 'Tables-Root-1' 64 2>&1 | grep -q "अधिकारप्रारम्भः | 1"
    awk 'BEGIN {
        q = "\047"
        print "CREATE ROLE dan WRITER DEPT 1 PASSWORD " q "dan-pass-1" q ";"
        print "CREATE ROLE eve WRITER DEPT 2 PASSWORD " q "eve-pass-2" q ";"
        print "CREATE TABLE led (id INT, amt INT);"
        print "CREATE TABLE pub (id INT, amt INT);"
        print "BEGIN;"
        for (i = 1; i <= 700; i++) { printf "INSERT INTO led VALUES (%d, %d);\n", i, 500000 + i; printf "INSERT INTO pub VALUES (%d, %d);\n", i, 900000 + i }
        print "COMMIT;"
        print "ALTER TABLE led DEPT 2;"
    }' > "$TEST_DIR/tb_dep.sql"
    tb_sess "$TB_D" 15772 "$TEST_DIR/tb_dep.sql" root 'Tables-Root-1' > "$TEST_DIR/tb_dep.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/tb_dep.out")" -eq 1400 ]
    if grep -q "ERROR" "$TEST_DIR/tb_dep.out"; then false; fi
    printf 'SELECT * FROM led WHERE id = 650;\nSELECT * FROM led;\nINSERT INTO led VALUES (701, 1);\nSELECT * FROM pub WHERE id = 650;\nSELECT * FROM pg_tables;\n' > "$TEST_DIR/tb_q7.sql"
    tb_sess "$TB_D" 15773 "$TEST_DIR/tb_q7.sql" dan 'dan-pass-1' > "$TEST_DIR/tb_dan.out"
    [ "$(grep -c "ERROR:  access denied" "$TEST_DIR/tb_dan.out")" -eq 3 ]
    if grep -q "5006" "$TEST_DIR/tb_dan.out"; then false; fi
    grep -q "^650|900650$" "$TEST_DIR/tb_dan.out"
    grep -q "^pub|" "$TEST_DIR/tb_dan.out"
    if grep -q "^led|" "$TEST_DIR/tb_dan.out"; then false; fi
    tb_sess "$TB_D" 15774 "$TEST_DIR/tb_q7.sql" eve 'eve-pass-2' > "$TEST_DIR/tb_eve.out"
    if grep -q "ERROR" "$TEST_DIR/tb_eve.out"; then false; fi
    grep -q "^650|500650$" "$TEST_DIR/tb_eve.out"
    [ "$(grep -c "^[0-9]*|500[0-9]*$" "$TEST_DIR/tb_eve.out")" -eq 701 ]
    grep -q "^led|2|701$" "$TEST_DIR/tb_eve.out"
    tb_sess "$TB_D" 15775 "$TEST_DIR/tb_q7.sql" dan 'dan-pass-1' > "$TEST_DIR/tb_dan.out"
    [ "$(grep -c "ERROR:  access denied" "$TEST_DIR/tb_dan.out")" -eq 3 ]
    echo "✓ Test 36d: department boundary holds on a dynamic table grown past 512 rows (read, write, listing, restart)!"

    # ---- E. a full 32,768-row table t over pgwire: answers, writes, restart, CLI cross-check and session cost
    TB_E="$TEST_DIR/tb_e"; mkdir -p "$TB_E"
    YANTRA_STEPS=20000000000 YANTRA_FILES="$TB_E" sassembly-run build/kosha_t1.elf bench-ops 32768 >/dev/null 2>&1
    tb_cli "$TB_E" select 0 > "$TEST_DIR/tb_e.cli"
    grep -q "पङ्क्तिगणः 32768 | योगफलम् 8380989440" "$TEST_DIR/tb_e.cli"
    printf 'SELECT * FROM t WHERE id = 20000;\n' > "$TEST_DIR/tb_pt.sql"
    tb_sess "$TB_E" 15776 "$TEST_DIR/tb_pt.sql" > "$TEST_DIR/tb_pt.out"
    [ "$(cat "$TEST_DIR/tb_pt.out")" = "20000|310000|1" ]
    TB_PT_STEPS=$(tb_steps)
    # 154,112,867 instructions before this change, 77,221,983 after it
    [ "$TB_PT_STEPS" -lt 100000000 ]
    cat > "$TEST_DIR/tb_e1.sql" <<'TBSQL'
SELECT * FROM t WHERE id BETWEEN 32761 AND 32768;
SELECT * FROM t WHERE id BETWEEN 1 AND 3;
SELECT COUNT(*), SUM(val1) FROM t;
SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 30001 AND 32768;
SELECT COUNT(*), SUM(val1) FROM t WHERE val1 >= 501400;
BEGIN;
UPDATE t SET val1 = 777 WHERE id = 20000;
DELETE FROM t WHERE id = 3;
INSERT INTO t VALUES (900001, 5, 1);
COMMIT;
SELECT * FROM t WHERE id = 900001;
SELECT COUNT(*), SUM(val1) FROM t;
TBSQL
    tb_sess "$TB_E" 15777 "$TEST_DIR/tb_e1.sql" > "$TEST_DIR/tb_e1.out"
    [ "$(grep -cE "^327[0-9][0-9][|][0-9]+[|][0-9]+$" "$TEST_DIR/tb_e1.out")" -eq 8 ]
    grep -q "^32768|501520|" "$TEST_DIR/tb_e1.out"
    grep -q "^3|10045|" "$TEST_DIR/tb_e1.out"
    grep -q "^32768|8380989440$" "$TEST_DIR/tb_e1.out"
    grep -q "^2768|1330764440$" "$TEST_DIR/tb_e1.out"
    grep -q "^9|4513140$" "$TEST_DIR/tb_e1.out"
    grep -q "^UPDATE 1$" "$TEST_DIR/tb_e1.out"
    grep -q "^DELETE 1$" "$TEST_DIR/tb_e1.out"
    grep -q "^INSERT 0 1$" "$TEST_DIR/tb_e1.out"
    grep -q "^900001|5|1$" "$TEST_DIR/tb_e1.out"
    grep -q "^32768|8380670177$" "$TEST_DIR/tb_e1.out"
    printf 'SELECT * FROM t WHERE id = 20000;\nSELECT * FROM t WHERE id = 3;\nSELECT * FROM t WHERE id = 900001;\nSELECT COUNT(*), SUM(val1) FROM t;\n' > "$TEST_DIR/tb_e2.sql"
    tb_sess "$TB_E" 15778 "$TEST_DIR/tb_e2.sql" > "$TEST_DIR/tb_e2.out"
    grep -q "^20000|777|1$" "$TEST_DIR/tb_e2.out"
    if grep -q "^3|" "$TEST_DIR/tb_e2.out"; then false; fi
    grep -q "^900001|5|1$" "$TEST_DIR/tb_e2.out"
    grep -q "^32768|8380670177$" "$TEST_DIR/tb_e2.out"
    tb_cli "$TB_E" select 0 > "$TEST_DIR/tb_e.cli"
    grep -q "पङ्क्तिगणः 32768 | योगफलम् 8380670177" "$TEST_DIR/tb_e.cli"
    grep -q "पङ्क्तिः 900001 " "$TEST_DIR/tb_e.cli"
    echo "✓ Test 36e: 32,768-row table t over pgwire (point/range/aggregate, UPDATE/DELETE/INSERT, restart, CLI cross-check; point-lookup session $TB_PT_STEPS insns < 100M) verified!"

    # ---- F. with a master key, the files of a grown store (segments, value chunks, totals) are encrypted too
    TB_F="$TEST_DIR/tb_f"; tb_new "$TB_F"
    tb_cli "$TB_F" tde-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" | grep -q "मुख्यकुञ्जीनिर्माणम् | 1"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE sealed (id INT, note TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 900; i++) printf "INSERT INTO sealed VALUES (%d, %sWOMBAT-SEG-%d padding padding padding%s);\n", i, q, i, q
        print "COMMIT;"
    }' > "$TEST_DIR/tb_seal.sql"
    tb_sess "$TB_F" 15776 "$TEST_DIR/tb_seal.sql" > "$TEST_DIR/tb_seal.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/tb_seal.out")" -eq 900 ]
    printf 'SELECT * FROM sealed WHERE id = 877;\nSELECT * FROM pg_tables;\nINSERT INTO sealed VALUES (901, %snext%s);\n' "'" "'" > "$TEST_DIR/tb_seal2.sql"
    tb_sess "$TB_F" 15777 "$TEST_DIR/tb_seal2.sql" > "$TEST_DIR/tb_seal2.out"
    grep -q "^877|WOMBAT-SEG-877 padding padding padding$" "$TEST_DIR/tb_seal2.out"
    grep -q "^sealed|2|900$" "$TEST_DIR/tb_seal2.out"
    grep -q "^INSERT 0 1$" "$TEST_DIR/tb_seal2.out"
    TB_F_N=0
    for TB_F_FILE in "$TB_F"/कोषसारण*; do
        [ "$(xxd -p -l 8 "$TB_F_FILE")" = "4b4f534841544445" ]
        TB_F_N=$((TB_F_N + 1))
    done
    [ "$TB_F_N" -ge 4 ]
    ls "$TB_F" | grep -q "कोषसारणीखण्डः"
    ls "$TB_F" | grep -q "कोषसारणीदत्तम्"
    [ -f "$TB_F/कोषसारणीशीर्षम्" ]
    if grep -a -r -q "WOMBAT-SEG" "$TB_F"; then false; fi
    # without the key the server refuses the directory instead of showing an empty store
    mv "$TB_F/kosha_master.pem" "$TEST_DIR/tb_f_key"
    tb_sess "$TB_F" 15778 "$TEST_DIR/tb_seal2.sql" > "$TEST_DIR/tb_seal3.out"
    grep -q "data directory is encrypted" "$TEST_DIR/tb_seal3.out"
    if grep -q "WOMBAT" "$TEST_DIR/tb_seal3.out"; then false; fi
    echo "✓ Test 36f: grown dynamic-table store under a master key (segments, value chunks and totals file encrypted, read back after restart, refused without the key) verified!"
fi
