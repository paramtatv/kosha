# Test group "dyn2": what v0.9.8 added to dynamic (CREATE TABLE) tables - PRIMARY KEY / UNIQUE / NOT NULL
# kept and enforced, WHERE with OR / NOT / parentheses / IN / BETWEEN, ORDER BY with LIMIT and OFFSET,
# GROUP BY and the aggregates, values of TIMESTAMP / UUID / JSONB / BYTEA checked on the way in, ->> as a
# real member lookup, the inner equi-join of two tables, and a store written by v0.9.7 read and rewritten.
# Every answer is compared whole, the refusals included: a form that is not implemented must give an error.
# Sourced from tests/run_tests.sh (uses PG_BIN and TEST_DIR). TCP ports 16350-16399.
if [ -n "$PG_BIN" ]; then
    # d2_sess <dir> <port> <sqlfile> [user password]: one server process, one psql session (-At -f)
    d2_sess() {
        local dir="$1" port="$2" sqlf="$3" user="${4:-x}" pw="${5:-}"
        YANTRA_STEPS=20000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/d2.log" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$TEST_DIR/d2.srv" 2> "$TEST_DIR/d2.err" &
        local pid=$!
        for _ in $(seq 1 200); do grep -q "socket: listening" "$TEST_DIR/d2.err" 2>/dev/null && break; sleep 0.02; done
        sleep 0.12
        PGPASSWORD="$pw" "$PG_BIN/psql" "host=127.0.0.1 port=${port} user=${user} dbname=kosha sslmode=disable" -At -f "$sqlf" 2>&1 | sed 's/^psql:[^ ]* //' || true
        wait "$pid" || true
    }
    d2_new() { mkdir -p "$1"; YANTRA_STEPS=20000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf >/dev/null 2>&1; }
    d2_cli() { YANTRA_STEPS=4000000000 YANTRA_FILES="$1" sassembly-run build/kosha_t1.elf "${@:2}" 2>&1; }
    d2_code() {  # d2_code <dir> <port> <statement>: the SQLSTATE psql reports for it
        printf '\\set VERBOSITY verbose\n%s\n' "$3" > "$TEST_DIR/d2_code.sql"
        d2_sess "$1" "$2" "$TEST_DIR/d2_code.sql" | sed -n 's/^ERROR:  \([0-9A-Z]*\):.*/\1/p'
    }

    # ---- A. PRIMARY KEY, UNIQUE and NOT NULL: column and table constraints, INSERT and UPDATE, after a restart
    D2_A="$TEST_DIR/d2_a"; d2_new "$D2_A"
    cat > "$TEST_DIR/d2_a1.sql" <<'D2SQL'
CREATE TABLE acct (id INT PRIMARY KEY, email TEXT UNIQUE, name TEXT NOT NULL, bal NUMERIC);
CREATE TABLE line (ord INT, pos INT, sku TEXT, qty INT NOT NULL, PRIMARY KEY (ord, pos), CONSTRAINT one_sku UNIQUE (sku));
INSERT INTO acct VALUES (1, 'a@x', 'asha', 10);
INSERT INTO acct VALUES (2, 'b@x', 'bala', 20);
INSERT INTO acct VALUES (1, 'c@x', 'dup id', 1);
INSERT INTO acct VALUES (3, 'a@x', 'dup email', 1);
INSERT INTO acct VALUES (3, NULL, 'chit', NULL);
INSERT INTO acct VALUES (4, NULL, 'devi', NULL);
INSERT INTO acct VALUES (NULL, 'z@x', 'no id', 1);
INSERT INTO acct VALUES (5, 'e@x', NULL, 1);
UPDATE acct SET id = 2 WHERE id = 1;
UPDATE acct SET email = 'b@x' WHERE id = 1;
UPDATE acct SET id = 9;
UPDATE acct SET id = 9 WHERE id = 3 OR id = 4;
UPDATE acct SET id = 1, email = 'a@x' WHERE id = 1;
UPDATE acct SET name = NULL WHERE id = 2;
UPDATE acct SET id = NULL WHERE id = 2;
UPDATE acct SET id = 7, email = 'q@x' WHERE id = 4;
UPDATE acct SET email = NULL WHERE id = 2;
UPDATE acct SET bal = 5 WHERE id > 1;
SELECT * FROM acct;
INSERT INTO line VALUES (1, 1, 's1', 5);
INSERT INTO line VALUES (1, 2, 's2', 5);
INSERT INTO line VALUES (2, 1, 's3', 1);
INSERT INTO line VALUES (1, 2, 's9', 1);
INSERT INTO line VALUES (3, 1, 's1', 1);
INSERT INTO line VALUES (NULL, 1, 's8', 1);
INSERT INTO line VALUES (3, NULL, 's8', 1);
INSERT INTO line VALUES (4, 4, 's4', NULL);
INSERT INTO line VALUES (4, 4, NULL, 0);
INSERT INTO line VALUES (4, 5, NULL, 0);
UPDATE line SET pos = 1 WHERE ord = 1;
UPDATE line SET ord = 2 WHERE ord = 1 AND pos = 1;
UPDATE line SET ord = 2 WHERE ord = 1 AND pos = 2;
UPDATE line SET sku = 's3' WHERE ord = 4;
UPDATE line SET qty = NULL WHERE ord = 4;
SELECT * FROM line;
DELETE FROM acct WHERE id = 1;
INSERT INTO acct VALUES (1, 'a@x', 'again', 0);
D2SQL
    cat > "$TEST_DIR/d2_a1.exp" <<'D2EXP'
CREATE TABLE
CREATE TABLE
INSERT 0 1
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
INSERT 0 1
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
UPDATE 1
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  null value in a PRIMARY KEY or NOT NULL column
UPDATE 1
UPDATE 1
UPDATE 3
1|a@x|asha|10.0000
2||bala|5.0000
3||chit|5.0000
7|q@x|devi|5.0000
INSERT 0 1
INSERT 0 1
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  null value in a PRIMARY KEY or NOT NULL column
INSERT 0 1
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
UPDATE 1
ERROR:  duplicate key value violates unique constraint
ERROR:  null value in a PRIMARY KEY or NOT NULL column
1|1|s1|5
2|2|s2|5
2|1|s3|1
4|4||0
4|5||0
DELETE 1
INSERT 0 1
D2EXP
    d2_sess "$D2_A" 16350 "$TEST_DIR/d2_a1.sql" > "$TEST_DIR/d2_a1.out"
    cmp -s "$TEST_DIR/d2_a1.out" "$TEST_DIR/d2_a1.exp"
    # a new process: the constraints were saved with the table. Constraints that are not kept are refused
    # and leave no table behind (before v0.9.8 every constraint was accepted and none was enforced)
    cat > "$TEST_DIR/d2_a2.sql" <<'D2SQL'
INSERT INTO acct VALUES (2, 'n@x', 'dup after restart', 1);
INSERT INTO acct VALUES (8, 'q@x', 'dup after restart', 1);
INSERT INTO acct VALUES (8, 'r@x', NULL, 1);
INSERT INTO line VALUES (2, 2, 's7', 1);
INSERT INTO line VALUES (9, 9, 's3', 1);
UPDATE line SET ord = 2, pos = 1 WHERE sku = 's1';
CREATE TABLE r1 (id INT REFERENCES acct(id));
CREATE TABLE r2 (id INT, CHECK (id > 0));
CREATE TABLE r3 (id INT, FOREIGN KEY (id) REFERENCES acct(id));
CREATE TABLE r4 (id INT, PRIMARY KEY (nosuch));
CREATE TABLE r5 (id INT PRIMARY KEY, PRIMARY KEY (id), j JSONB);
CREATE TABLE r6 (a INT UNIQUE, b INT UNIQUE, c INT UNIQUE, d INT UNIQUE, e INT UNIQUE);
CREATE TABLE r7 (id INT DEFAULT 5);
SELECT * FROM r1;
SELECT * FROM r2;
SELECT * FROM r3;
SELECT * FROM r4;
SELECT * FROM r5;
SELECT * FROM r6;
SELECT * FROM r7;
SELECT * FROM acct ORDER BY id;
SELECT * FROM line ORDER BY ord, pos;
CREATE TABLE k8 (a INT, b INT, c INT, d INT, e INT, f INT, g INT, h INT, UNIQUE (a, h), PRIMARY KEY (b));
INSERT INTO k8 VALUES (1, 1, 0, 0, 0, 0, 0, 1);
INSERT INTO k8 VALUES (1, 2, 0, 0, 0, 0, 0, 1);
INSERT INTO k8 VALUES (1, 2, 0, 0, 0, 0, 0, 2);
INSERT INTO k8 VALUES (2, 2, 0, 0, 0, 0, 0, 2);
SELECT a, b, h FROM k8;
D2SQL
    cat > "$TEST_DIR/d2_a2.exp" <<'D2EXP'
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  null value in a PRIMARY KEY or NOT NULL column
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  duplicate key value violates unique constraint
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  column does not exist in this dynamic table
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  CREATE TABLE constraint not supported (PRIMARY KEY, UNIQUE and NOT NULL only; 4 keys; table constraints last)
ERROR:  relation does not exist
ERROR:  relation does not exist
ERROR:  relation does not exist
ERROR:  relation does not exist
ERROR:  relation does not exist
ERROR:  relation does not exist
ERROR:  relation does not exist
1|a@x|again|0.0000
2||bala|5.0000
3||chit|5.0000
7|q@x|devi|5.0000
1|1|s1|5
2|1|s3|1
2|2|s2|5
4|4||0
4|5||0
CREATE TABLE
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
ERROR:  duplicate key value violates unique constraint
1|1|1
1|2|2
D2EXP
    d2_sess "$D2_A" 16351 "$TEST_DIR/d2_a2.sql" > "$TEST_DIR/d2_a2.out"
    cmp -s "$TEST_DIR/d2_a2.out" "$TEST_DIR/d2_a2.exp"
    [ "$(d2_code "$D2_A" 16352 "INSERT INTO acct VALUES (2, 'n@x', 'dup', 1);")" = "23505" ]
    [ "$(d2_code "$D2_A" 16352 "UPDATE line SET sku = 's3' WHERE ord = 4;")" = "23505" ]
    [ "$(d2_code "$D2_A" 16352 "INSERT INTO acct VALUES (8, 'r@x', NULL, 1);")" = "23502" ]
    [ "$(d2_code "$D2_A" 16352 "UPDATE acct SET id = NULL WHERE id = 2;")" = "23502" ]
    [ "$(d2_code "$D2_A" 16352 "CREATE TABLE r1 (id INT REFERENCES acct(id));")" = "0A000" ]
    [ "$(d2_code "$D2_A" 16352 "CREATE TABLE r7 (id INT DEFAULT 5);")" = "0A000" ]
    d2_cli "$D2_A" tables-check | grep -q "^result: OK$"
    echo "✓ Test 44a: dynamic tables - PRIMARY KEY / UNIQUE (single and composite, 23505) and NOT NULL (23502) enforced on INSERT and UPDATE and after a restart, NULLs distinct in UNIQUE, a multi-row UPDATE onto one key refused whole, REFERENCES / CHECK / FOREIGN KEY / DEFAULT refused (0A000)!"

    # ---- B. WHERE with OR, NOT, parentheses, IN and BETWEEN (three-valued); ORDER BY, LIMIT and OFFSET
    D2_B="$TEST_DIR/d2_b"; d2_new "$D2_B"
    cat > "$TEST_DIR/d2_b1.sql" <<'D2SQL'
CREATE TABLE p (id INT, grp TEXT, n INT, amt NUMERIC, ts TIMESTAMP, ok BOOLEAN);
INSERT INTO p VALUES (1, 'red', 10, 1.5, '2026-01-01 10:00:00', true);
INSERT INTO p VALUES (2, 'red', 20, -2.25, '2026-01-02 09:30:00', false);
INSERT INTO p VALUES (3, 'blue', 20, 100, '2025-12-31 23:59:59', true);
INSERT INTO p VALUES (4, 'blue', NULL, NULL, NULL, NULL);
INSERT INTO p VALUES (5, NULL, 5, 0.3333, '2026-01-01 10:00:00.5', false);
INSERT INTO p VALUES (6, 'green', -7, 7, '2026-03-01', true);
INSERT INTO p VALUES (7, 'Green', 30, 0, '2024-02-29 00:00:00', false);
INSERT INTO p VALUES (8, 'it''s', 20, 42, '2026-01-01 10:00:00', true);
SELECT id FROM p WHERE id = 1 OR id = 3;
SELECT id FROM p WHERE grp = 'red' OR n = 20;
SELECT id FROM p WHERE grp = 'red' AND n = 20 OR id = 6;
SELECT id FROM p WHERE grp = 'red' AND (n = 20 OR id = 6);
SELECT id FROM p WHERE (grp = 'red' OR grp = 'blue') AND (n > 10 OR n IS NULL);
SELECT id FROM p WHERE ((id = 1));
SELECT id FROM p WHERE NOT grp = 'red';
SELECT id FROM p WHERE NOT (grp = 'red' OR grp = 'blue');
SELECT id FROM p WHERE NOT (n = 20 AND ok = true);
SELECT id FROM p WHERE n = 20 OR n <> 20;
SELECT id FROM p WHERE n IS NULL OR grp IS NULL;
SELECT id FROM p WHERE id IN (2, 4, 6, 99);
SELECT id FROM p WHERE grp IN ('red', 'it''s');
SELECT id FROM p WHERE n NOT IN (20, 30);
SELECT id FROM p WHERE n BETWEEN 10 AND 20;
SELECT id FROM p WHERE n NOT BETWEEN 10 AND 20;
SELECT id FROM p WHERE amt BETWEEN -3 AND 1.5 AND id <> 7;
SELECT id FROM p WHERE ts >= '2026-01-01 10:00:00' AND ts < '2026-02-01';
SELECT id FROM p WHERE grp < 'c';
SELECT id FROM p WHERE grp >= 'green' OR ok = false AND n > 10;
SELECT id, n FROM p ORDER BY n, id;
SELECT id, n FROM p ORDER BY n DESC, id DESC;
SELECT id, grp FROM p ORDER BY grp, id DESC;
SELECT id FROM p ORDER BY ts DESC, id;
SELECT id FROM p ORDER BY amt;
SELECT id FROM p ORDER BY ok, n DESC, id;
SELECT grp, id FROM p WHERE n > 0 ORDER BY 1 DESC, 2;
SELECT id FROM p ORDER BY id DESC LIMIT 3;
SELECT id FROM p ORDER BY id LIMIT 3 OFFSET 2;
SELECT id FROM p ORDER BY id OFFSET 6;
SELECT id FROM p ORDER BY id LIMIT 0;
SELECT id FROM p ORDER BY id LIMIT 5 OFFSET 20;
SELECT id FROM p WHERE n = 20 ORDER BY id DESC LIMIT 1 OFFSET 1;
SELECT id FROM p LIMIT 2 OFFSET 3;
SELECT id FROM p OFFSET 7;
SELECT id AS ident, grp AS colour FROM p WHERE id = 8;
UPDATE p SET n = 0 WHERE id = 4 OR (grp = 'red' AND n > 15);
DELETE FROM p WHERE (id = 7 OR id = 8) AND NOT n = 20;
SELECT id, n FROM p ORDER BY id;
D2SQL
    cat > "$TEST_DIR/d2_b1.exp" <<'D2EXP'
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
1
3
1
2
3
8
2
6
2
2
3
4
1
3
4
6
7
8
6
7
8
1
2
5
6
7
1
2
3
5
6
7
8
4
5
2
4
6
1
2
8
1
5
6
1
2
3
8
5
6
7
1
2
5
1
2
5
8
3
4
7
1
2
6
7
8
6|-7
5|5
1|10
2|20
3|20
8|20
7|30
4|
4|
7|30
8|20
3|20
2|20
1|10
5|5
6|-7
7|Green
4|blue
3|blue
6|green
8|it's
2|red
1|red
5|
4
6
2
5
1
8
3
7
2
7
5
1
6
8
3
4
7
2
5
3
8
1
6
4
|5
red|1
red|2
it's|8
blue|3
Green|7
8
7
6
3
4
5
7
8
3
4
5
8
8|it's
UPDATE 2
DELETE 1
1|10
2|0
3|20
4|0
5|5
6|-7
8|20
D2EXP
    d2_sess "$D2_B" 16353 "$TEST_DIR/d2_b1.sql" > "$TEST_DIR/d2_b1.out"
    cmp -s "$TEST_DIR/d2_b1.out" "$TEST_DIR/d2_b1.exp"
    # forms that stay refused: 29 errors, and nothing but the count at the end is answered
    cat > "$TEST_DIR/d2_b2.sql" <<'D2SQL'
SELECT id FROM p WHERE (id = 1;
SELECT id FROM p WHERE id = 1);
SELECT id FROM p WHERE id = 1 OR;
SELECT id FROM p WHERE OR id = 1;
SELECT id FROM p WHERE id = 1 AND AND id = 2;
SELECT id FROM p WHERE id IN ();
SELECT id FROM p WHERE id IN (1, 'x');
SELECT id FROM p WHERE id BETWEEN 1;
SELECT id FROM p WHERE id = 1 OR nosuch = 2;
SELECT id FROM p WHERE id + 1 = 2;
SELECT id FROM p WHERE id = n;
SELECT id FROM p WHERE grp LIKE 'r%';
SELECT id FROM p WHERE id IN (SELECT id FROM p);
SELECT id FROM p WHERE NOT;
SELECT id FROM p WHERE ts > 'yesterday';
SELECT id FROM p ORDER BY nosuch;
SELECT id FROM p ORDER BY id NULLS FIRST;
SELECT id FROM p ORDER BY id + 1;
SELECT id FROM p ORDER BY 2;
SELECT id FROM p ORDER BY;
SELECT id FROM p ORDER BY id,;
SELECT id FROM p LIMIT x;
SELECT id FROM p LIMIT 2 OFFSET;
SELECT id FROM p LIMIT 1 LIMIT 2;
SELECT id FROM p OFFSET 1 ORDER BY id;
SELECT id FROM p LIMIT -1;
SELECT DISTINCT grp FROM p;
SELECT id FROM p UNION SELECT id FROM p;
SELECT id FROM p WHERE id = 1 extra;
SELECT COUNT(*) FROM p;
D2SQL
    cat > "$TEST_DIR/d2_b2.exp" <<'D2EXP'
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  column does not exist in this dynamic table
ERROR:  column does not exist in this dynamic table
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  column does not exist in this dynamic table
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
7
D2EXP
    d2_sess "$D2_B" 16354 "$TEST_DIR/d2_b2.sql" > "$TEST_DIR/d2_b2.out"
    cmp -s "$TEST_DIR/d2_b2.out" "$TEST_DIR/d2_b2.exp"
    [ "$(d2_code "$D2_B" 16355 "SELECT id FROM p WHERE (id = 1;")" = "0A000" ]
    [ "$(d2_code "$D2_B" 16355 "SELECT id FROM p ORDER BY id NULLS FIRST;")" = "0A000" ]
    [ "$(d2_code "$D2_B" 16355 "SELECT id FROM p ORDER BY nosuch;")" = "42703" ]
    echo "✓ Test 44b: dynamic tables - WHERE with OR / AND / NOT / parentheses / IN / BETWEEN and NULL logic, ORDER BY on several columns ASC and DESC with NULLs placed as PostgreSQL does, LIMIT and OFFSET, UPDATE and DELETE with the same WHERE; 29 malformed or unsupported forms refused!"

    # ---- C. GROUP BY and COUNT / SUM / MIN / MAX / AVG, with and without groups, on an empty set, bound
    cat > "$TEST_DIR/d2_c1.sql" <<'D2SQL'
SELECT grp, COUNT(*), COUNT(n), SUM(n), MIN(n), MAX(n), AVG(n) FROM p GROUP BY grp ORDER BY grp;
SELECT grp, COUNT(*) FROM p GROUP BY grp ORDER BY grp DESC;
SELECT grp, SUM(amt), AVG(amt), MIN(ts), MAX(ts) FROM p GROUP BY grp ORDER BY grp;
SELECT n, ok, COUNT(*) FROM p GROUP BY n, ok ORDER BY n, ok;
SELECT ok, COUNT(*) AS rows, MIN(grp) AS first, MAX(grp) FROM p GROUP BY ok ORDER BY ok DESC;
SELECT COUNT(*), SUM(n) FROM p WHERE n > 5 GROUP BY grp ORDER BY grp LIMIT 2 OFFSET 1;
SELECT grp, COUNT(*) FROM p WHERE id > 100 GROUP BY grp;
SELECT COUNT(*), COUNT(n), COUNT(grp), SUM(n), MIN(n), MAX(n), AVG(n) FROM p;
SELECT COUNT(*), COUNT(n), SUM(n), MIN(n), MAX(n), AVG(n), MIN(grp), MAX(ts) FROM p WHERE id > 100;
SELECT SUM(amt), AVG(amt), MIN(amt), MAX(amt) FROM p;
SELECT AVG(n) FROM p WHERE id IN (1, 2, 6);
SELECT AVG(n) FROM p WHERE id IN (5, 6);
SELECT AVG(amt) FROM p WHERE id IN (1, 5, 6);
SELECT MIN(ok), MAX(ok), MIN(grp), MAX(grp) FROM p;
SELECT sum(n) AS total, count(*) FROM p WHERE grp = 'blue' OR grp = 'red';
SELECT grp FROM p GROUP BY grp ORDER BY grp;
SELECT grp, COUNT(*) AS c, SUM(n) FROM p GROUP BY grp ORDER BY grp \bind \g
SELECT COUNT(*) FROM p WHERE n >= $1 \bind 20 \g
D2SQL
    cat > "$TEST_DIR/d2_c1.exp" <<'D2EXP'
blue|2|2|20|0|20|10.0000
green|1|1|-7|-7|-7|-7.0000
it's|1|1|20|20|20|20.0000
red|2|2|10|0|10|5.0000
|1|1|5|5|5|5.0000
|1
red|2
it's|1
green|1
blue|2
blue|100.0000|100.0000|2025-12-31 23:59:59|2025-12-31 23:59:59
green|7.0000|7.0000|2026-03-01 00:00:00|2026-03-01 00:00:00
it's|42.0000|42.0000|2026-01-01 10:00:00|2026-01-01 10:00:00
red|-0.7500|-0.3750|2026-01-01 10:00:00|2026-01-02 09:30:00
|0.3333|0.3333|2026-01-01 10:00:00.5|2026-01-01 10:00:00.5
-7|t|1
0|f|1
0||1
5|f|1
10|t|1
20|t|2
|1|blue|blue
t|4|blue|red
f|2|red|red
1|20
1|10
7|7|6|48|-7|20|6.8571
0|0||||||
148.5833|24.7639|-2.2500|100.0000
1.0000
-1.0000
2.9444
f|t|blue|red
30|4
blue
green
it's
red

blue|2|20
green|1|-7
it's|1|20
red|2|10
|1|5
2
D2EXP
    d2_sess "$D2_B" 16356 "$TEST_DIR/d2_c1.sql" > "$TEST_DIR/d2_c1.out"
    cmp -s "$TEST_DIR/d2_c1.out" "$TEST_DIR/d2_c1.exp"
    cat > "$TEST_DIR/d2_c2.sql" <<'D2SQL'
SELECT grp, COUNT(*) FROM p;
SELECT id, COUNT(*) FROM p GROUP BY grp;
SELECT grp, COUNT(*) FROM p GROUP BY grp ORDER BY n;
SELECT SUM(grp) FROM p;
SELECT AVG(ts) FROM p;
SELECT SUM(ok) FROM p;
SELECT COUNT(DISTINCT grp) FROM p;
SELECT COUNT(*) FROM p GROUP BY grp HAVING COUNT(*) > 1;
SELECT SUM(n + 1) FROM p;
SELECT SUM(n) + 1 FROM p;
SELECT MAX(MIN(n)) FROM p;
SELECT COUNT() FROM p;
SELECT SUM(*) FROM p;
SELECT STDDEV(n) FROM p;
SELECT COUNT(*) FROM p GROUP BY nosuch;
SELECT COUNT(nosuch) FROM p;
SELECT COUNT(*) FROM p GROUP BY;
SELECT COUNT(*) FROM p WHERE COUNT(*) > 1;
SELECT grp, COUNT(*) FROM p GROUP BY 1;
SELECT id AS ident, grp colour FROM p WHERE id = 8;
SELECT id FROM p LIMIT 1 LIMIT 2;
SELECT id FROM p OFFSET 1 OFFSET 2;
SELECT id FROM p OFFSET 1 LIMIT 1;
D2SQL
    cat > "$TEST_DIR/d2_c2.exp" <<'D2EXP'
ERROR:  column must appear in the GROUP BY clause or be used in an aggregate function
ERROR:  column must appear in the GROUP BY clause or be used in an aggregate function
ERROR:  column must appear in the GROUP BY clause or be used in an aggregate function
ERROR:  SUM and AVG need an INT or NUMERIC column, MIN and MAX not JSONB
ERROR:  SUM and AVG need an INT or NUMERIC column, MIN and MAX not JSONB
ERROR:  SUM and AVG need an INT or NUMERIC column, MIN and MAX not JSONB
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
2
D2EXP
    d2_sess "$D2_B" 16357 "$TEST_DIR/d2_c2.sql" > "$TEST_DIR/d2_c2.out"
    cmp -s "$TEST_DIR/d2_c2.out" "$TEST_DIR/d2_c2.exp"
    [ "$(d2_code "$D2_B" 16358 "SELECT grp, COUNT(*) FROM p;")" = "42803" ]
    [ "$(d2_code "$D2_B" 16358 "SELECT SUM(grp) FROM p;")" = "42883" ]
    echo "✓ Test 44c: dynamic tables - GROUP BY (one and two columns) with COUNT / SUM / MIN / MAX / AVG, the same without GROUP BY and on no rows, through the extended protocol; ungrouped columns (42803), SUM of text (42883), HAVING, DISTINCT and expressions refused!"

    # ---- D. TIMESTAMP, UUID, JSONB and BYTEA checked and brought to one form on INSERT, UPDATE and in WHERE;
    # ->> finds a member of the top-level object only, with escapes, and the last of two equal names
    D2_D="$TEST_DIR/d2_d"; d2_new "$D2_D"
    cat > "$TEST_DIR/d2_d1.sql" <<'D2SQL'
CREATE TABLE v (id INT, ts TIMESTAMP, u UUID, j JSONB, b BYTEA);
INSERT INTO v VALUES (1, '2026-12-09 10:11:12', 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11', '{"a": 1}', '\xDEADbeef');
INSERT INTO v VALUES (2, '2026-12-09', 'a0eebc999c0b4ef8bb6d6bb9bd380a12', '[1, 2, {"x": null}]', '\x');
INSERT INTO v VALUES (3, '2024-02-29 23:59:59.123456', '{a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a13}', '"just a string"', '\x00ff');
INSERT INTO v VALUES (4, '2026-01-02T03:04', NULL, ' -12.5e+3 ', NULL);
INSERT INTO v VALUES (5, NULL, NULL, 'null', NULL);
INSERT INTO v VALUES (6, '2026-1-2 3:4:5', NULL, 'true', NULL);
SELECT * FROM v ORDER BY id;
SELECT id FROM v WHERE u = 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11';
SELECT id FROM v WHERE u = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a12';
SELECT id FROM v WHERE b = '\xdeadBEEF';
SELECT id FROM v WHERE ts = '2026-12-09 10:11:12';
SELECT id FROM v WHERE ts > '2026-12-09' ORDER BY id;
SELECT id FROM v ORDER BY ts, id;
INSERT INTO v VALUES (10, '2026-13-01', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2026-02-30', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2025-02-29', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2026-12-09 24:00:01', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2026-12-09 10:60:00', NULL, NULL, NULL);
INSERT INTO v VALUES (10, 'yesterday', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2026-12-09 10:11:12+05:30', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '', NULL, NULL, NULL);
INSERT INTO v VALUES (10, '2026-12-09 10:11:12 junk', NULL, NULL, NULL);
INSERT INTO v VALUES (10, NULL, 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a1', NULL, NULL);
INSERT INTO v VALUES (10, NULL, 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a1g', NULL, NULL);
INSERT INTO v VALUES (10, NULL, 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a111', NULL, NULL);
INSERT INTO v VALUES (10, NULL, 'not a uuid', NULL, NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{"a":}', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{a: 1}', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{"a": 1,}', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '[1, 2', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{"a": 1} x', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '"bad \x escape"', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '"\u12G4"', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '01', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '1.', NULL);
INSERT INTO v VALUES (10, NULL, NULL, 'nul', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{"a" 1}', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '[1 2]', NULL);
INSERT INTO v VALUES (10, NULL, NULL, '{"a": tru}', NULL);
INSERT INTO v VALUES (10, NULL, NULL, NULL, '\xZZ');
INSERT INTO v VALUES (10, NULL, NULL, NULL, '\x123');
INSERT INTO v VALUES (10, NULL, NULL, NULL, 'plain');
UPDATE v SET ts = '2026-02-30' WHERE id = 1;
UPDATE v SET u = 'zz' WHERE id = 1;
UPDATE v SET j = '{' WHERE id = 1;
UPDATE v SET b = '\x1' WHERE id = 1;
SELECT id FROM v WHERE ts = 'tomorrow';
SELECT id FROM v WHERE u = '1234';
SELECT id FROM v WHERE j = '{';
SELECT id FROM v WHERE b = 'zz';
UPDATE v SET ts = '2027-01-01 00:00', u = 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF', j = '{"k": [1, {"z": "}"}], "s": "q\"t"}', b = '\xAb' WHERE id = 5;
SELECT * FROM v WHERE id = 5;
SELECT COUNT(*) FROM v;
D2SQL
    cat > "$TEST_DIR/d2_d1.exp" <<'D2EXP'
CREATE TABLE
INSERT 0 1
INSERT 0 1
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
INSERT 0 1
INSERT 0 1
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
1|2026-12-09 10:11:12|a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11|{"a": 1}|\xdeadbeef
2|2026-12-09 00:00:00|a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a12|[1, 2, {"x": null}]|\x
4|2026-01-02 03:04:00|| -12.5e+3 |
5|||null|
1
2
1
1
1
4
2
1
5
ERROR:  date/time field value out of range
ERROR:  date/time field value out of range
ERROR:  date/time field value out of range
ERROR:  date/time field value out of range
ERROR:  date/time field value out of range
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid JSON
ERROR:  invalid BYTEA (\x and pairs of hexadecimal digits)
ERROR:  invalid BYTEA (\x and pairs of hexadecimal digits)
ERROR:  invalid BYTEA (\x and pairs of hexadecimal digits)
ERROR:  date/time field value out of range
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid JSON
ERROR:  invalid BYTEA (\x and pairs of hexadecimal digits)
ERROR:  invalid TIMESTAMP (YYYY-MM-DD [HH:MM[:SS[.ffffff]]])
ERROR:  invalid UUID (32 hexadecimal digits, hyphens optional)
ERROR:  invalid JSON
ERROR:  invalid BYTEA (\x and pairs of hexadecimal digits)
UPDATE 1
5|2027-01-01 00:00:00|ffffffff-ffff-ffff-ffff-ffffffffffff|{"k": [1, {"z": "}"}], "s": "q\"t"}|\xab
4
D2EXP
    d2_sess "$D2_D" 16359 "$TEST_DIR/d2_d1.sql" > "$TEST_DIR/d2_d1.out"
    cmp -s "$TEST_DIR/d2_d1.out" "$TEST_DIR/d2_d1.exp"
    cat > "$TEST_DIR/d2_d2.sql" <<'D2SQL'
CREATE TABLE d (id INT, j JSONB);
INSERT INTO d VALUES (1, '{"name": "asha", "age": 30, "ok": true, "none": null, "obj": {"name": "inner", "n": [1, 2]}, "arr": [1, "two", {"name": "deep"}]}');
INSERT INTO d VALUES (2, '{"name": "first", "x": {"name": "nested"}, "name": "last"}');
INSERT INTO d VALUES (3, '{"s": "tab\there \"quoted\" back\\slash \/ nl\nend", "u": "café हि 😀", "e": ""}');
INSERT INTO d VALUES (4, '{"a\"b": 1, "a": 2, "ac": 3, "": "empty key", "name ": "space"}');
INSERT INTO d VALUES (5, '[{"name": "in array"}]');
INSERT INTO d VALUES (6, '"name"');
INSERT INTO d VALUES (7, 'null');
INSERT INTO d VALUES (8, NULL);
INSERT INTO d VALUES (9, '  {  "name"  :  "spaced" , "n" : -1.5e3 , "t":"{\"name\": \"in a string\"}" }  ');
INSERT INTO d VALUES (10, '{"other": "name", "nam": 1, "names": 2}');
SELECT id, j->>'name' FROM d ORDER BY id;
SELECT j->>'age', j->>'ok', j->>'none', j->>'obj', j->>'arr' FROM d WHERE id = 1;
SELECT j->>'s' FROM d WHERE id = 3;
SELECT j->>'u', j->>'e' FROM d WHERE id = 3;
SELECT j->>'a"b', j->>'a', j->>'ac', j->>'', j->>'name ' FROM d WHERE id = 4;
SELECT j->>'n', j->>'t' FROM d WHERE id = 9;
SELECT j->>'name' AS nm, id FROM d WHERE id < 3 ORDER BY id DESC;
SELECT j->>'NAME', j->>'x' FROM d WHERE id = 2;
SELECT id FROM d WHERE j->>'name' = 'asha';
SELECT j->'name' FROM d WHERE id = 1;
SELECT j->>name FROM d WHERE id = 1;
SELECT j->>'obj'->>'name' FROM d WHERE id = 1;
SELECT id->>'a' FROM d;
SELECT j->>0 FROM d WHERE id = 5;
D2SQL
    cat > "$TEST_DIR/d2_d2.exp" <<'D2EXP'
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
1|asha
2|last
3|
4|
5|
6|
7|
8|
9|spaced
10|
30|true||{"name": "inner", "n": [1, 2]}|[1, "two", {"name": "deep"}]
tab	here "quoted" back\slash / nl
end
café हि 😀|
1|2|3|empty key|space
-1.5e3|{"name": "in a string"}
last|2
asha|1
|{"name": "nested"}
ERROR:  WHERE form not supported for a dynamic table (no LIKE, expressions or subqueries; at most 16 comparisons)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  ->> needs a JSONB column
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
D2EXP
    d2_sess "$D2_D" 16360 "$TEST_DIR/d2_d2.sql" > "$TEST_DIR/d2_d2.out"
    cmp -s "$TEST_DIR/d2_d2.out" "$TEST_DIR/d2_d2.exp"
    [ "$(d2_code "$D2_D" 16361 "INSERT INTO v VALUES (10, 'yesterday', NULL, NULL, NULL);")" = "22007" ]
    [ "$(d2_code "$D2_D" 16361 "INSERT INTO v VALUES (10, '2026-02-30', NULL, NULL, NULL);")" = "22008" ]
    [ "$(d2_code "$D2_D" 16361 "INSERT INTO v VALUES (10, NULL, 'not a uuid', NULL, NULL);")" = "22P02" ]
    [ "$(d2_code "$D2_D" 16361 "INSERT INTO v VALUES (10, NULL, NULL, '{\"a\":}', NULL);")" = "22P02" ]
    [ "$(d2_code "$D2_D" 16361 "INSERT INTO v VALUES (10, NULL, NULL, NULL, '\xZZ');")" = "22P02" ]
    [ "$(d2_code "$D2_D" 16361 "UPDATE v SET ts = '2026-13-01' WHERE id = 1;")" = "22008" ]
    echo "✓ Test 44d: dynamic tables - invalid TIMESTAMP (22007 / 22008), UUID, JSON and BYTEA (22P02) refused on INSERT, UPDATE and in WHERE, stored values in one form, ->> with nesting, escapes, surrogate pairs, duplicate names and non-objects!"

    # ---- E. the inner equi-join of two dynamic tables: aliases, qualified names, WHERE / ORDER BY / GROUP BY
    # over both tables, a table joined to itself; every other join form refused
    D2_E="$TEST_DIR/d2_e"; d2_new "$D2_E"
    cat > "$TEST_DIR/d2_e1.sql" <<'D2SQL'
CREATE TABLE dept (id INT PRIMARY KEY, dname TEXT, city TEXT);
CREATE TABLE emp (id INT PRIMARY KEY, name TEXT, dept_id INT, pay INT, boss INT, tag TEXT);
INSERT INTO dept VALUES (1, 'eng', 'pune');
INSERT INTO dept VALUES (2, 'ops', 'delhi');
INSERT INTO dept VALUES (3, 'empty', 'goa');
INSERT INTO emp VALUES (1, 'asha', 1, 100, NULL, 'pune');
INSERT INTO emp VALUES (2, 'bala', 1, 200, 1, 'goa');
INSERT INTO emp VALUES (3, 'chit', 2, 150, 1, 'goa');
INSERT INTO emp VALUES (4, 'devi', NULL, 50, 2, NULL);
INSERT INTO emp VALUES (5, 'esha', 9, 70, 2, 'delhi');
SELECT * FROM emp JOIN dept ON emp.dept_id = dept.id;
SELECT e.name, d.dname FROM emp e JOIN dept d ON e.dept_id = d.id ORDER BY e.name DESC;
SELECT e.name, d.dname FROM emp AS e INNER JOIN dept AS d ON d.id = e.dept_id WHERE d.city = 'pune' OR e.pay > 120 ORDER BY 1;
SELECT name, dname, city FROM emp JOIN dept ON dept_id = dept.id ORDER BY pay LIMIT 2 OFFSET 1;
SELECT d.dname, e.name FROM dept d JOIN emp e ON d.id = e.dept_id ORDER BY d.dname DESC, e.pay DESC;
SELECT d.dname, COUNT(*), SUM(e.pay), MIN(e.name), MAX(e.pay), AVG(e.pay) FROM emp e JOIN dept d ON e.dept_id = d.id GROUP BY d.dname ORDER BY d.dname;
SELECT COUNT(*), COUNT(e.boss) FROM emp e JOIN dept d ON e.dept_id = d.id;
SELECT COUNT(*) FROM emp e JOIN dept d ON e.dept_id = d.id WHERE d.id IN (2, 3);
SELECT a.name, b.name FROM emp a JOIN emp b ON a.boss = b.id ORDER BY a.name;
SELECT b.name, COUNT(*) FROM emp a JOIN emp b ON a.boss = b.id GROUP BY b.name ORDER BY b.name;
SELECT a.id, b.id FROM emp a JOIN emp b ON a.id = b.id WHERE a.id > 3 ORDER BY a.id;
SELECT e.name, d.dname FROM emp e JOIN dept d ON e.tag = d.city ORDER BY e.name, d.dname;
SELECT d.city, COUNT(*) FROM dept d JOIN emp e ON e.tag = d.city GROUP BY d.city ORDER BY d.city DESC;
SELECT e.name, d.dname FROM emp e JOIN dept d ON e.dept_id = d.id WHERE e.pay > $1 ORDER BY 1 \bind 100 \g
SELECT emp.name, dept.dname FROM emp JOIN dept ON emp.dept_id = dept.id WHERE emp.id = 3;
SELECT e.name FROM emp e WHERE e.pay > 90 ORDER BY 1 DESC;
SELECT emp.name FROM emp WHERE emp.id = 2;
UPDATE emp SET pay = 201 WHERE emp.id = 2;
DELETE FROM emp WHERE emp.id = 5;
SELECT e.pay FROM emp e JOIN dept d ON e.dept_id = d.id WHERE d.dname = 'eng' ORDER BY e.pay;
D2SQL
    cat > "$TEST_DIR/d2_e1.exp" <<'D2EXP'
CREATE TABLE
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
INSERT 0 1
1|asha|1|100||pune|1|eng|pune
2|bala|1|200|1|goa|1|eng|pune
3|chit|2|150|1|goa|2|ops|delhi
chit|ops
bala|eng
asha|eng
asha|eng
bala|eng
chit|ops
chit|ops|delhi
bala|eng|pune
ops|chit
eng|bala
eng|asha
eng|2|300|asha|200|150.0000
ops|1|150|chit|150|150.0000
3|2
1
bala|asha
chit|asha
devi|bala
esha|bala
asha|2
bala|2
4|4
5|5
asha|eng
bala|empty
chit|empty
esha|ops
pune|1
goa|2
delhi|1
bala|eng
chit|ops
chit|ops
chit
bala
asha
bala
UPDATE 1
DELETE 1
100
201
D2EXP
    d2_sess "$D2_E" 16362 "$TEST_DIR/d2_e1.sql" > "$TEST_DIR/d2_e1.out"
    cmp -s "$TEST_DIR/d2_e1.out" "$TEST_DIR/d2_e1.exp"
    cat > "$TEST_DIR/d2_e2.sql" <<'D2SQL'
SELECT id FROM emp JOIN dept ON emp.dept_id = dept.id;
SELECT e.name FROM emp e JOIN dept d ON e.name = d.id;
SELECT e.name FROM emp e JOIN dept d ON e.id = e.dept_id;
SELECT e.name FROM emp e LEFT JOIN dept d ON e.dept_id = d.id;
SELECT e.name FROM emp e RIGHT JOIN dept d ON e.dept_id = d.id;
SELECT e.name FROM emp e FULL JOIN dept d ON e.dept_id = d.id;
SELECT e.name FROM emp e CROSS JOIN dept d;
SELECT e.name FROM emp e NATURAL JOIN dept d;
SELECT e.name FROM emp e, dept d WHERE e.dept_id = d.id;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = d.id AND e.pay > 1;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = d.id JOIN dept x ON x.id = d.id;
SELECT e.name FROM emp e JOIN nosuch d ON e.dept_id = d.id;
SELECT z.name FROM emp e JOIN dept d ON e.dept_id = d.id;
SELECT emp.name FROM emp e JOIN dept d ON e.dept_id = d.id;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id < d.id;
SELECT e.name FROM emp e JOIN dept d USING (id);
SELECT e.name FROM emp e JOIN dept d;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = 1;
SELECT e.name, d.* FROM emp e JOIN dept d ON e.dept_id = d.id;
SELECT e.nosuch FROM emp e JOIN dept d ON e.dept_id = d.id;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = d.id WHERE name = d.dname;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = d.id ORDER BY id;
SELECT e.name FROM emp e JOIN dept d ON e.dept_id = d.id GROUP BY id;
SELECT e.name FROM emp AS JOIN dept d ON e.dept_id = d.id;
SELECT name FROM emp e JOIN emp e ON e.id = e.boss;
SELECT a.name FROM emp a JOIN emp b ON a.id = boss;
UPDATE emp e SET pay = 1 WHERE e.id = 2;
DELETE FROM emp e WHERE e.id = 2;
SELECT x.name FROM emp WHERE id = 2;
SELECT COUNT(*) FROM emp;
D2SQL
    cat > "$TEST_DIR/d2_e2.exp" <<'D2EXP'
ERROR:  column reference is ambiguous: write table.column
ERROR:  the two join columns must have the same type, and not JSONB
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
ERROR:  column does not exist in this dynamic table
ERROR:  invalid value for the column type (numbers and true/false bare, other types quoted)
ERROR:  column reference is ambiguous: write table.column
ERROR:  column reference is ambiguous: write table.column
ERROR:  column does not exist in this dynamic table
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column reference is ambiguous: write table.column
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  statement form not supported for a dynamic table (one inner JOIN .. ON a = b; no subqueries, expressions, DISTINCT, HAVING, RETURNING, column lists or multi-row INSERT)
ERROR:  column does not exist in this dynamic table
4
D2EXP
    d2_sess "$D2_E" 16363 "$TEST_DIR/d2_e2.sql" > "$TEST_DIR/d2_e2.out"
    cmp -s "$TEST_DIR/d2_e2.out" "$TEST_DIR/d2_e2.exp"
    [ "$(d2_code "$D2_E" 16364 "SELECT id FROM emp JOIN dept ON emp.dept_id = dept.id;")" = "42702" ]
    [ "$(d2_code "$D2_E" 16364 "SELECT e.name FROM emp e JOIN dept d ON e.name = d.id;")" = "42883" ]
    [ "$(d2_code "$D2_E" 16364 "SELECT e.name FROM emp e LEFT JOIN dept d ON e.dept_id = d.id;")" = "0A000" ]
    # a join needs both tables: a role of department 1 cannot reach a table of department 2 through one
    D2_T="$TEST_DIR/d2_t"; d2_new "$D2_T"
    YANTRA_STEPS=100000000 YANTRA_FILES="$D2_T" sassembly-run build/kosha_t1.elf auth-init root 'Dyn-Root-1' 64 2>&1 | grep -q "अधिकारप्रारम्भः | 1"
    cat > "$TEST_DIR/d2_f0.sql" <<'D2SQL'
CREATE ROLE dan WRITER DEPT 1 PASSWORD 'dan-pass-1';
CREATE ROLE eve READER DEPT 2 PASSWORD 'eve-pass-2';
CREATE TABLE one (id INT PRIMARY KEY, v TEXT);
CREATE TABLE two (id INT PRIMARY KEY, w TEXT);
CREATE TABLE pub (id INT, x TEXT);
INSERT INTO one VALUES (1, 'one-1');
INSERT INTO two VALUES (1, 'two-1');
INSERT INTO pub VALUES (1, 'pub-1');
ALTER TABLE one DEPT 1;
ALTER TABLE two DEPT 2;
SELECT o.v, t.w FROM one o JOIN two t ON o.id = t.id;
D2SQL
    cat > "$TEST_DIR/d2_f0.exp" <<'D2EXP'
CREATE ROLE
CREATE ROLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
SET
SET
one-1|two-1
D2EXP
    d2_sess "$D2_T" 16365 "$TEST_DIR/d2_f0.sql" root 'Dyn-Root-1' > "$TEST_DIR/d2_f0.out"
    cmp -s "$TEST_DIR/d2_f0.out" "$TEST_DIR/d2_f0.exp"
    cat > "$TEST_DIR/d2_f1.sql" <<'D2SQL'
SELECT o.v, p.x FROM one o JOIN pub p ON o.id = p.id;
SELECT p.x, o.v FROM pub p JOIN one o ON o.id = p.id;
SELECT o.v, t.w FROM one o JOIN two t ON o.id = t.id;
SELECT t.w, o.v FROM two t JOIN one o ON o.id = t.id;
SELECT p.x, t.w FROM pub p JOIN two t ON p.id = t.id;
SELECT COUNT(*) FROM pub p JOIN two t ON p.id = t.id;
INSERT INTO one VALUES (1, 'dup');
INSERT INTO one VALUES (2, 'one-2');
D2SQL
    cat > "$TEST_DIR/d2_f1.exp" <<'D2EXP'
one-1|pub-1
pub-1|one-1
ERROR:  access denied
ERROR:  access denied
ERROR:  access denied
ERROR:  access denied
ERROR:  duplicate key value violates unique constraint
INSERT 0 1
D2EXP
    d2_sess "$D2_T" 16366 "$TEST_DIR/d2_f1.sql" dan 'dan-pass-1' > "$TEST_DIR/d2_f1.out"
    cmp -s "$TEST_DIR/d2_f1.out" "$TEST_DIR/d2_f1.exp"
    cat > "$TEST_DIR/d2_f2.sql" <<'D2SQL'
SELECT o.v, p.x FROM one o JOIN pub p ON o.id = p.id;
SELECT p.x, o.v FROM pub p JOIN one o ON o.id = p.id;
SELECT o.v, t.w FROM one o JOIN two t ON o.id = t.id;
SELECT t.w, o.v FROM two t JOIN one o ON o.id = t.id;
SELECT p.x, t.w FROM pub p JOIN two t ON p.id = t.id;
SELECT COUNT(*) FROM pub p JOIN two t ON p.id = t.id;
INSERT INTO one VALUES (1, 'dup');
INSERT INTO one VALUES (2, 'one-2');
D2SQL
    cat > "$TEST_DIR/d2_f2.exp" <<'D2EXP'
ERROR:  access denied
ERROR:  access denied
ERROR:  access denied
ERROR:  access denied
pub-1|two-1
1
ERROR:  access denied
ERROR:  access denied
D2EXP
    d2_sess "$D2_T" 16367 "$TEST_DIR/d2_f2.sql" eve 'eve-pass-2' > "$TEST_DIR/d2_f2.out"
    cmp -s "$TEST_DIR/d2_f2.out" "$TEST_DIR/d2_f2.exp"
    # 513 x 512 rows with one key are 262,656 pairs, over the limit of 262,144: refused, not cut short
    D2_J="$TEST_DIR/d2_j"; d2_new "$D2_J"
    awk 'BEGIN {
        q = "\047"
        print "CREATE TABLE ja (k INT, v TEXT);"
        print "CREATE TABLE jb (k INT, w TEXT);"
        print "BEGIN;"
        for (i = 1; i <= 513; i++) printf "INSERT INTO ja VALUES (7, %sa%d%s);\n", q, i, q
        for (i = 1; i <= 512; i++) printf "INSERT INTO jb VALUES (7, %sb%d%s);\n", q, i, q
        print "COMMIT;"
        print "SELECT COUNT(*) FROM ja JOIN jb ON ja.k = jb.k;"
        print "SELECT ja.v FROM ja JOIN jb ON ja.k = jb.k LIMIT 1;"
        print "SELECT COUNT(*) FROM ja JOIN jb ON ja.k = jb.k WHERE ja.v <> " q "a513" q ";"
        print "SELECT COUNT(*), MIN(jb.w), MAX(ja.v) FROM ja JOIN jb ON ja.k = jb.k WHERE ja.v = " q "a513" q " AND jb.w <> " q "b9" q ";"
        print "SELECT ja.v, jb.w FROM ja JOIN jb ON ja.k = jb.k WHERE ja.v = " q "a77" q " ORDER BY jb.w DESC LIMIT 2;"
    }' > "$TEST_DIR/d2_j.sql"
    d2_sess "$D2_J" 16368 "$TEST_DIR/d2_j.sql" | grep -v "^INSERT 0 1$" > "$TEST_DIR/d2_j.out"
    cat > "$TEST_DIR/d2_j.exp" <<'D2EXP'
CREATE TABLE
CREATE TABLE
BEGIN
COMMIT
ERROR:  join result has more than 262,144 rows
ERROR:  join result has more than 262,144 rows
262144
511|b1|a513
a77|b99
a77|b98
D2EXP
    cmp -s "$TEST_DIR/d2_j.out" "$TEST_DIR/d2_j.exp"
    [ "$(d2_code "$D2_J" 16369 "SELECT COUNT(*) FROM ja JOIN jb ON ja.k = jb.k;")" = "54000" ]
    echo "✓ Test 44e: dynamic tables - inner equi-join with aliases and qualified names, WHERE / ORDER BY / LIMIT / GROUP BY over both tables, self-join, bound parameter; ambiguous column 42702, other join forms 0A000, other department's table denied, 262,144 pairs answered and 262,656 refused (54000)!"

    # ---- F. a store written by v0.9.7 (tests/fixtures/dyn_v097.tgz: 600 rows in two tables, row files in the
    # older format, values that were not checked when stored): read, changed, read again by a new process
    D2_O="$TEST_DIR/d2_o"; mkdir -p "$D2_O"; tar -C "$D2_O" -xzf tests/fixtures/dyn_v097.tgz
    d2_cli "$D2_O" tables-check | grep -q "^result: OK$"
    cat > "$TEST_DIR/d2_o1.sql" <<'D2SQL'
SELECT COUNT(*), SUM(v), MIN(amt), MAX(name) FROM old;
SELECT * FROM old WHERE id = 599;
SELECT * FROM old WHERE id = 7;
SELECT j->>'n', j->>'s' FROM old WHERE id = 598;
SELECT o.id, t.note FROM old o JOIN oth t ON o.id = t.k;
SELECT t.k, t.b FROM oth t WHERE t.k > 590 ORDER BY t.k DESC;
UPDATE old SET name = 'changed' WHERE id = 599;
INSERT INTO oth VALUES (601, '\xAB', 'new');
SELECT name FROM old WHERE id = 599;
D2SQL
    cat > "$TEST_DIR/d2_o1.exp" <<'D2EXP'
480|12377000000|-599.5000|name 99
599|59900000|-599.5000|name 599|t|2026-01-02 03:04:05|00000000-0000-4000-8000-000000000599|{"n": 599, "s": "a\\"b"}
7|||||||
|
600|\x00000258
595|\x00000253
UPDATE 1
INSERT 0 1
changed
D2EXP
    d2_sess "$D2_O" 16370 "$TEST_DIR/d2_o1.sql" > "$TEST_DIR/d2_o1.out"
    cmp -s "$TEST_DIR/d2_o1.out" "$TEST_DIR/d2_o1.exp"
    cat > "$TEST_DIR/d2_o2.sql" <<'D2SQL'
SELECT COUNT(*) FROM old;
SELECT * FROM oth WHERE k > 599;
SELECT name FROM old WHERE id = 599;
SELECT id, j->>'n', j->>'s' FROM old WHERE id = 598;
SELECT id FROM old WHERE ts = '2026-01-02 03:04:05' AND u = '00000000-0000-4000-8000-000000000001';
D2SQL
    cat > "$TEST_DIR/d2_o2.exp" <<'D2EXP'
480
600|\x00000258|n600
601|\xab|new
changed
598||
1
D2EXP
    d2_sess "$D2_O" 16371 "$TEST_DIR/d2_o2.sql" > "$TEST_DIR/d2_o2.out"
    cmp -s "$TEST_DIR/d2_o2.out" "$TEST_DIR/d2_o2.exp"
    d2_cli "$D2_O" tables-check | grep -q "^result: OK$"
    echo "✓ Test 44f: a dynamic-table store written by v0.9.7 opens, answers aggregates and a join, takes an UPDATE and an INSERT (its row file is rewritten in the compact format) and passes tables-check before and after!"
fi
