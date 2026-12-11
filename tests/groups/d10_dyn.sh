# Test group "d10_dyn": what v0.9.10 added to dynamic (CREATE TABLE) tables - simple expressions in the select list,
# WHERE and RETURNING (+ - * /, col op col, ||, COALESCE, LOWER, UPPER, LENGTH, ->>), ILIKE, DISTINCT with GROUP BY
# or aggregates, JSONB compared by value in =, UNIQUE / PRIMARY KEY, GROUP BY and joins, INSERT DEFAULT VALUES, and
# the SQLSTATEs 42803 / 42701 / 22P05 / 22012 / 42883 / 42804. Every answer is compared whole with the error lines
# reduced to their SQLSTATE; each expected output was checked against PostgreSQL 17 (the lines that differ from it
# are named next to each scenario). Two instruction-count bounds: 2,000 plain INSERTs and a full scan with WHERE.
# Sourced from tests/run_tests.sh (uses PG_BIN and TEST_DIR). TCP ports 19410-19419.
if [ -n "$PG_BIN" ]; then
    # d10_sess <dir> <port> <sqlfile>: one server process, one psql session (-At -f), errors reduced to the SQLSTATE
    d10_sess() {
        local d10_dir="$1" d10_port="$2" d10_sqlf="$3" d10_pid
        : > "$TEST_DIR/d10.err"
        YANTRA_STEPS=20000000000 yantra-run --files "$d10_dir" --record-events "$TEST_DIR/d10.log" --listen "127.0.0.1:${d10_port}" build/kosha_pg.elf > "$TEST_DIR/d10.srv" 2> "$TEST_DIR/d10.err" &
        d10_pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/d10.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
        { echo '\set VERBOSITY verbose'; cat "$d10_sqlf"; } > "$d10_sqlf.v"
        "$PG_BIN/psql" "host=127.0.0.1 port=${d10_port} user=x dbname=kosha sslmode=disable" -At -f "$d10_sqlf.v" 2>&1 \
            | sed -E 's/^psql:[^ ]* //; s/^(ERROR: +[0-9A-Z]{5}):.*/\1/; /^(LOCATION|LINE |DETAIL|HINT|QUERY|CONTEXT)/d; /^ *\^/d' || true
        wait "$d10_pid" || true
    }
    d10_new() { mkdir -p "$1"; YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1; }
    d10_steps() { awk '/^steps:/{print $2}' "$TEST_DIR/d10.srv" "$TEST_DIR/d10.err" | tail -1; }

    # ---- a. expressions in the select list, WHERE and RETURNING: + - * / (NUMERIC and INT), unary minus, parentheses, col op col, ||, COALESCE, LOWER / UPPER / LENGTH, ->> in WHERE and in expressions, ILIKE / NOT ILIKE, expression items with GROUP BY; 22012, 42883, 42804, 42703 and 42803 for the refused forms
    # expected output differs from PostgreSQL only in NUMERIC results, printed with four decimals (110.5000 for 110.5)
    D10_A="$TEST_DIR/d10_a"; d10_new "$D10_A"
    cat > "$TEST_DIR/d10_a.sql" <<'D10SQL'
CREATE TABLE emp (id INT PRIMARY KEY, name TEXT NOT NULL, dept TEXT, pay NUMERIC, bonus NUMERIC, tags JSONB);
INSERT INTO emp VALUES (1, 'Asha', 'eng', 100.5, 10, '{"lvl": 2, "home": "Pune"}'), (2, 'bala', 'eng', 90, NULL, '{"lvl": 2.0}'), (3, 'Chitra', 'ops', 75.25, 5, '{"lvl": 1, "home": "Goa"}'), (4, 'devi', NULL, 60, NULL, NULL), (5, 'Esha', 'ops', 75.25, 0, '{"lvl":3}');
SELECT id, pay + bonus, pay * 2, pay - id, id * 3 - 1, -id FROM emp ORDER BY id;
SELECT id, pay / 4, id / 2, (id + 1) * 2, 10 - 2 - 3 FROM emp ORDER BY id;
SELECT name || '@' || COALESCE(dept, 'none'), LOWER(name), UPPER(name), LENGTH(name) FROM emp ORDER BY id;
SELECT COALESCE(bonus, 0) + pay AS total, COALESCE(bonus, id) FROM emp ORDER BY id;
SELECT id || '-' || name AS label FROM emp WHERE id < 3 ORDER BY id;
SELECT id FROM emp WHERE pay + COALESCE(bonus, 0) > 80 ORDER BY id;
SELECT id FROM emp WHERE pay > bonus * 10 ORDER BY id;
SELECT id FROM emp WHERE LOWER(name) = 'asha' OR UPPER(dept) = 'OPS' ORDER BY id;
SELECT id FROM emp WHERE (id + 1) * 2 > 7 AND dept IS NOT NULL ORDER BY id;
SELECT id FROM emp WHERE tags->>'home' = 'Goa';
SELECT id, tags->>'home' || '!' FROM emp WHERE tags->>'lvl' = '2' ORDER BY id;
SELECT id FROM emp WHERE LENGTH(name) = 4 ORDER BY id;
SELECT id FROM emp WHERE name ILIKE 'a%' OR name ILIKE '_SHA' ORDER BY id;
SELECT id FROM emp WHERE name NOT ILIKE '%A' ORDER BY id;
SELECT dept, COUNT(*), dept || ':' FROM emp GROUP BY dept ORDER BY dept;
SELECT name || 'x', COUNT(*) FROM emp GROUP BY dept;
SELECT id / 0 FROM emp;
SELECT pay / (bonus - bonus) FROM emp WHERE id = 1;
SELECT name + 1 FROM emp;
SELECT id FROM emp WHERE name = id;
SELECT COALESCE(name, id) FROM emp;
SELECT LOWER(id) FROM emp;
SELECT nosuch + 1 FROM emp;
SELECT id FROM emp WHERE tags->>'lvl' > 1;
UPDATE emp SET bonus = 1 WHERE pay * 2 > 180 RETURNING id, pay + bonus AS total;
DELETE FROM emp WHERE id * 10 = 40 RETURNING name || '!';
SELECT COUNT(*) FROM emp WHERE COALESCE(dept, 'x') <> 'x';
D10SQL
    cat > "$TEST_DIR/d10_a.exp" <<'D10EXP'
CREATE TABLE
INSERT 0 5
1|110.5000|201.0000|99.5000|2|-1
2||180.0000|88.0000|5|-2
3|80.2500|150.5000|72.2500|8|-3
4||120.0000|56.0000|11|-4
5|75.2500|150.5000|70.2500|14|-5
1|25.1250|0|4|5
2|22.5000|1|6|5
3|18.8125|1|8|5
4|15.0000|2|10|5
5|18.8125|2|12|5
Asha@eng|asha|ASHA|4
bala@eng|bala|BALA|4
Chitra@ops|chitra|CHITRA|6
devi@none|devi|DEVI|4
Esha@ops|esha|ESHA|4
110.5000|10.0000
90.0000|2.0000
80.2500|5.0000
60.0000|4.0000
75.2500|0.0000
1-Asha
2-bala
1
2
3
1
3
5
1
3
5
3
5
3
1|Pune!
1
2
4
5
1
5
4
eng|2|eng:
ops|2|ops:
|1|
ERROR:  42803
ERROR:  22012
ERROR:  22012
ERROR:  42883
ERROR:  42883
ERROR:  42804
ERROR:  42883
ERROR:  42703
ERROR:  42883
1|101.5000
UPDATE 1
devi!
DELETE 1
4
D10EXP
    d10_sess "$D10_A" 19410 "$TEST_DIR/d10_a.sql" > "$TEST_DIR/d10_a.out"
    cmp -s "$TEST_DIR/d10_a.out" "$TEST_DIR/d10_a.exp"
    echo "✓ Test 65a: dynamic tables - expressions in the select list, WHERE and RETURNING: + - * / (NUMERIC and INT), unary minus, parentheses, col op col, ||, COALESCE, LOWER / UPPER / LENGTH, ->> in WHERE and in expressions, ILIKE / NOT ILIKE, expression items with GROUP BY; 22012, 42883, 42804, 42703 and 42803 for the refused forms!"

    # ---- b. JSONB compared by value (1.0 = 1, 2e0 = 2, -0.0e5 = 0): UNIQUE / PRIMARY KEY on a JSONB column (23505 for equal values, lookups by key, UPDATE of the key), GROUP BY a JSONB column, a join on JSONB = JSONB
    # expected output the same as PostgreSQL
    D10_B="$TEST_DIR/d10_b"; d10_new "$D10_B"
    cat > "$TEST_DIR/d10_b.sql" <<'D10SQL'
CREATE TABLE doc (k JSONB PRIMARY KEY, v INT);
INSERT INTO doc VALUES ('{"n": 1, "a": [1, 2.50]}', 1), ('{"n": 2}', 2), ('3', 3), ('"x"', 4);
INSERT INTO doc VALUES ('{"a": [1.0, 2.5], "n": 1.00}', 9);
INSERT INTO doc VALUES ('3.000', 9);
INSERT INTO doc VALUES ('{"n": 2e0}', 9), ('{"n": 7}', 7);
SELECT v FROM doc WHERE k = '{"n": 2.0}';
SELECT v FROM doc WHERE k = '{"a": [1, 2.5], "n": 1}';
SELECT v FROM doc WHERE k = '3.0';
SELECT v FROM doc WHERE k = '3.0';
SELECT v FROM doc WHERE k = '3.0';
SELECT v FROM doc WHERE k = '3.0';
SELECT v FROM doc WHERE k = '-0.0e5';
SELECT v FROM doc WHERE k <> '3' ORDER BY v;
UPDATE doc SET k = '{"n":1, "a":[1,2.5]}' WHERE v = 2;
UPDATE doc SET k = '{"n": 9.0}' WHERE v = 2;
SELECT v FROM doc WHERE k = '{"n": 9}';
CREATE TABLE ev (id INT, j JSONB);
INSERT INTO ev VALUES (1, '{"t": 1}'), (2, '{"t": 1.0}'), (3, '{"t": 1.50}'), (4, '{"t": 1.5}'), (5, NULL), (6, '{ "t" : 1 }');
SELECT COUNT(*) FROM ev GROUP BY j ORDER BY 1;
SELECT e.id, d.v FROM ev e JOIN doc d ON e.j = d.k ORDER BY e.id;
SELECT DISTINCT j->>'t' FROM ev WHERE id = 1 OR id = 6;
D10SQL
    cat > "$TEST_DIR/d10_b.exp" <<'D10EXP'
CREATE TABLE
INSERT 0 4
ERROR:  23505
ERROR:  23505
ERROR:  23505
2
1
3
3
3
3
1
2
4
ERROR:  23505
UPDATE 1
2
CREATE TABLE
INSERT 0 6
1
2
3
1
D10EXP
    d10_sess "$D10_B" 19411 "$TEST_DIR/d10_b.sql" > "$TEST_DIR/d10_b.out"
    cmp -s "$TEST_DIR/d10_b.out" "$TEST_DIR/d10_b.exp"
    echo "✓ Test 65b: dynamic tables - JSONB compared by value (1.0 = 1, 2e0 = 2, -0.0e5 = 0): UNIQUE / PRIMARY KEY on a JSONB column (23505 for equal values, lookups by key, UPDATE of the key), GROUP BY a JSONB column, a join on JSONB = JSONB!"

    # ---- c. DISTINCT with GROUP BY, aggregates, HAVING, LIMIT / OFFSET and expressions; 42803 for GROUP BY / RETURNING an aggregate, 42701 for a column named twice in INSERT, 22P05 for \u0000 in JSONB; INSERT DEFAULT VALUES (23502 for a NOT NULL column)
    # expected output the same as PostgreSQL
    D10_C="$TEST_DIR/d10_c"; d10_new "$D10_C"
    cat > "$TEST_DIR/d10_c.sql" <<'D10SQL'
CREATE TABLE s (id INT PRIMARY KEY, g TEXT, h TEXT NOT NULL, n INT);
INSERT INTO s VALUES (1, 'a', 'x', 1), (2, 'a', 'y', 2), (3, 'b', 'x', 1), (4, 'b', 'y', 2), (5, 'c', 'x', 5), (6, NULL, 'z', NULL);
SELECT DISTINCT COUNT(*) FROM s GROUP BY g ORDER BY COUNT(*);
SELECT DISTINCT g, COUNT(*) FROM s GROUP BY g ORDER BY g;
SELECT DISTINCT COUNT(*) FROM s;
SELECT DISTINCT MAX(n) FROM s GROUP BY h ORDER BY MAX(n) DESC;
SELECT DISTINCT COUNT(*) FROM s GROUP BY g HAVING COUNT(*) > 1 LIMIT 5;
SELECT DISTINCT COUNT(*) FROM s GROUP BY g ORDER BY g;
SELECT DISTINCT COUNT(*) FROM s GROUP BY g ORDER BY SUM(n);
SELECT DISTINCT g FROM s ORDER BY g;
SELECT COUNT(*) FROM s GROUP BY COUNT(*);
SELECT COUNT(*) FROM s GROUP BY 1;
SELECT g, COUNT(*) FROM s GROUP BY g, SUM(n);
UPDATE s SET n = 9 WHERE id = 1 RETURNING COUNT(*);
DELETE FROM s WHERE id = 99 RETURNING SUM(n);
INSERT INTO s (id, h, id) VALUES (7, 'q', 8);
INSERT INTO s (id, h, h) VALUES (7, 'q', 'r');
CREATE TABLE j (d JSONB);
INSERT INTO j VALUES ('{"a": "\u0000"}');
INSERT INTO j VALUES ('"\u0000"');
INSERT INTO j VALUES ('"\u0001"');
INSERT INTO s DEFAULT VALUES;
CREATE TABLE dv (a INT, b TEXT, c JSONB);
INSERT INTO dv DEFAULT VALUES;
INSERT INTO dv DEFAULT VALUES RETURNING a, b;
INSERT INTO dv DEFAULT VALUES RETURNING *;
SELECT COUNT(*), COUNT(a) FROM dv;
SELECT DISTINCT UPPER(h) FROM s WHERE n = 1;
SELECT DISTINCT n * 0 FROM s WHERE n IS NOT NULL;
SELECT DISTINCT g, h FROM s WHERE g IS NOT NULL ORDER BY h, g LIMIT 2 OFFSET 1;
D10SQL
    cat > "$TEST_DIR/d10_c.exp" <<'D10EXP'
CREATE TABLE
INSERT 0 6
1
2
a|2
b|2
c|1
|1
6

5
2
2
ERROR:  42P10
ERROR:  42P10
a
b
c

ERROR:  42803
ERROR:  42803
ERROR:  42803
ERROR:  42803
ERROR:  42803
ERROR:  42701
ERROR:  42701
CREATE TABLE
ERROR:  22P05
ERROR:  22P05
INSERT 0 1
ERROR:  23502
CREATE TABLE
INSERT 0 1
|
INSERT 0 1
||
INSERT 0 1
3|0
X
0
b|x
c|x
D10EXP
    d10_sess "$D10_C" 19412 "$TEST_DIR/d10_c.sql" > "$TEST_DIR/d10_c.out"
    cmp -s "$TEST_DIR/d10_c.out" "$TEST_DIR/d10_c.exp"
    echo "✓ Test 65c: dynamic tables - DISTINCT with GROUP BY, aggregates, HAVING, LIMIT / OFFSET and expressions; 42803 for GROUP BY / RETURNING an aggregate, 42701 for a column named twice in INSERT, 22P05 for \u0000 in JSONB; INSERT DEFAULT VALUES (23502 for a NOT NULL column)!"

    # ---- d. the extended protocol: bound parameters in expressions, ->> and ILIKE; Describe of expression items; 22012 and 23502 from Bind/Execute
    # expected output differs from PostgreSQL in Describe: INT is int8 (as for every INT column) and LENGTH(...) is named ?column?
    D10_D="$TEST_DIR/d10_d"; d10_new "$D10_D"
    cat > "$TEST_DIR/d10_d.sql" <<'D10SQL'
CREATE TABLE p (id INT PRIMARY KEY, name TEXT, amt NUMERIC, j JSONB);
INSERT INTO p VALUES (1, 'one', 1.5, '{"k": 1}'), (2, 'Two', 2, '{"k": 2.0}'), (3, NULL, NULL, '{"k": "z"}');
SELECT id + $1, name || $2 FROM p WHERE id * $3 > 2 ORDER BY id \bind 10 '!' 2 \g
SELECT id FROM p WHERE j = $1 \bind '{"k": 2}' \g
SELECT id FROM p WHERE j->>'k' = $1 \bind 'z' \g
SELECT id FROM p WHERE name ILIKE $1 \bind 't%' \g
SELECT id * 2 AS dbl, COALESCE(name, 'none') AS nm, LENGTH(name) FROM p ORDER BY id \gdesc
SELECT id * 2 AS dbl, COALESCE(name, 'none') AS nm, LENGTH(name) FROM p ORDER BY id \bind \g
SELECT amt / $1 FROM p WHERE id = 1 \bind 0 \g
INSERT INTO p DEFAULT VALUES \bind \g
D10SQL
    cat > "$TEST_DIR/d10_d.exp" <<'D10EXP'
CREATE TABLE
INSERT 0 3
12|Two!
13|
2
3
2
dbl|bigint
nm|text
?column?|bigint
2|one|3
4|Two|3
6|none|
ERROR:  22012
ERROR:  23502
D10EXP
    d10_sess "$D10_D" 19413 "$TEST_DIR/d10_d.sql" > "$TEST_DIR/d10_d.out"
    cmp -s "$TEST_DIR/d10_d.out" "$TEST_DIR/d10_d.exp"
    echo "✓ Test 65d: dynamic tables - the extended protocol: bound parameters in expressions, ->> and ILIKE; Describe of expression items; 22012 and 23502 from Bind/Execute!"

    # ---- e. instruction counts: 2,000 INSERTs into a table without keys in one transaction (v0.9.8 73.19M,
    # v0.9.9 78.38M, v0.9.10 74.75M); one full scan with WHERE of the 2,000 rows, from the difference of a session
    # with three scans and a session with one (v0.9.8 1.277M, v0.9.9 1.588M, v0.9.10 1.335M)
    D10_E="$TEST_DIR/d10_e"; d10_new "$D10_E"
    awk 'BEGIN {
        print "CREATE TABLE w (id INT, n INT, t TEXT);"
        print "BEGIN;"
        for (i = 0; i < 2000; i++) printf "INSERT INTO w VALUES (%d, %d, \047row %d\047);\n", i, (i * 37) % 101, i
        print "COMMIT;"
    }' > "$TEST_DIR/d10_e1.sql"
    d10_sess "$D10_E" 19414 "$TEST_DIR/d10_e1.sql" > "$TEST_DIR/d10_e1.out"
    D10_INS=$(d10_steps)
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/d10_e1.out")" -eq 2000 ]
    [ "$D10_INS" -lt 77000000 ]
    printf 'SELECT COUNT(*) FROM w WHERE n > 50;\n' > "$TEST_DIR/d10_e2.sql"
    d10_sess "$D10_E" 19415 "$TEST_DIR/d10_e2.sql" > "$TEST_DIR/d10_e2.out"
    D10_S1=$(d10_steps)
    printf 'SELECT COUNT(*) FROM w WHERE n > 50;\nSELECT COUNT(*) FROM w WHERE n > 50;\nSELECT COUNT(*) FROM w WHERE n > 50;\n' > "$TEST_DIR/d10_e3.sql"
    d10_sess "$D10_E" 19416 "$TEST_DIR/d10_e3.sql" > "$TEST_DIR/d10_e3.out"
    D10_S3=$(d10_steps)
    [ "$(cat "$TEST_DIR/d10_e2.out")" = "989" ]
    [ "$(cat "$TEST_DIR/d10_e3.out")" = "$(printf '989\n989\n989')" ]
    D10_SCAN=$(( (D10_S3 - D10_S1) / 2 ))
    [ "$D10_SCAN" -lt 1450000 ]
    echo "✓ Test 65e: dynamic tables - 2,000 INSERTs without keys in $D10_INS insns < 77000000, a full scan with WHERE of 2,000 rows in $D10_SCAN insns < 1450000!"
fi
