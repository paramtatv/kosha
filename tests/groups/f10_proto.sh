# Test group "f10_proto" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 19690-19699).
# v0.9.10, the extended protocol and table t:
#  1. a Describe of a statement is answered from the statement's words without running it (the audit log
#     gains no record from psql \gdesc of a refused SELECT); every SELECT kind: table t, joins, aggregates,
#     current_user, pg_tables, pg_roles, SELECT <n>, SELECT $1, vectors, cypher()
#  2. ParameterDescription carries the real count and types (from Parse, from a cast, from name = $n, else 25)
#  3. casts ::double precision ::varchar(n) ::jsonb ::timestamp ::uuid ::bytea; ::date and ::text[] refused
#  4. an untyped parameter of `name = $n` is text (UPDATE t SET name = $1 with 12345)
#  5. a leading '+' of an integer, and the ranges of smallint / integer / bigint (22P02 / 22003)
#  6. psql \gdesc with 15 columns, E'..' names, smallint / double precision / character varying ... named
#  7. table t: JOIN with GROUP BY, aggregates and ORDER BY (a row without its department is no row)
#  8. pgbench -M extended and -M prepared through kosha-front --sessions (an untyped name parameter)
# The client is tools/proto/ext_client.py.
F10_DIR="$TEST_DIR/f10_live"
mkdir -p "$F10_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$F10_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
# f10_serve <dir> <port>: one server process on <port> for one client (sets F10_PID)
f10_serve() {
    : > "$TEST_DIR/f10_$2.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$TEST_DIR/f10.log" --listen "127.0.0.1:$2" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/f10_$2.err" &
    F10_PID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/f10_$2.err" 2>/dev/null && break; sleep 0.05; done
}

# --- the raw client
cat > "$TEST_DIR/f10.txt" <<'F10_EOF'
SHOWALL
Q INSERT INTO vecs VALUES (901, '[1, 2, 3, 4]');
PARSE ["", "SELECT current_user"]
DESC S
S
PARSE ["", "SELECT * FROM pg_tables"]
DESC S
S
PARSE ["", "SELECT * FROM pg_roles"]
DESC S
S
PARSE ["", "SELECT 42"]
DESC S
S
PARSE ["", "SELECT $1"]
DESC S
S
PARSE ["", "SELECT id FROM vecs ORDER BY emb <-> '[1, 2, 3, 4]' LIMIT 1"]
DESC S
S
PARSE ["", "SELECT * FROM cypher('MATCH (a {id: 1})-[*1..2]->(b) RETURN b')"]
DESC S
S
PARSE ["", "SELECT val2, COUNT(*) FROM t JOIN depts d ON t.val2 = d.id GROUP BY val2"]
DESC S
S
PARSE ["", "SELECT * FROM t JOIN depts d ON t.val2 = d.id WHERE val1 > $1 ORDER BY val1 DESC LIMIT 2", 23]
DESC S
S
PARSE ["", "SELECT id, val1 FROM t WHERE val1 > $1::int8"]
DESC S
S
PARSE ["", "UPDATE t SET name = $1 WHERE id = $2"]
DESC S
S
PARSE ["", "SELECT '$5' || $3 FROM t WHERE id = $1"]
DESC S
S
XTS [["UPDATE t SET name = $1 WHERE id = $2", 25, 23], "x", "101"]
XTS ["SELECT id FROM t WHERE id = $1::smallint", "+102"]
XS ["UPDATE t SET name = $1 WHERE id = $2", "12345", "103"]
Q SELECT id, name FROM t WHERE id = 103;
XS [["SELECT id FROM t WHERE id = $1", 23], "+101"]
XS [["SELECT id FROM t WHERE id = $1", 23], "+-101"]
XS [["SELECT id FROM t WHERE id = $1", 23], "2147483648"]
XS [["SELECT id FROM t WHERE id = $1", 23], "-2147483649"]
XS [["SELECT id FROM t WHERE id = $1", 21], "40000"]
XS [["SELECT id FROM t WHERE id = $1", 20], "9223372036854775808"]
XS [["SELECT id FROM t WHERE id = $1", 20], "00000000000000000000101"]
XS ["SELECT id FROM t WHERE id = $1", "+102"]
Q SELECT id FROM t WHERE id = '101'::double precision;
Q SELECT id FROM t WHERE id = '+101'::int;
Q SELECT id FROM t WHERE id = '99999'::smallint;
Q SELECT id FROM t WHERE id = 'q'::int8;
Q CREATE TABLE f10ty (id INT, j JSONB, ts TIMESTAMP, u UUID, b BYTEA, v TEXT);
Q INSERT INTO f10ty VALUES (1, '{"a":1}'::jsonb, '2024-01-02 03:04:05'::timestamp, 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid, '\x0102'::bytea, 'abc'::varchar(10));
Q INSERT INTO f10ty VALUES (2, NULL, NULL, NULL, NULL, 'x'::character varying(4));
Q INSERT INTO f10ty VALUES (3, NULL, NULL, NULL, NULL, '2024-01-01'::date);
Q SELECT v FROM f10ty WHERE v = 'x'::text[];
Q SELECT * FROM f10ty;
Q INSERT INTO t VALUES (900, 5, 99);
XDS ["SELECT val2, COUNT(*) FROM t JOIN depts d ON t.val2 = d.id GROUP BY val2"]
XDS ["SELECT val2, SUM(val1) FROM t JOIN depts d ON t.val2 = d.id GROUP BY val2 HAVING COUNT(*) > 1"]
XDS ["SELECT COUNT(*), SUM(val1), MIN(val1), MAX(val1) FROM t JOIN depts d ON t.val2 = d.id"]
Q SELECT COUNT(*), SUM(val1) FROM t;
XDS ["SELECT * FROM t JOIN depts d ON t.val2 = d.id WHERE val1 > $1 ORDER BY val1 DESC LIMIT 2", "+100"]
XDS ["SELECT t.id, d.budget FROM t JOIN depts d ON t.val2 = d.id ORDER BY val1 DESC"]
F10_EOF
f10_serve "$F10_DIR" 19690
python3 tools/proto/ext_client.py 127.0.0.1 19690 "$TEST_DIR/f10.txt" > "$TEST_DIR/f10.out" 2>&1 || true
wait "$F10_PID" || true
cat > "$TEST_DIR/f10.exp" <<'F10_EOF'
tag INSERT 0 1
ready I
params 0
desc user
ready I
params 0
desc tablename|cols|rows
ready I
params 0
desc id|dist
ready I
params 0
desc ?column?
ready I
params 1 25
desc ?column?
ready I
params 0
desc id|dist
ready I
params 0
desc vid|hops|val
ready I
params 0
desc val2|count
ready I
params 1 23
desc id|val1|dept_id|budget
ready I
params 1 20
desc id|val1
ready I
params 2 25,25
nodata
ready I
params 3 25,25,25
nodata
ready I
params 2 25,23
nodata
tag UPDATE 1
ready I
params 1 21
desc id
row 102
tag SELECT 1
ready I
tag UPDATE 1
ready I
desc id|name
row 103|12345
tag SELECT 1
ready I
row 101
tag SELECT 1
ready I
err 22P02 invalid input syntax for type integer
ready I
err 22003 integer out of range
ready I
err 22003 integer out of range
ready I
err 22003 smallint out of range
ready I
err 22003 bigint out of range
ready I
row 101
tag SELECT 1
ready I
row 102
tag SELECT 1
ready I
desc id
row 101
tag SELECT 1
ready I
desc id
row 101
tag SELECT 1
ready I
err 22003 smallint out of range
ready I
err 22P02 invalid input syntax for type bigint
ready I
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
err 0A000 cast to type date is not supported
ready I
err 0A000 cast to type text[] is not supported
ready I
desc id|j|ts|u|b|v
row 1|{"a":1}|2024-01-02 03:04:05|a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11|\x0102|abc
row 2|NULL|NULL|NULL|NULL|x
tag SELECT 2
ready I
tag INSERT 0 1
ready I
desc val2|count
row 1|2
row 2|1
tag SELECT 2
ready I
desc val2|sum
row 1|51500
tag SELECT 1
ready I
desc count|sum|min|max
row 3|75500|24000|26500
tag SELECT 1
ready I
desc count|sum
row 4|75505
tag SELECT 1
ready I
desc id|val1|dept_id|budget
row 102|26500|1|100000
row 101|25000|1|100000
tag SELECT 2
ready I
desc id|budget
row 102|100000
row 101|100000
row 103|80000
tag SELECT 3
ready I
F10_EOF
diff "$TEST_DIR/f10.exp" "$TEST_DIR/f10.out" > "$TEST_DIR/f10.diff"

# --- psql: \gdesc of 15 columns (the VALUES query is longer than 512 octets), of a join, E'..' names and the
#     type names of smallint, double precision, character varying, character, name and real; \bind
cat > "$TEST_DIR/f10.sql" <<'F10_EOF'
SELECT id, val1, val2, id, val1, val2, id, val1, val2, id, val1, val2, id, val1, val2 FROM t WHERE id = 101 \gdesc
SELECT t.id, d.budget FROM t JOIN depts d ON t.val2 = d.id ORDER BY val1 DESC \gdesc
SELECT name AS "Column", pg_catalog.format_type(tp, tpm) AS "Type" FROM (VALUES ('s', '21'::pg_catalog.oid, -1), ('d', '701'::pg_catalog.oid, -1), ('v', '1043'::pg_catalog.oid, -1), ('c', '1042'::pg_catalog.oid, -1), ('n', '19'::pg_catalog.oid, -1), ('r', '700'::pg_catalog.oid, -1), (E'a\\b''q', '23'::pg_catalog.oid, -1)) s(name, tp, tpm);
UPDATE t SET name = $1 WHERE id = $2 \bind 4242 102 \g
SELECT id, name FROM t WHERE id = $1 \bind '+102' \g
F10_EOF
f10_serve "$F10_DIR" 19691
"$PG_BIN/psql" "host=127.0.0.1 port=19691 user=x dbname=kosha sslmode=disable" -At -F'|' -f "$TEST_DIR/f10.sql" > "$TEST_DIR/f10_psql.out" 2>&1 || true
wait "$F10_PID" || true
{ for _ in 1 2 3 4 5; do printf 'id|bigint\nval1|bigint\nval2|bigint\n'; done
  printf 'id|bigint\nbudget|bigint\n'
  printf 's|smallint\nd|double precision\nv|character varying\nc|character\nn|name\nr|real\n'
  printf "a\\\\b'q|integer\n"
  printf 'UPDATE 1\n102|4242\n'; } > "$TEST_DIR/f10_psql.exp"
diff "$TEST_DIR/f10_psql.exp" "$TEST_DIR/f10_psql.out" > "$TEST_DIR/f10_psql.diff"

# --- a Describe runs nothing: psql \gdesc of a SELECT the role may not run writes no audit record (v0.9.9
#     ran the statement once to learn its columns: one refusal more than the client asked for)
F10_AU="$TEST_DIR/f10_audit"
mkdir -p "$F10_AU"
YANTRA_STEPS=20000000 YANTRA_FILES="$F10_AU" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
YANTRA_STEPS=1000000000 YANTRA_FILES="$F10_AU" sassembly-run build/kosha_t1.elf auth-init root 'F10-Root-1' 64 >/dev/null 2>&1
# f10_as <port> <user> <password> <sql file> <out file>
f10_as() {
    f10_serve "$F10_AU" "$1"
    PGPASSWORD="$3" "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=$2 dbname=kosha sslmode=disable" -At -F'|' -f "$4" > "$5" 2>&1 || true
    wait "$F10_PID" || true
}
printf "CREATE ROLE fdan WRITER DEPT 1 PASSWORD 'fdan-pass-1';\nCREATE TABLE fled (id INT, amt INT);\nINSERT INTO fled VALUES (650, 7);\nALTER TABLE fled DEPT 2;\n" > "$TEST_DIR/f10_a1.sql"
printf 'SELECT * FROM pg_audit_log;\n' > "$TEST_DIR/f10_a2.sql"
printf 'SELECT * FROM fled WHERE id = 650 \\gdesc\nSELECT * FROM pg_tables \\gdesc\n' > "$TEST_DIR/f10_a3.sql"
printf 'SELECT * FROM fled WHERE id = 650;\n' > "$TEST_DIR/f10_a4.sql"
f10_as 19692 root F10-Root-1 "$TEST_DIR/f10_a1.sql" "$TEST_DIR/f10_a1.out"
grep -qx "SET" "$TEST_DIR/f10_a1.out"
f10_as 19693 fdan fdan-pass-1 "$TEST_DIR/f10_a3.sql" "$TEST_DIR/f10_a3.out"
grep -qx "tablename|text" "$TEST_DIR/f10_a3.out"
f10_as 19694 root F10-Root-1 "$TEST_DIR/f10_a2.sql" "$TEST_DIR/f10_a2.out"
[ "$(grep -c '^fdan|1$' "$TEST_DIR/f10_a2.out")" -eq 1 ]
[ "$(grep -c '^fdan|4$' "$TEST_DIR/f10_a2.out")" -eq 0 ]
f10_as 19695 fdan fdan-pass-1 "$TEST_DIR/f10_a4.sql" "$TEST_DIR/f10_a4.out"
grep -q "access denied" "$TEST_DIR/f10_a4.out"
f10_as 19696 root F10-Root-1 "$TEST_DIR/f10_a2.sql" "$TEST_DIR/f10_a2.out"
[ "$(grep -c '^fdan|4$' "$TEST_DIR/f10_a2.out")" -eq 1 ]

# --- pgbench through kosha-front --sessions: an untyped name parameter and a JOIN with GROUP BY in the
#     extended and the prepared protocol (v0.9.9: 0/20, "statement not supported")
if [ -x "$PG_BIN/pgbench" ]; then
    F10_PG="$TEST_DIR/f10_pgb"
    mkdir -p "$F10_PG"
    YANTRA_STEPS=20000000 YANTRA_FILES="$F10_PG" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    : > "$TEST_DIR/f10_front.err"
    ./scripts/kosha-front --listen "127.0.0.1:19699" --sessions 4 --data "$F10_PG" > /dev/null 2> "$TEST_DIR/f10_front.err" &
    F10_FRONT=$!
    for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/f10_front.err" 2>/dev/null && break; sleep 0.05; done
    printf '\\set k random(101, 103)\nUPDATE t SET name = :k WHERE id = :k;\nSELECT val2, COUNT(*) FROM t JOIN depts d ON t.val2 = d.id GROUP BY val2;\nSELECT id, name FROM t WHERE id = :k;\n' > "$TEST_DIR/f10_pgb.sql"
    for mode in extended prepared; do
        "$PG_BIN/pgbench" -h 127.0.0.1 -p 19699 -U x -n -c 4 -j 2 -t 5 -M "$mode" -f "$TEST_DIR/f10_pgb.sql" kosha > "$TEST_DIR/f10_pgb.out" 2>&1 || true
        grep -q "number of transactions actually processed: 20/20" "$TEST_DIR/f10_pgb.out"
        grep -q "number of failed transactions: 0 " "$TEST_DIR/f10_pgb.out"
    done
    kill "$F10_FRONT" 2>/dev/null || true
    wait "$F10_FRONT" 2>/dev/null || true
fi

echo "✓ Test 63 (f10_proto): Describe without running the statement (audit log unchanged), ParameterDescription with the real types, ::double precision ::varchar(n) ::jsonb ::timestamp ::uuid ::bytea (::date ::text[] refused), untyped name parameter, '+' and integer ranges (22003), \\gdesc with 15 columns / E'' names / more type names, JOIN with GROUP BY / aggregates / ORDER BY, pgbench extended & prepared"
