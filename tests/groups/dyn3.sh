# Test group "dyn3": what v0.9.9 added to dynamic (CREATE TABLE) tables - an index for PRIMARY KEY / UNIQUE
# (uniqueness checks and WHERE key = literal, kept across UPDATE / DELETE / restart), JSONB = and <> comparing
# values (jsonb's spelling: key order, white space, duplicate keys, number spelling), DISTINCT, HAVING,
# LIKE, multi-row and column-list INSERT, RETURNING, ORDER BY an aggregate, GROUP BY n, and the files past
# the end of a compacted store emptied and reused. Every answer is compared whole, the refusals included.
# Sourced from tests/run_tests.sh (uses PG_BIN and TEST_DIR). TCP ports 18420-18449.
if [ -n "$PG_BIN" ]; then
    # d3_sess <dir> <port> <sqlfile>: one server process, one psql session (-At -f)
    d3_sess() {
        local dir="$1" port="$2" sqlf="$3"
        : > "$TEST_DIR/d3.err"
        YANTRA_STEPS=20000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/d3.log" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$TEST_DIR/d3.srv" 2> "$TEST_DIR/d3.err" &
        local pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/d3.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
        "$PG_BIN/psql" "host=127.0.0.1 port=${port} user=x dbname=kosha sslmode=disable" -At -f "$sqlf" 2>&1 | sed 's/^psql:[^ ]* //' || true
        wait "$pid" || true
    }
    d3_new() { mkdir -p "$1"; YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1; }
    d3_cli() { YANTRA_STEPS=4000000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf "${@:2}" 2>&1; }
    d3_steps() { awk '/^steps:/{print $2}' "$TEST_DIR/d3.srv" "$TEST_DIR/d3.err" | tail -1; }

    # ---- G. the key index: uniqueness on INSERT / UPDATE / multi-row INSERT, point lookups, after a restart
    D3_G="$TEST_DIR/d3_g"; d3_new "$D3_G"
    cat > "$TEST_DIR/d3_g1.sql" <<'D3SQL'
CREATE TABLE acct (id INT PRIMARY KEY, email TEXT UNIQUE, name TEXT NOT NULL, bal NUMERIC);
CREATE TABLE line (ord INT, pos INT, sku TEXT, PRIMARY KEY (ord, pos));
INSERT INTO acct VALUES (1, 'a@x', 'asha', 10), (2, 'b@x', 'bala', 20), (3, NULL, 'chit', NULL), (4, NULL, 'devi', 1);
INSERT INTO acct VALUES (5, 'e@x', 'esha', 0), (1, 'z@x', 'dup id', 0);
INSERT INTO acct VALUES (5, 'e@x', 'esha', 0), (6, 'e@x', 'dup email', 0);
INSERT INTO acct VALUES (-0, 'zero@x', 'zero', 0);
INSERT INTO acct VALUES (0, 'zero2@x', 'zero again', 0);
SELECT * FROM acct WHERE id = 3;
SELECT * FROM acct WHERE id = 0;
SELECT name FROM acct WHERE email = 'b@x';
SELECT name FROM acct WHERE id = 2 AND name = 'nobody';
SELECT name FROM acct WHERE id = 2 OR id = 4 ORDER BY id;
UPDATE acct SET id = 7 WHERE id = 1;
SELECT name FROM acct WHERE id = 1;
SELECT name FROM acct WHERE id = 7;
INSERT INTO acct VALUES (1, 'a@x', 'one again', 1);
INSERT INTO acct VALUES (1, 'q@x', 'one again', 1);
UPDATE acct SET email = 'b@x' WHERE id = 1;
UPDATE acct SET id = 9 WHERE id = 3 OR id = 4;
UPDATE acct SET email = 'n@x' WHERE id = 3 OR id = 4;
DELETE FROM acct WHERE id = 7;
INSERT INTO acct VALUES (7, 'seven@x', 'seven', 7);
UPDATE acct SET bal = 70 WHERE id = 7;
DELETE FROM acct WHERE id = 2;
SELECT * FROM acct WHERE id = 2;
SELECT id, email FROM acct ORDER BY id;
INSERT INTO line VALUES (1, 1, 's1'), (1, 2, 's2'), (2, 1, 's3');
INSERT INTO line VALUES (2, 1, 'again');
INSERT INTO line VALUES (2, NULL, 'no pos');
SELECT sku FROM line WHERE ord = 1 AND pos = 2;
SELECT sku FROM line WHERE pos = 1 AND ord = 2;
UPDATE line SET pos = 3 WHERE ord = 1 AND pos = 2;
SELECT ord, pos, sku FROM line ORDER BY ord, pos;
D3SQL
    cat > "$TEST_DIR/d3_g1.exp" <<'D3EXP'
CREATE TABLE
CREATE TABLE
INSERT 0 4
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
3||chit|
0|zero@x|zero|0.0000
bala
bala
devi
UPDATE 1
asha
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
DELETE 1
INSERT 0 1
UPDATE 1
DELETE 1
0|zero@x
1|q@x
3|
4|
7|seven@x
INSERT 0 3
ERROR:  duplicate key value violates unique constraint
ERROR:  null value in a PRIMARY KEY or NOT NULL column
s2
s3
UPDATE 1
1|1|s1
1|3|s2
2|1|s3
D3EXP
    d3_sess "$D3_G" 18420 "$TEST_DIR/d3_g1.sql" > "$TEST_DIR/d3_g1.out"
    cmp -s "$TEST_DIR/d3_g1.out" "$TEST_DIR/d3_g1.exp"
    cat > "$TEST_DIR/d3_g2.sql" <<'D3SQL'
SELECT name FROM acct WHERE id = 7;
SELECT name FROM acct WHERE email = 'n@x';
INSERT INTO acct VALUES (8, 'seven@x', 'dup after restart', 0);
INSERT INTO acct VALUES (7, 'new@x', 'dup after restart', 0);
INSERT INTO acct VALUES (8, 'eight@x', 'eight', 8);
SELECT COUNT(*) FROM acct;
D3SQL
    cat > "$TEST_DIR/d3_g2.exp" <<'D3EXP'
seven
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
6
D3EXP
    d3_sess "$D3_G" 18421 "$TEST_DIR/d3_g2.sql" > "$TEST_DIR/d3_g2.out"
    cmp -s "$TEST_DIR/d3_g2.out" "$TEST_DIR/d3_g2.exp"
    d3_cli "$D3_G" tables-check | grep -q "^result: OK$"
    # 2,000 inserts into a table with two UNIQUE columns in one transaction: 548.0M instructions in v0.9.8
    # (every insert scanned every row), 111.2M with the index (v0.9.9 measurement)
    D3_C="$TEST_DIR/d3_c"; d3_new "$D3_C"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE k (id INT UNIQUE, e TEXT UNIQUE, v TEXT);"
        print "BEGIN;"
        for (i = 0; i < 2000; i++) printf "INSERT INTO k VALUES (%d, %suser%d@example.org%s, %svalue %d%s);\n", (i * 7919) % 1000003, q, i, q, q, i, q
        print "COMMIT;"
        print "INSERT INTO k VALUES (7919, " q "other" q ", " q "dup id" q ");"
    }' > "$TEST_DIR/d3_c1.sql"
    d3_sess "$D3_C" 18422 "$TEST_DIR/d3_c1.sql" > "$TEST_DIR/d3_c1.out"
    D3_STEPS=$(d3_steps)
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/d3_c1.out")" -eq 2000 ]
    [ "$(grep -c "^ERROR:  duplicate key value violates unique constraint$" "$TEST_DIR/d3_c1.out")" -eq 1 ]
    [ "$D3_STEPS" -lt 200000000 ]
    printf 'SELECT v FROM k WHERE e = %suser1999@example.org%s;\nSELECT v FROM k WHERE id = 15838;\nSELECT COUNT(*) FROM k;\n' "'" "'" > "$TEST_DIR/d3_c2.sql"
    d3_sess "$D3_C" 18423 "$TEST_DIR/d3_c2.sql" > "$TEST_DIR/d3_c2.out"
    [ "$(cat "$TEST_DIR/d3_c2.out")" = "$(printf 'value 1999\nvalue 2\n2000')" ]
    echo "✓ Test 44g: dynamic tables - PRIMARY KEY / UNIQUE index: 23505 on INSERT, multi-row INSERT and UPDATE, point lookups by key, after DELETE and a restart, tables-check; 2,000 keyed inserts in $D3_STEPS insns < 200M (548.0M in v0.9.8)!"

    # ---- H. JSONB = and <> compare values: key order, white space, duplicate keys, escapes, number spelling
    D3_H="$TEST_DIR/d3_h"; d3_new "$D3_H"
    cat > "$TEST_DIR/d3_h1.sql" <<'D3SQL'
CREATE TABLE j (id INT, d JSONB);
INSERT INTO j VALUES (1, '{"b": 1, "a" : [1, 2.50, 1e2, 1.0e1, -0, 0.0, 1E-2, -1.5e+3], "a":3, "aa":{"y":true,"x":null}}');
INSERT INTO j VALUES (2, '  "xA\/\n" ');
INSERT INTO j VALUES (3, '[100e-5, 0e5, 12e-1, -0.0, 1.50e1, 7e0, 0.5e-3, 123.456e2]');
INSERT INTO j VALUES (4, '{"zz":1,"b":{"d":4,"c":3},"a":2}');
INSERT INTO j VALUES (5, '"\u0000"');
INSERT INTO j VALUES (6, '{"a": 1,}');
SELECT * FROM j ORDER BY id;
SELECT id FROM j WHERE d = '{ "a":2, "b":{"c":3,"d":4}, "zz":1 }';
SELECT id FROM j WHERE d = '{"zz":1,"a":2,"b":{"c":3,"d":4},"a":2}';
SELECT id FROM j WHERE d <> '"xA/\n"' ORDER BY id;
SELECT d->>'b', d->>'zz' FROM j WHERE id = 4;
UPDATE j SET d = '{"k":[ 1 , 2 ]}' WHERE id = 2;
SELECT d FROM j WHERE id = 2;
D3SQL
    cat > "$TEST_DIR/d3_h1.exp" <<'D3EXP'
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
ERROR:  invalid JSON
ERROR:  invalid JSON
1|{"b": 1, "a" : [1, 2.50, 1e2, 1.0e1, -0, 0.0, 1E-2, -1.5e+3], "a":3, "aa":{"y":true,"x":null}}
2|  "xA\/\n" 
3|[100e-5, 0e5, 12e-1, -0.0, 1.50e1, 7e0, 0.5e-3, 123.456e2]
4|{"zz":1,"b":{"d":4,"c":3},"a":2}
4
4
1
3
4
{"d":4,"c":3}|1
UPDATE 1
{"k":[ 1 , 2 ]}
D3EXP
    d3_sess "$D3_H" 18424 "$TEST_DIR/d3_h1.sql" > "$TEST_DIR/d3_h1.out"
    cmp -s "$TEST_DIR/d3_h1.out" "$TEST_DIR/d3_h1.exp"
    printf 'SELECT id FROM j WHERE d = %s{"b":{"c":3,"d":4},"a":2,"zz":1}%s;\nSELECT id FROM j WHERE d = %s[ 0.00100,0,1.2,-0.0,15.0,7,0.0005,12345.6 ]%s;\n' "'" "'" "'" "'" > "$TEST_DIR/d3_h2.sql"
    d3_sess "$D3_H" 18425 "$TEST_DIR/d3_h2.sql" > "$TEST_DIR/d3_h2.out"
    [ "$(cat "$TEST_DIR/d3_h2.out")" = "$(printf '4\n3')" ]
    echo "✓ Test 44h: dynamic tables - JSONB = and <> compare values in jsonb's spelling (key order, white space, last of duplicate keys, escapes, 1e2 = 100), values kept as written, after a restart!"

    # ---- I. DISTINCT, HAVING, ORDER BY an aggregate, GROUP BY n, and their refusals with PostgreSQL's SQLSTATEs
    D3_I="$TEST_DIR/d3_i"; d3_new "$D3_I"
    cat > "$TEST_DIR/d3_i1.sql" <<'D3SQL'
CREATE TABLE s (id INT PRIMARY KEY, g TEXT, n INT, m NUMERIC, ok BOOLEAN);
INSERT INTO s VALUES (1, 'a', 5, 1.5, true), (2, 'b', 7, 2, false), (3, 'a', NULL, 3, true), (4, 'c', 1, NULL, NULL), (5, 'b', 2, 4, true), (6, 'b', 9, 1, false), (7, NULL, NULL, NULL, NULL);
SELECT DISTINCT g FROM s ORDER BY g;
SELECT DISTINCT g, ok FROM s ORDER BY 1, 2 DESC;
SELECT DISTINCT n FROM s ORDER BY n DESC LIMIT 3;
SELECT g, COUNT(*) FROM s GROUP BY 1 ORDER BY 1;
SELECT g, ok, COUNT(*) FROM s GROUP BY 1, ok ORDER BY 1, 2;
SELECT g, COUNT(*) FROM s GROUP BY g HAVING COUNT(*) > 1 ORDER BY g;
SELECT g, SUM(n) FROM s GROUP BY g HAVING SUM(n) >= 7 ORDER BY g;
SELECT g, MAX(n) FROM s GROUP BY g HAVING MAX(n) IS NULL ORDER BY g;
SELECT g, MIN(g) FROM s GROUP BY g HAVING MIN(g) > 'a' AND COUNT(*) BETWEEN 1 AND 2 ORDER BY g;
SELECT g FROM s GROUP BY g HAVING g = 'c' OR AVG(n) > 5.5 ORDER BY g;
SELECT COUNT(*) FROM s HAVING COUNT(*) > 100;
SELECT COUNT(*) FROM s HAVING COUNT(*) > 1;
SELECT g, COUNT(*) FROM s GROUP BY g ORDER BY COUNT(*) DESC, g;
SELECT g, COUNT(*) FROM s GROUP BY g ORDER BY 2, 1;
SELECT g, SUM(n) FROM s GROUP BY g ORDER BY SUM(n);
SELECT g, SUM(n) FROM s GROUP BY g ORDER BY SUM(n) DESC;
SELECT g, MAX(m) FROM s GROUP BY g ORDER BY MAX(m), g;
SELECT g FROM s GROUP BY g ORDER BY MIN(n) DESC LIMIT 2;
SELECT g, COUNT(*) FROM s GROUP BY g HAVING COUNT(*) > 1 ORDER BY MAX(n);
D3SQL
    cat > "$TEST_DIR/d3_i1.exp" <<'D3EXP'
CREATE TABLE
INSERT 0 7
a
b
c

a|t
b|t
b|f
c|
|

9
7
a|2
b|3
c|1
|1
a|t|2
b|f|2
b|t|1
c||1
||1
a|2
b|3
b|18
|
c|c
b
c
7
b|3
a|2
c|1
|1
c|1
|1
a|2
b|3
c|1
a|5
b|18
|
|
b|18
a|5
c|1
a|3.0000
b|4.0000
c|
|

a
a|2
b|3
D3EXP
    d3_sess "$D3_I" 18426 "$TEST_DIR/d3_i1.sql" > "$TEST_DIR/d3_i1.out"
    cmp -s "$TEST_DIR/d3_i1.out" "$TEST_DIR/d3_i1.exp"
    cat > "$TEST_DIR/d3_i2.sql" <<'D3SQL'
\set VERBOSITY verbose
SELECT DISTINCT g FROM s ORDER BY n;
SELECT g FROM s GROUP BY g HAVING n > 1;
SELECT id FROM s WHERE n LIKE '5';
SELECT g, COUNT(*) FROM s GROUP BY 2;
SELECT DISTINCT g, COUNT(*) FROM s GROUP BY g;
SELECT g FROM s GROUP BY g HAVING SUM(g) > 1;
INSERT INTO s VALUES (8, 'x', 1, 1, true, 99);
INSERT INTO s (id, g) VALUES (8);
INSERT INTO s (id, nosuch) VALUES (8, 1);
INSERT INTO s VALUES (8, 'x') RETURNING nosuch;
INSERT INTO s VALUES (8, 'x') RETURNING COUNT(*);
SELECT COUNT(*) FROM s;
D3SQL
    cat > "$TEST_DIR/d3_i2.exp" <<'D3EXP'
ERROR:  42P10: for SELECT DISTINCT, ORDER BY expressions must appear in select list
ERROR:  42803: column must appear in the GROUP BY clause or be used in an aggregate function
ERROR:  42883: LIKE needs a TEXT column
ERROR:  0A000: statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries or expressions)
ERROR:  0A000: statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries or expressions)
ERROR:  42883: SUM and AVG need an INT or NUMERIC column, MIN and MAX not JSONB
ERROR:  42601: INSERT needs exactly one value per column, in column order
ERROR:  42601: INSERT needs exactly one value per column, in column order
ERROR:  42703: column does not exist in this dynamic table
ERROR:  42703: column does not exist in this dynamic table
ERROR:  0A000: statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries or expressions)
7
D3EXP
    d3_sess "$D3_I" 18427 "$TEST_DIR/d3_i2.sql" > "$TEST_DIR/d3_i2.out"
    cmp -s "$TEST_DIR/d3_i2.out" "$TEST_DIR/d3_i2.exp"
    echo "✓ Test 44i: dynamic tables - DISTINCT (with ORDER BY / LIMIT), HAVING (aggregates, AND / OR / BETWEEN / IS NULL, without GROUP BY), ORDER BY an aggregate or its position, GROUP BY n; refusals 42P10 / 42803 / 42883 / 42601 / 42703 / 0A000!"

    # ---- J. LIKE, multi-row and column-list INSERT (all rows or none), RETURNING on INSERT / UPDATE / DELETE
    D3_J="$TEST_DIR/d3_j"; d3_new "$D3_J"
    cat > "$TEST_DIR/d3_j1.sql" <<'D3SQL'
CREATE TABLE w (id INT PRIMARY KEY, name TEXT, n INT, tag TEXT);
INSERT INTO w VALUES (1, 'red', 5, 'x'), (2, 'blue', 7, 'y'), (3, 'ruby', NULL, NULL);
INSERT INTO w (id, name) VALUES (4, 'green');
INSERT INTO w (name, id, n) VALUES ('rose', 5, 9), ('Ronda', 6, 1);
INSERT INTO w VALUES (7, 'déjà vu');
INSERT INTO w VALUES (8, 'x'), (1, 'dup'), (9, 'y');
INSERT INTO w VALUES (10, 'x'), (10, 'dup');
INSERT INTO w (id, n) VALUES (11, 1), (12, 'two');
SELECT * FROM w ORDER BY id;
SELECT id FROM w WHERE name LIKE 'r%' ORDER BY id;
SELECT id FROM w WHERE name LIKE '_lue' OR name LIKE 'd_j_ vu' ORDER BY id;
SELECT id FROM w WHERE name NOT LIKE '%e%' ORDER BY id;
SELECT id FROM w WHERE name LIKE 'r%y' OR name LIKE '%ee%' ORDER BY id;
SELECT id FROM w WHERE name LIKE 'R%' ORDER BY id;
SELECT id FROM w WHERE name LIKE '%' AND tag LIKE '_' ORDER BY id;
UPDATE w SET n = 50 WHERE id = 1 RETURNING id, n;
UPDATE w SET tag = 'z' WHERE id = 2 OR id = 5 RETURNING *;
UPDATE w SET n = 0 WHERE id = 999 RETURNING id;
DELETE FROM w WHERE name = 'ruby' OR id = 4 RETURNING id, name AS gone;
INSERT INTO w VALUES (20, 'new', 2, 't') RETURNING *;
INSERT INTO w (id, name) VALUES (21, 'a'), (22, 'b') RETURNING id AS ident, name;
INSERT INTO w VALUES (23, 'c'), (21, 'dup') RETURNING id;
SELECT COUNT(*) FROM w;
D3SQL
    cat > "$TEST_DIR/d3_j1.exp" <<'D3EXP'
CREATE TABLE
INSERT 0 3
INSERT 0 1
INSERT 0 2
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
1|red|5|x
2|blue|7|y
3|ruby||
4|green||
5|rose|9|
6|Ronda|1|
7|déjà vu||
1
3
5
2
7
3
6
7
3
4
6
1
2
1|50
UPDATE 1
2|blue|7|z
5|rose|9|z
UPDATE 2
UPDATE 0
3|ruby
4|green
DELETE 2
20|new|2|t
INSERT 0 1
21|a
22|b
INSERT 0 2
ERROR:  duplicate key value violates unique constraint
8
D3EXP
    d3_sess "$D3_J" 18428 "$TEST_DIR/d3_j1.sql" > "$TEST_DIR/d3_j1.out"
    cmp -s "$TEST_DIR/d3_j1.out" "$TEST_DIR/d3_j1.exp"
    d3_cli "$D3_J" tables-check | grep -q "^result: OK$"
    echo "✓ Test 44j: dynamic tables - LIKE / NOT LIKE (%, _ over UTF-8), multi-row INSERT and column lists (missing columns NULL, a failing row stores none), RETURNING * / columns / aliases on INSERT, UPDATE and DELETE with their tags!"

    # ---- K. after a compaction, the segment and value-chunk files past the end are emptied, and growth reuses them
    D3_K="$TEST_DIR/d3_k"; d3_new "$D3_K"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE a (id INT, v TEXT);"
        print "BEGIN;"
        for (i = 0; i < 800; i++) printf "INSERT INTO a VALUES (%d, %sxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx%d%s);\n", i, q, i, q
        print "COMMIT;"
    }' > "$TEST_DIR/d3_k1.sql"
    d3_sess "$D3_K" 18429 "$TEST_DIR/d3_k1.sql" > "$TEST_DIR/d3_k1.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/d3_k1.out")" -eq 800 ]
    D3_SEG=$(ls "$D3_K" | grep -c "कोषसारणीखण्डः")
    D3_VAL=$(ls "$D3_K" | grep -c "कोषसारणीदत्तम्")
    [ "$D3_SEG" -ge 2 ]
    [ "$D3_VAL" -ge 4 ]
    printf 'DELETE FROM a WHERE id > 100;\nCREATE TABLE b (x INT);\nDROP TABLE b;\nSELECT COUNT(*), SUM(id) FROM a;\n' > "$TEST_DIR/d3_k2.sql"
    d3_sess "$D3_K" 18430 "$TEST_DIR/d3_k2.sql" > "$TEST_DIR/d3_k2.out"
    grep -q "^101|5050$" "$TEST_DIR/d3_k2.out"
    D3_BIG=0
    for D3_F in "$D3_K"/कोषसारणीखण्डः* "$D3_K"/कोषसारणीदत्तम्*; do
        if [ "$(wc -c < "$D3_F")" -gt 40 ]; then D3_BIG=$((D3_BIG + 1)); fi
    done
    [ "$D3_BIG" -le 2 ]
    printf 'SELECT COUNT(*), SUM(id) FROM a;\nSELECT v FROM a WHERE id = 100;\n' > "$TEST_DIR/d3_k3.sql"
    d3_sess "$D3_K" 18431 "$TEST_DIR/d3_k3.sql" > "$TEST_DIR/d3_k3.out"
    [ "$(cat "$TEST_DIR/d3_k3.out")" = "$(printf '101|5050\nxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx100')" ]
    # back to 800 rows: the same number of files as before the compaction, none new
    grep -v "^INSERT INTO a VALUES (\(699\|7[0-9][0-9]\)," "$TEST_DIR/d3_k1.sql" > "$TEST_DIR/d3_k4.sql"
    d3_sess "$D3_K" 18432 "$TEST_DIR/d3_k4.sql" > "$TEST_DIR/d3_k4.out"
    [ "$(grep -c "^INSERT 0 1$" "$TEST_DIR/d3_k4.out")" -eq 699 ]
    [ "$(ls "$D3_K" | grep -c "कोषसारणीखण्डः")" -eq "$D3_SEG" ]
    [ "$(ls "$D3_K" | grep -c "कोषसारणीदत्तम्")" -eq "$D3_VAL" ]
    printf 'SELECT COUNT(*), SUM(id) FROM a;\n' > "$TEST_DIR/d3_k5.sql"
    d3_sess "$D3_K" 18433 "$TEST_DIR/d3_k5.sql" > "$TEST_DIR/d3_k5.out"
    [ "$(cat "$TEST_DIR/d3_k5.out")" = "800|249001" ]
    d3_cli "$D3_K" tables-check | grep -q "^result: OK$"
    echo "✓ Test 44k: compacted dynamic-table store - files past the end emptied to their 40-octet header, reused (no new files) when the store grows back to its size, restart and tables-check!"
fi
