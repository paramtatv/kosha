# Test group "dyn": statements on dynamic (CREATE TABLE) tables - UPDATE and DELETE, WHERE and the select
# list applied or refused, the tenant and role checks, the store check / repair commands and the cost of
# opening a full store. Sourced from tests/run_tests.sh (uses PG_BIN and TEST_DIR). TCP ports 16200-16299.
if [ -n "$PG_BIN" ]; then
    DY_STEPS=20000000000
    # dy_sess <dir> <port> <sqlfile> [user password]: one server process, one psql session (-At -f); the
    # server's standard error (with its "steps:" line) is left in $TEST_DIR/dy.err
    dy_sess() {
        local dir="$1" port="$2" sqlf="$3" user="${4:-x}" pw="${5:-}"
        : > "$TEST_DIR/dy.err"
        YANTRA_STEPS=$DY_STEPS yantra-run --files "$dir" --record-events "$TEST_DIR/dy.log" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$TEST_DIR/dy.out" 2> "$TEST_DIR/dy.err" &
        local pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/dy.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
        PGPASSWORD="$pw" "$PG_BIN/psql" "host=127.0.0.1 port=${port} user=${user} dbname=kosha sslmode=disable" -At -f "$sqlf" 2>&1 | sed 's/^psql:[^ ]* //' || true
        wait "$pid" || true
    }
    dy_steps() { awk '/^steps:/{print $2}' "$TEST_DIR/dy.err"; }
    dy_cli() { YANTRA_STEPS=4000000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf "${@:2}" 2>&1; }
    dy_new() { mkdir -p "$1"; YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1; }
    dy_sum() { cat "$1"/कोषसारण* | shasum; }   # the files of the dynamic-table store only
    DY_FORM="ERROR:  statement form not supported for a dynamic table"

    # ---- A. every statement form on a small table: the answer is exact, or the statement is refused
    DY_A="$TEST_DIR/dy_a"; dy_new "$DY_A"
    cat > "$TEST_DIR/dy_a1.sql" <<'DYSQL'
CREATE TABLE emp (id INT, name TEXT, sal NUMERIC, doc JSONB, ok BOOL);
INSERT INTO emp VALUES (1, 'asha', 10.5, '{"city":"pune","age":30}', true);
INSERT INTO emp VALUES (2, 'ravi', 20.25, '{"city":"delhi","age":41}', false);
INSERT INTO emp VALUES (3, 'meera', NULL, '{"city":"pune","age":25}', true);
SELECT * FROM emp;
SELECT id, name FROM emp WHERE id = 2;
SELECT name, doc->>'city' FROM emp WHERE id <> 2;
SELECT doc->>'city' FROM emp WHERE name = 'meera';
SELECT doc->>'age', id FROM emp WHERE id >= 2 AND ok = true;
SELECT COUNT(*) FROM emp WHERE sal > 10;
SELECT COUNT(*) FROM emp;
SELECT id FROM emp WHERE sal IS NULL;
SELECT id FROM emp WHERE sal IS NOT NULL AND sal <= 10.5;
SELECT name FROM emp LIMIT 2;
SELECT ok, id FROM emp WHERE name != 'asha' AND id < 3;
DYSQL
    cat > "$TEST_DIR/dy_a1.exp" <<'DYEXP'
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
1|asha|10.5000|{"city":"pune","age":30}|t
2|ravi|20.2500|{"city":"delhi","age":41}|f
3|meera||{"city":"pune","age":25}|t
2|ravi
asha|pune
meera|pune
pune
25|3
2
3
3
1
asha
ravi
f|2
DYEXP
    dy_sess "$DY_A" 16200 "$TEST_DIR/dy_a1.sql" > "$TEST_DIR/dy_a1.out"
    cmp -s "$TEST_DIR/dy_a1.out" "$TEST_DIR/dy_a1.exp"
    # UPDATE / DELETE: tags, effect, and the rows they must not touch
    cat > "$TEST_DIR/dy_a2.sql" <<'DYSQL'
UPDATE emp SET name = 'ravi kumar', sal = 99.5 WHERE id = 2;
UPDATE emp SET sal = 1 WHERE sal IS NULL;
UPDATE emp SET name = 'nobody' WHERE id = 77;
UPDATE emp SET doc = '{"city":"goa"}', ok = false WHERE name = 'asha';
UPDATE emp SET name = NULL WHERE id = 3;
SELECT * FROM emp;
DELETE FROM emp WHERE id = 77;
DELETE FROM emp WHERE id = 1;
SELECT * FROM emp;
INSERT INTO emp VALUES (4, 'dev', -3.125, NULL, false);
UPDATE emp SET ok = true;
SELECT id, ok, sal FROM emp;
DYSQL
    cat > "$TEST_DIR/dy_a2.exp" <<'DYEXP'
UPDATE 1
UPDATE 1
UPDATE 0
UPDATE 1
UPDATE 1
1|asha|10.5000|{"city":"goa"}|f
2|ravi kumar|99.5000|{"city":"delhi","age":41}|f
3||1.0000|{"city":"pune","age":25}|t
DELETE 0
DELETE 1
2|ravi kumar|99.5000|{"city":"delhi","age":41}|f
3||1.0000|{"city":"pune","age":25}|t
INSERT 0 1
UPDATE 3
2|t|99.5000
3|t|1.0000
4|t|-3.1250
DYEXP
    dy_sess "$DY_A" 16201 "$TEST_DIR/dy_a2.sql" > "$TEST_DIR/dy_a2.out"
    cmp -s "$TEST_DIR/dy_a2.out" "$TEST_DIR/dy_a2.exp"
    # forms that are not implemented are answered with an error and change nothing (before v0.9.7 a WHERE
    # after ->> was ignored, any select list returned every column, and UPDATE / DELETE were refused whole).
    # v0.9.8 runs ORDER BY, OR, IN, GROUP BY and the aggregates (tests/groups/dyn2.sh); what is left is here.
    # v0.9.10 runs DEFAULT VALUES, RETURNING id + 1 and ILIKE (tests/groups/d10_dyn.sh): forms still refused
    # (RETURNING id IS NULL, SIMILAR TO) stand in for them.
    cat > "$TEST_DIR/dy_a3.sql" <<'DYSQL'
SELECT nosuch FROM emp;
SELECT * FROM emp WHERE nosuch = 1;
UPDATE emp SET nosuch = 1;
DELETE FROM emp WHERE nosuch = 1;
SELECT * FROM emp, emp;
SELECT * FROM emp a LEFT JOIN emp b ON a.id = b.id;
SELECT DISTINCT ON (id) id FROM emp;
SELECT id FROM emp GROUP BY id HAVING id + 1 > 1;
SELECT id FROM emp ORDER BY id NULLS FIRST;
INSERT INTO emp DEFAULT VALUES RETURNING id IS NULL;
INSERT INTO emp SELECT * FROM emp;
UPDATE emp SET sal = sal + 1 WHERE id = 2;
UPDATE emp SET sal = 5 WHERE id = 2 RETURNING id IS NULL;
DELETE FROM emp WHERE name SIMILAR TO 'r%';
DELETE FROM emp WHERE id = 2 OR;
SELECT id FROM emp WHERE doc < '{}';
SELECT id FROM emp ORDER BY doc;
SELECT name, COUNT(*) FROM emp;
SELECT COUNT(*) FROM emp ORDER BY id;
SELECT SUM(name) FROM emp;
SELECT name->>'k' FROM emp;
UPDATE emp SET id = 'abc' WHERE id = 2;
INSERT INTO emp VALUES (9, 'x', 1, NULL, true, 5);
INSERT INTO emp VALUES (9, 'x', 1, NULL, maybe);
SELECT * FROM nosuchtable WHERE id = 1;
UPDATE nosuchtable SET a = 1;
DELETE FROM nosuchtable;
SELECT * FROM emp;
DYSQL
    dy_sess "$DY_A" 16202 "$TEST_DIR/dy_a3.sql" > "$TEST_DIR/dy_a3.out"
    [ "$(grep -c "^ERROR:  column does not exist in this dynamic table$" "$TEST_DIR/dy_a3.out")" -eq 4 ]
    [ "$(grep -c "^$DY_FORM" "$TEST_DIR/dy_a3.out")" -eq 7 ]
    [ "$(grep -c "^ERROR:  WHERE form not supported for a dynamic table" "$TEST_DIR/dy_a3.out")" -eq 3 ]
    [ "$(grep -c "^ERROR:  only = and <> are supported for a JSONB column$" "$TEST_DIR/dy_a3.out")" -eq 2 ]
    [ "$(grep -c "^ERROR:  column must appear in the GROUP BY clause or be used in an aggregate function$" "$TEST_DIR/dy_a3.out")" -eq 2 ]
    [ "$(grep -c "^ERROR:  SUM and AVG need an INT or NUMERIC column" "$TEST_DIR/dy_a3.out")" -eq 1 ]
    [ "$(grep -c "^ERROR:  ->> needs a JSONB column$" "$TEST_DIR/dy_a3.out")" -eq 1 ]
    [ "$(grep -c "^ERROR:  invalid value for the column type" "$TEST_DIR/dy_a3.out")" -eq 3 ]
    [ "$(grep -c "^ERROR:  INSERT needs exactly one value per column" "$TEST_DIR/dy_a3.out")" -eq 1 ]
    [ "$(grep -c "^ERROR:  relation does not exist$" "$TEST_DIR/dy_a3.out")" -eq 3 ]
    [ "$(grep -c "^ERROR" "$TEST_DIR/dy_a3.out")" -eq 27 ]
    # the last statement, after 27 refusals and a restart: the three rows exactly as section A left them
    printf '2|ravi kumar|99.5000|{"city":"delhi","age":41}|t\n3||1.0000|{"city":"pune","age":25}|t\n4|dev|-3.1250||t\n' > "$TEST_DIR/dy_a3.exp"
    grep -v "^ERROR" "$TEST_DIR/dy_a3.out" | cmp -s - "$TEST_DIR/dy_a3.exp"
    # the SQLSTATE of each kind of refusal
    dy_code() {  # dy_code <port> <statement>: the SQLSTATE psql reports for it
        printf '\\set VERBOSITY verbose\n%s\n' "$2" > "$TEST_DIR/dy_code.sql"
        dy_sess "$DY_A" "$1" "$TEST_DIR/dy_code.sql" | sed -n 's/^ERROR:  \([0-9A-Z]*\):.*/\1/p'
    }
    [ "$(dy_code 16203 "SELECT * FROM emp a LEFT JOIN emp b ON a.id = b.id;")" = "0A000" ]
    [ "$(dy_code 16203 "UPDATE emp SET nosuch = 1;")" = "42703" ]
    [ "$(dy_code 16203 "DELETE FROM nosuchtable;")" = "42P01" ]
    [ "$(dy_code 16203 "DELETE FROM emp WHERE name SIMILAR TO 'r%';")" = "0A000" ]
    echo "✓ Test 39a: dynamic tables - SELECT list / WHERE / ->> / COUNT / LIMIT applied, UPDATE and DELETE with tags, 27 unsupported or invalid statements refused (0A000 / 42703 / 42P01) and nothing changed by them!"

    # ---- B. roles and departments, transactions, the extended protocol; on a store grown past 512 rows
    DY_B="$TEST_DIR/dy_b"; dy_new "$DY_B"
    YANTRA_STEPS=100000000 YANTRA_FILES="$DY_B" sassembly-run build/kosha_t1.elf auth-init root 'Dyn-Root-1' 64 2>&1 | grep -q "अधिकारप्रारम्भः | 1"
    awk 'BEGIN {
        q = "\047"
        print "CREATE ROLE dan WRITER DEPT 1 PASSWORD " q "dan-pass-1" q ";"
        print "CREATE ROLE eve WRITER DEPT 2 PASSWORD " q "eve-pass-2" q ";"
        print "CREATE ROLE rob READER DEPT 2 PASSWORD " q "rob-pass-2" q ";"
        print "CREATE TABLE led (id INT, note TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 900; i++) printf "INSERT INTO led VALUES (%d, %sNOTE-%d padding padding padding%s);\n", i, q, i, q
        print "COMMIT;"
        print "ALTER TABLE led DEPT 2;"
    }' > "$TEST_DIR/dy_b0.sql"
    dy_sess "$DY_B" 16210 "$TEST_DIR/dy_b0.sql" root 'Dyn-Root-1' > "$TEST_DIR/dy_b0.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/dy_b0.out")" -eq 900 ]
    if grep -q "ERROR" "$TEST_DIR/dy_b0.out"; then false; fi
    cat > "$TEST_DIR/dy_b1.sql" <<'DYSQL'
UPDATE led SET note = 'x' WHERE id = 5;
DELETE FROM led WHERE id = 6;
INSERT INTO led VALUES (1000, 'x');
SELECT * FROM led WHERE id = 5;
SELECT COUNT(*) FROM led;
DYSQL
    # another department: nothing is readable or writable, and nothing is revealed
    dy_sess "$DY_B" 16211 "$TEST_DIR/dy_b1.sql" dan 'dan-pass-1' > "$TEST_DIR/dy_b1.out"
    [ "$(grep -c "^ERROR:  access denied$" "$TEST_DIR/dy_b1.out")" -eq 5 ]
    [ "$(wc -l < "$TEST_DIR/dy_b1.out" | tr -d ' ')" -eq 5 ]
    # a reader of the right department: reads, but no INSERT, UPDATE or DELETE
    dy_sess "$DY_B" 16212 "$TEST_DIR/dy_b1.sql" rob 'rob-pass-2' > "$TEST_DIR/dy_b1.out"
    printf 'ERROR:  access denied\nERROR:  access denied\nERROR:  access denied\n5|NOTE-5 padding padding padding\n900\n' > "$TEST_DIR/dy_b1.exp"
    cmp -s "$TEST_DIR/dy_b1.out" "$TEST_DIR/dy_b1.exp"
    # a writer of the right department; rows past 512, a longer and a shorter value, ROLLBACK and COMMIT
    cat > "$TEST_DIR/dy_b2.sql" <<'DYSQL'
UPDATE led SET note = 'x' WHERE id = 5;
DELETE FROM led WHERE id = 6;
INSERT INTO led VALUES (1000, 'x');
BEGIN;
UPDATE led SET note = 'in a transaction' WHERE id = 700;
DELETE FROM led WHERE id > 800 AND id <= 900;
SELECT COUNT(*) FROM led;
ROLLBACK;
SELECT COUNT(*) FROM led;
SELECT * FROM led WHERE id = 700;
BEGIN;
UPDATE led SET note = 'a value that is longer than the one it replaces, to be stored at the end' WHERE id = 850;
UPDATE led SET note = 'short' WHERE id = 20;
DELETE FROM led WHERE id >= 600 AND id < 610;
COMMIT;
SELECT * FROM led WHERE id = $1 \bind 701 \g
SELECT note FROM led WHERE id = 5 \bind \g
UPDATE led SET note = 'bound' WHERE id = $1 \bind 702 \g
DELETE FROM led WHERE id = $1 \bind 703 \g
SELECT id FROM led WHERE id > 700 AND id < 705;
DYSQL
    cat > "$TEST_DIR/dy_b2.exp" <<'DYEXP'
UPDATE 1
DELETE 1
INSERT 0 1
BEGIN
UPDATE 1
DELETE 100
800
ROLLBACK
900
700|NOTE-700 padding padding padding
BEGIN
UPDATE 1
UPDATE 1
DELETE 10
COMMIT
701|NOTE-701 padding padding padding
x
UPDATE 1
DELETE 1
701
702
704
DYEXP
    dy_sess "$DY_B" 16213 "$TEST_DIR/dy_b2.sql" eve 'eve-pass-2' > "$TEST_DIR/dy_b2.out"
    cmp -s "$TEST_DIR/dy_b2.out" "$TEST_DIR/dy_b2.exp"
    # after a restart
    cat > "$TEST_DIR/dy_b3.sql" <<'DYSQL'
SELECT COUNT(*) FROM led;
SELECT * FROM led WHERE id = 5;
SELECT * FROM led WHERE id = 6;
SELECT * FROM led WHERE id = 20;
SELECT COUNT(*) FROM led WHERE id >= 600 AND id < 610;
SELECT * FROM led WHERE id = 702;
SELECT * FROM led WHERE id = 850;
SELECT * FROM led WHERE id = 900;
SELECT * FROM led WHERE id = 1000;
SELECT * FROM pg_tables;
DYSQL
    cat > "$TEST_DIR/dy_b3.exp" <<'DYEXP'
889
5|x
20|short
0
702|bound
850|a value that is longer than the one it replaces, to be stored at the end
900|NOTE-900 padding padding padding
1000|x
led|2|889
DYEXP
    dy_sess "$DY_B" 16214 "$TEST_DIR/dy_b3.sql" eve 'eve-pass-2' > "$TEST_DIR/dy_b3.out"
    cmp -s "$TEST_DIR/dy_b3.out" "$TEST_DIR/dy_b3.exp"
    dy_cli "$DY_B" tables-check | grep -q "^result: OK$"
    echo "✓ Test 39b: UPDATE / DELETE on a grown dynamic table - other department and reader refused, writer allowed, ROLLBACK undoes, COMMIT and restart keep, extended protocol (Describe + bound parameter) answers!"

    # ---- C. tables-check / tables-repair on a store with a damaged row file and a damaged value file
    DY_C="$TEST_DIR/dy_c"; cp -R "$DY_B" "$DY_C"
    dy_cli "$DY_C" tables-oops | grep -q "^usage: tables-check | tables-repair$"
    printf '\377' | dd of="$DY_C/कोषसारणीखण्डः२" bs=1 seek=40 conv=notrunc 2>/dev/null
    printf '\377' | dd of="$DY_C/कोषसारणीदत्तम्५" bs=1 seek=100 conv=notrunc 2>/dev/null
    DY_C_SUM="$(dy_sum "$DY_C")"
    dy_cli "$DY_C" tables-check > "$TEST_DIR/dy_c1.out"
    grep -q "row file कोषसारणीखण्डः२ (rows 640..703): damaged" "$TEST_DIR/dy_c1.out"
    grep -q "value file कोषसारणीदत्तम्५ (value octets 20480..24575): damaged" "$TEST_DIR/dy_c1.out"
    grep -q "1 row files and 1 value files unusable" "$TEST_DIR/dy_c1.out"
    grep -q "^result: DAMAGED" "$TEST_DIR/dy_c1.out"
    grep -q "nothing was written" "$TEST_DIR/dy_c1.out"
    [ "$(dy_sum "$DY_C")" = "$DY_C_SUM" ]
    # the server refuses to answer from, or write to, the damaged store
    printf "SELECT COUNT(*) FROM led;\nSELECT * FROM led WHERE id = 3;\nINSERT INTO led VALUES (5000, 'x');\nUPDATE led SET note = 'y' WHERE id = 3;\nDELETE FROM led WHERE id = 3;\n" > "$TEST_DIR/dy_c2.sql"
    dy_sess "$DY_C" 16220 "$TEST_DIR/dy_c2.sql" eve 'eve-pass-2' > "$TEST_DIR/dy_c2.out"
    [ "$(grep -c "^ERROR:  dynamic table store damaged" "$TEST_DIR/dy_c2.out")" -eq 5 ]
    [ "$(wc -l < "$TEST_DIR/dy_c2.out" | tr -d ' ')" -eq 5 ]
    [ "$(dy_sum "$DY_C")" = "$DY_C_SUM" ]
    dy_cli "$DY_C" tables-repair > "$TEST_DIR/dy_c3.out"
    grep -q "64 rows in unusable row files dropped" "$TEST_DIR/dy_c3.out"
    grep -q "^result: REPAIRED, " "$TEST_DIR/dy_c3.out"
    DY_C_LEFT="$(sed -n 's/^result: REPAIRED, \([0-9]*\) rows remain$/\1/p' "$TEST_DIR/dy_c3.out")"
    DY_C_NULL="$(sed -n 's/.* \([0-9]*\) values set to NULL$/\1/p' "$TEST_DIR/dy_c3.out")"
    [ "$DY_C_LEFT" -gt 800 ]
    [ "$DY_C_LEFT" -lt 889 ]
    [ "$DY_C_NULL" -gt 0 ]
    dy_cli "$DY_C" tables-check | grep -q "^result: OK$"
    cat > "$TEST_DIR/dy_c4.sql" <<'DYSQL'
SELECT COUNT(*) FROM led;
SELECT COUNT(*) FROM led WHERE note IS NULL;
SELECT COUNT(*) FROM led WHERE id > 640 AND id < 700;
SELECT * FROM led WHERE id = 3;
SELECT * FROM led WHERE id = 850;
INSERT INTO led VALUES (5000, 'after repair');
UPDATE led SET note = 'y' WHERE id = 3;
SELECT * FROM led WHERE id = 3;
SELECT * FROM led WHERE id = 5000;
DYSQL
    dy_sess "$DY_C" 16221 "$TEST_DIR/dy_c4.sql" eve 'eve-pass-2' > "$TEST_DIR/dy_c4.out"
    printf '%s\n%s\n0\n3|NOTE-3 padding padding padding\n850|a value that is longer than the one it replaces, to be stored at the end\nINSERT 0 1\nUPDATE 1\n3|y\n5000|after repair\n' "$DY_C_LEFT" "$DY_C_NULL" > "$TEST_DIR/dy_c4.exp"
    cmp -s "$TEST_DIR/dy_c4.out" "$TEST_DIR/dy_c4.exp"
    # a store with nothing wrong is left alone by tables-repair
    DY_C_SUM="$(dy_sum "$DY_B")"
    dy_cli "$DY_B" tables-repair | grep -q "^result: OK"
    [ "$(dy_sum "$DY_B")" = "$DY_C_SUM" ]
    echo "✓ Test 39c: tables-check names the damaged files and writes nothing, the server answers XX001 for reads and writes, tables-repair keeps $DY_C_LEFT rows ($DY_C_NULL values NULL) and the store is writable again!"

    # ---- D. the same statements under a master key
    DY_D="$TEST_DIR/dy_d"; dy_new "$DY_D"
    dy_cli "$DY_D" tde-init "$(head -c 32 /dev/urandom | xxd -p -c 64)" | grep -q "मुख्यकुञ्जीनिर्माणम् | 1"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE sealed (id INT, note TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 900; i++) printf "INSERT INTO sealed VALUES (%d, %sWOMBAT-SEG-%d padding padding padding%s);\n", i, q, i, q
        print "COMMIT;"
        print "UPDATE sealed SET note = " q "QUOKKA-IN-PLACE" q " WHERE id = 10;"
        print "UPDATE sealed SET note = " q "QUOKKA-APPENDED, a value that is longer than the one it replaces" q " WHERE id = 880;"
        print "DELETE FROM sealed WHERE id > 100 AND id <= 300;"
    }' > "$TEST_DIR/dy_d1.sql"
    dy_sess "$DY_D" 16230 "$TEST_DIR/dy_d1.sql" > "$TEST_DIR/dy_d1.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/dy_d1.out")" -eq 900 ]
    [ "$(grep -c "^UPDATE 1$" "$TEST_DIR/dy_d1.out")" -eq 2 ]
    grep -q "^DELETE 200$" "$TEST_DIR/dy_d1.out"
    printf 'SELECT COUNT(*) FROM sealed;\nSELECT * FROM sealed WHERE id = 10;\nSELECT * FROM sealed WHERE id = 880;\nSELECT * FROM sealed WHERE id = 200;\nSELECT * FROM sealed WHERE id = 301;\n' > "$TEST_DIR/dy_d2.sql"
    dy_sess "$DY_D" 16231 "$TEST_DIR/dy_d2.sql" > "$TEST_DIR/dy_d2.out"
    printf '700\n10|QUOKKA-IN-PLACE\n880|QUOKKA-APPENDED, a value that is longer than the one it replaces\n301|WOMBAT-SEG-301 padding padding padding\n' > "$TEST_DIR/dy_d2.exp"
    cmp -s "$TEST_DIR/dy_d2.out" "$TEST_DIR/dy_d2.exp"
    for DY_D_FILE in "$DY_D"/कोषसारण*; do
        [ "$(xxd -p -l 8 "$DY_D_FILE")" = "4b4f534841544445" ]
    done
    if grep -a -r -q "WOMBAT-SEG\|QUOKKA" "$DY_D"; then false; fi
    dy_cli "$DY_D" tables-check | grep -q "^result: OK$"
    echo "✓ Test 39d: UPDATE (in place and appended) and DELETE on a grown store under a master key - files stay encrypted, values read back after restart, tables-check reads the encrypted store!"

    # ---- E. a full store (32,768 rows): cost of opening it, and room given back by DELETE
    DY_E="$TEST_DIR/dy_e"; dy_new "$DY_E"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE big (id INT, v INT, name TEXT);"
        print "CREATE TABLE other (k BIGINT, ok BOOLEAN, amt NUMERIC(12,4), note TEXT, ts TIMESTAMP, u UUID, j JSONB, b BYTEA);"
        print "BEGIN;"
        for (i = 1; i <= 32768; i++) {
            if (i % 4 == 0) {
                printf "INSERT INTO other VALUES (%d, %s, %d.25, %snote %d%s, %s2026-12-09 10:00:00%s, %s00000000-0000-4000-8000-%012d%s, %s{\"n\": %d, \"tag\": \"t%d\"}%s, %s\\x%08x%s);\n", i, (i % 8 == 0 ? "true" : "false"), i, q, i, q, q, q, q, i, q, q, i, i, q, q, i, q
            } else {
                printf "INSERT INTO big VALUES (%d, %d, %sname%d%s);\n", i, i * 3, q, i, q
            }
        }
        print "COMMIT;"
    }' > "$TEST_DIR/dy_e0.sql"
    dy_sess "$DY_E" 16240 "$TEST_DIR/dy_e0.sql" > "$TEST_DIR/dy_e0.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/dy_e0.out")" -eq 32768 ]
    printf 'SELECT * FROM big WHERE id = 513;\n' > "$TEST_DIR/dy_e1.sql"
    dy_sess "$DY_E" 16241 "$TEST_DIR/dy_e1.sql" > "$TEST_DIR/dy_e1.out"
    [ "$(cat "$TEST_DIR/dy_e1.out")" = "513|1539|name513" ]
    DY_E_STEPS=$(dy_steps)
    # this session on this store: 325,407,547 instructions with v0.9.6, 134,553,700 with v0.9.7, about 73.4M
    # with v0.9.8 (row files in the compact format)
    [ "$DY_E_STEPS" -lt 95000000 ]
    cat > "$TEST_DIR/dy_e2.sql" <<'DYSQL'
INSERT INTO big VALUES (99999, 1, 'no room yet');
SELECT j->>'tag', note FROM other WHERE k = 32000;
UPDATE other SET note = 'a note that is longer than the one it replaces' WHERE k = 32000;
UPDATE big SET name = 'renamed' WHERE id = 30001;
DELETE FROM big WHERE id < 1000;
SELECT COUNT(*) FROM big;
INSERT INTO big VALUES (99999, 1, 'now it fits');
SELECT * FROM big WHERE id = 99999;
DYSQL
    cat > "$TEST_DIR/dy_e2.exp" <<'DYEXP'
ERROR:  dynamic table row store full
t32000|note 32000
UPDATE 1
UPDATE 1
DELETE 750
23826
INSERT 0 1
99999|1|now it fits
DYEXP
    dy_sess "$DY_E" 16242 "$TEST_DIR/dy_e2.sql" > "$TEST_DIR/dy_e2.out"
    cmp -s "$TEST_DIR/dy_e2.out" "$TEST_DIR/dy_e2.exp"
    cat > "$TEST_DIR/dy_e3.sql" <<'DYSQL'
SELECT COUNT(*) FROM big;
SELECT COUNT(*) FROM other;
SELECT * FROM other WHERE k = 32000;
SELECT * FROM big WHERE id = 30001;
SELECT * FROM big WHERE id = 99999;
SELECT * FROM big WHERE id = 999;
SELECT * FROM big WHERE id = 1001;
SELECT * FROM big WHERE id = 32767;
DYSQL
    cat > "$TEST_DIR/dy_e3.exp" <<'DYEXP'
23827
8192
32000|t|32000.2500|a note that is longer than the one it replaces|2026-12-09 10:00:00|00000000-0000-4000-8000-000000032000|{"n": 32000, "tag": "t32000"}|\x00007d00
30001|90003|renamed
99999|1|now it fits
1001|3003|name1001
32767|98301|name32767
DYEXP
    dy_sess "$DY_E" 16243 "$TEST_DIR/dy_e3.sql" > "$TEST_DIR/dy_e3.out"
    cmp -s "$TEST_DIR/dy_e3.out" "$TEST_DIR/dy_e3.exp"
    dy_cli "$DY_E" tables-check | grep -q "^result: OK$"
    dy_cli "$DY_E" type-test | grep -q "सारणीपरीक्षा | 1 | 2 | 32019"
    echo "✓ Test 39e: full 32,768-row dynamic-table store - point-lookup session $DY_E_STEPS insns < 95M (134.6M in v0.9.7, 325M in v0.9.6), UPDATE / DELETE, the rows DELETE freed are reused by the next INSERT, restart and tables-check verified!"
fi
