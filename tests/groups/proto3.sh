# Test group "proto3" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 18620-18629).
# The extended query protocol, v0.9.9:
#  1. the parameter types sent in Parse are honoured: a value that is not an integer, a number or a boolean
#     for a parameter typed int2/int4/int8, float4/float8/numeric or bool is refused with 22P02; a parameter
#     typed text/varchar/bpchar/name is text even when it looks like a number, so table t's name column
#     takes '12345'; named statements keep their types (the batch with the refused Execute is taken back);
#     v0.9.10: an untyped parameter is typed from `name = $n` too, and 22P02 names bigint for int8
#  2. casts ::text ::varchar ::int ::integer ::int4 ::int8 ::bigint ::float8 ::numeric ::boolean on parameters
#     and on literals, in the extended and in the simple protocol
#  3. 16 parameters (a 17th is 54000, $10 without a tenth value is 08P01)
#  4. Execute sends a RowDescription only after a Describe of the portal (also on vectors, joins, pg_tables,
#     current_user and SELECT <n>); Describe of a statement or a portal before Sync answers with the columns
#  5. psql \gdesc (Describe of a statement, then a VALUES query with format_type) and psql \bind
# The client is tools/proto/ext_client.py.
P3_DIR="$TEST_DIR/p3_live"
mkdir -p "$P3_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$P3_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
# p3_serve <port>: one server process on <port> for one client (sets P3_PID)
p3_serve() {
    : > "$TEST_DIR/p3_$1.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$P3_DIR" --record-events "$TEST_DIR/p3.log" --listen "127.0.0.1:$1" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/p3_$1.err" &
    P3_PID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/p3_$1.err" 2>/dev/null && break; sleep 0.05; done
}

cat > "$TEST_DIR/p3.txt" <<'P3_EOF'
SHOWALL
XS [["UPDATE t SET name = $1 WHERE id = $2", 25, 23], "12345", "101"]
XS ["UPDATE t SET name = $1::text WHERE id = $2", "777", "102"]
XS ["UPDATE t SET name = $1::varchar WHERE id = $2::int", "-5", "103"]
XS ["UPDATE t SET name = $1 WHERE id = $2", "12345", "101"]
Q SELECT id, name FROM t;
XS [["SELECT id FROM t WHERE id = $1", 23], "abc"]
XS [["SELECT id FROM t WHERE id = $1", 20], "101"]
XS ["SELECT id FROM t WHERE id = $1::int", "x1"]
XS ["SELECT id FROM t WHERE id = $1::bigint", "102"]
XS ["SELECT id FROM t WHERE id = '103'::int"]
XS ["SELECT id FROM t WHERE id = 'zz'::integer"]
Q SELECT id FROM t WHERE id = '102'::int4;
Q SELECT id FROM t WHERE id = 'q'::int8;
Q UPDATE t SET name = 4242::text WHERE id = 101;
Q CREATE TABLE ty (id INT, ok BOOLEAN, amt NUMERIC, note TEXT);
XS [["INSERT INTO ty VALUES ($1, $2, $3, $4)", 23, 16, 1700, 25], "1", "yes", "12.5", "99"]
XS [["INSERT INTO ty VALUES ($1, $2, $3, $4)", 23, 16, 1700, 25], "2", "maybe", "1", "x"]
XS [["INSERT INTO ty VALUES ($1, $2, $3, $4)", 23, 16, 1700, 25], "3", "0", "1.2.3", "x"]
XS ["INSERT INTO ty VALUES ($1::int, $2::boolean, $3::float8, $4::text)", "4", "off", "-0.5", "7"]
XS [["INSERT INTO ty VALUES ($1, $2, $3, $4)", 23, 16, 1700, 25], "6", null, null, null]
XS ["SELECT note FROM ty WHERE note = '99'::text"]
XS ["SELECT id FROM ty WHERE amt > $1::numeric", "0"]
Q SELECT * FROM ty;
XS ["SELECT id FROM t WHERE id = $16", "1","2","3","4","5","6","7","8","9","10","11","12","13","14","15","101"]
XS ["SELECT id FROM t WHERE id = $17", "1","2","3","4","5","6","7","8","9","10","11","12","13","14","15","101","17"]
XS ["SELECT id FROM t WHERE id = $10", "1","2","3","4","5","6","7","8","9"]
PARSE ["s1", "INSERT INTO ty VALUES ($1, $2, NULL, NULL)", 23, 16]
S
BIND ["", "s1", "7", "on"]
EXEC
BIND ["", "s1", "x", "on"]
EXEC
S
XS ["SELECT 7"]
XS ["SELECT current_user"]
XS ["SELECT tablename FROM pg_tables"]
XS ["SELECT id, val1 FROM t WHERE id = 101"]
XS ["SELECT t.id, d.budget FROM t JOIN depts d ON t.val2 = d.id WHERE t.id = 101"]
XS ["SELECT id FROM vecs ORDER BY emb <-> '[1,2,3,4]' LIMIT 1"]
XS ["SELECT id FROM ty WHERE id = 1"]
XDS ["SELECT t.id, d.budget FROM t JOIN depts d ON t.val2 = d.id WHERE t.id = 101"]
XTS ["SELECT id, ok FROM ty WHERE id = 1"]
PARSE ["", "SELECT id, dist FROM vecs ORDER BY emb <-> '[1,2,3,4]' LIMIT 1"]
BIND ["", ""]
DESC P
S
PARSE ["", "SELECT note, amt FROM ty"]
DESC S
S
P3_EOF
p3_serve 18620
python3 tools/proto/ext_client.py 127.0.0.1 18620 "$TEST_DIR/p3.txt" > "$TEST_DIR/p3.out" 2>&1 || true
wait "$P3_PID" || true
cat > "$TEST_DIR/p3.exp" <<'P3_EOF'
tag UPDATE 1
ready I
tag UPDATE 1
ready I
tag UPDATE 1
ready I
tag UPDATE 1
ready I
desc id|name
row 101|12345
row 102|777
row 103|-5
tag SELECT 3
ready I
err 22P02 invalid input syntax for type integer
ready I
row 101
tag SELECT 1
ready I
err 22P02 invalid input syntax for type integer
ready I
row 102
tag SELECT 1
ready I
row 103
tag SELECT 1
ready I
err 22P02 invalid input syntax for type integer
ready I
desc id
row 102
tag SELECT 1
ready I
err 22P02 invalid input syntax for type bigint
ready I
tag UPDATE 1
ready I
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
err 22P02 invalid input syntax for type boolean
ready I
err 22P02 invalid input syntax for type numeric
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
row 99
tag SELECT 1
ready I
row 1
tag SELECT 1
ready I
desc id|ok|amt|note
row 1|t|12.5000|99
row 4|f|-0.5000|7
row 6|NULL|NULL|NULL
tag SELECT 3
ready I
row 101
tag SELECT 1
ready I
err 54000 statement or parameters too long (2,048 octets; 16 parameters of 2,048 octets together)
ready I
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
ready I
tag INSERT 0 1
err 22P02 invalid input syntax for type integer
ready I
row 7
tag SELECT 1
ready I
row x
tag SELECT 1
ready I
row ty|4|3
tag SELECT 1
ready I
row 101|25000
tag SELECT 1
ready I
row 101|100000
tag SELECT 1
ready I
tag SELECT 0
ready I
row 1
tag SELECT 1
ready I
desc id|budget
row 101|100000
tag SELECT 1
ready I
params 0
desc id|ok
row 1|t
tag SELECT 1
ready I
desc id|dist
ready I
params 0
desc note|amt
ready I
P3_EOF
diff "$TEST_DIR/p3.exp" "$TEST_DIR/p3.out" > "$TEST_DIR/p3.diff"
[ "$(grep -c '^desc ' "$TEST_DIR/p3.out")" -eq 7 ]

# --- psql: \gdesc and \bind
cat > "$TEST_DIR/p3.sql" <<'P3_EOF'
SELECT id, val1 FROM t WHERE id = 101 \gdesc
SELECT id, note, ok, amt FROM ty WHERE id = 1 \gdesc
SELECT id, val1 FROM t WHERE id = $1 \bind 101 \g
SELECT name FROM t WHERE id = $1::int \bind 102 \g
P3_EOF
p3_serve 18621
"$PG_BIN/psql" "host=127.0.0.1 port=18621 user=x dbname=kosha sslmode=disable" -At -F'|' -f "$TEST_DIR/p3.sql" > "$TEST_DIR/p3_psql.out" 2>&1 || true
wait "$P3_PID" || true
printf 'id|bigint\nval1|bigint\nid|bigint\nnote|text\nok|boolean\namt|numeric\n101|25000\n777\n' > "$TEST_DIR/p3_psql.exp"
diff "$TEST_DIR/p3_psql.exp" "$TEST_DIR/p3_psql.out" > "$TEST_DIR/p3_psql.diff"
echo "✓ Test 53 (proto3): extended protocol - parameter types from Parse honoured (22P02 for int/numeric/bool, text parameters reach table t's name), ::text ::int ::bigint ::float8 ::numeric ::boolean casts on parameters and literals, 16 parameters, RowDescription at Execute only after Describe, Describe of a statement, psql \\gdesc and \\bind"
