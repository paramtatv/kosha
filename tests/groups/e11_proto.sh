# Test group "e11_proto" (v0.9.11; sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 19200-19205).
# 1. A Describe is answered with the error its Execute would give, still without running the statement:
#    42703 for an unknown column of table t, 42P01 for a table that does not exist, 0A000 for a form table t
#    refuses once the values are bound (Describe of a portal), the dynamic-table error for a refused select
#    list, and 42501 (no audit entry) for a table the role may not read. v0.9.10 answered NoData. While a $n
#    has no value yet (Describe of a statement), only the errors no value can change are sent.
# 2. DROP ROLE answers the tag DROP ROLE (v0.9.10: DROP TABLE); a role that does not exist is 42704 (v0.9.10
#    answered DROP TABLE), DROP ROLE IF EXISTS is not an error.
# The client is tools/proto/ext_client.py.
E11_DIR="$TEST_DIR/e11_live"
mkdir -p "$E11_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$E11_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
# e11_serve <dir> <port>: one server process on <port> for one client (sets E11_PID)
e11_serve() {
    : > "$TEST_DIR/e11_$2.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$TEST_DIR/e11.log" --listen "127.0.0.1:$2" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/e11_$2.err" &
    E11_PID=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/e11_$2.err" 2>/dev/null && break; sleep 0.05; done
}

cat > "$TEST_DIR/e11.txt" <<'E11_EOF'
SHOWALL
PARSE ["", "SELECT nosuchcol FROM t"]
DESC S
S
PARSE ["", "SELECT id FROM nosuch WHERE id = $1"]
DESC S
S
PARSE ["", "SELECT * FROM nosuch"]
DESC S
S
PARSE ["", "SELECT id FROM t WHERE val1 BETWEEN $1 AND $2"]
DESC S
S
PARSE ["", "SELECT id, val1 FROM t WHERE id = $1"]
DESC S
S
XDS ["SELECT id, val1 FROM t WHERE id = $1 AND val1 > $2", "101", "5"]
XDS ["SELECT id, val1 FROM t WHERE id = $1", "101"]
Q CREATE TABLE e11t (id INT, v TEXT);
XDS ["SELECT nope FROM e11t WHERE id = $1", "1"]
PARSE ["", "SELECT nope FROM e11t WHERE id = $1"]
DESC S
S
XDS ["SELECT v FROM e11t WHERE id = $1", "1"]
Q CREATE ROLE e11r READER;
Q DROP ROLE e11r;
Q DROP ROLE e11r;
Q DROP ROLE IF EXISTS e11r;
Q BEGIN;
Q DROP ROLE e11nobody;
Q ROLLBACK;
E11_EOF
e11_serve "$E11_DIR" 19200
python3 tools/proto/ext_client.py 127.0.0.1 19200 "$TEST_DIR/e11.txt" > "$TEST_DIR/e11.out" 2>&1 || true
wait "$E11_PID" || true
cat > "$TEST_DIR/e11.exp" <<'E11_EOF'
params 0
err 42703 column does not exist
ready I
params 1 25
err 42P01 relation does not exist
ready I
params 0
err 42P01 relation does not exist
ready I
params 2 25,25
nodata
ready I
params 1 25
desc id|val1
ready I
err 0A000 statement not supported
ready I
desc id|val1
row 101|25000
tag SELECT 1
ready I
tag CREATE TABLE
ready I
err 42703 column does not exist in this dynamic table
ready I
params 1 25
nodata
ready I
desc v
tag SELECT 0
ready I
tag CREATE ROLE
ready I
tag DROP ROLE
ready I
err 42704 role does not exist
ready I
tag DROP ROLE
ready I
tag BEGIN
ready T
err 42704 role does not exist
ready E
tag ROLLBACK
ready I
E11_EOF
diff "$TEST_DIR/e11.exp" "$TEST_DIR/e11.out" > "$TEST_DIR/e11.diff"

# --- 42501 from a Describe, with no audit entry: psql \gdesc of a SELECT on a table of another department
E11_AU="$TEST_DIR/e11_audit"
mkdir -p "$E11_AU"
YANTRA_STEPS=20000000 YANTRA_FILES="$E11_AU" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
YANTRA_STEPS=1000000000 YANTRA_FILES="$E11_AU" sassembly-run build/kosha_t1.elf auth-init root 'E11-Root-1' 64 >/dev/null 2>&1
# e11_as <port> <user> <password> <sql file> <out file>
e11_as() {
    e11_serve "$E11_AU" "$1"
    PGPASSWORD="$3" "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=$2 dbname=kosha sslmode=disable" -At -F'|' -f "$4" > "$5" 2>&1 || true
    wait "$E11_PID" || true
}
printf "CREATE ROLE edan WRITER DEPT 1 PASSWORD 'edan-pass-1';\nCREATE TABLE eled (id INT, amt INT);\nINSERT INTO eled VALUES (650, 7);\nALTER TABLE eled DEPT 2;\n" > "$TEST_DIR/e11_a1.sql"
printf 'SELECT * FROM pg_audit_log;\n' > "$TEST_DIR/e11_a2.sql"
printf 'SELECT * FROM eled WHERE id = 650 \\gdesc\nSELECT id FROM eled WHERE id = $1 \\gdesc\nSELECT * FROM pg_tables \\gdesc\n' > "$TEST_DIR/e11_a3.sql"
e11_as 19201 root E11-Root-1 "$TEST_DIR/e11_a1.sql" "$TEST_DIR/e11_a1.out"
e11_as 19202 edan edan-pass-1 "$TEST_DIR/e11_a3.sql" "$TEST_DIR/e11_a3.out"
[ "$(grep -c "ERROR:  access denied" "$TEST_DIR/e11_a3.out")" -eq 2 ]
grep -qx "tablename|text" "$TEST_DIR/e11_a3.out"
e11_as 19203 root E11-Root-1 "$TEST_DIR/e11_a2.sql" "$TEST_DIR/e11_a2.out"
[ "$(grep -c '^edan|1$' "$TEST_DIR/e11_a2.out")" -eq 1 ]
[ "$(grep -c '^edan|4$' "$TEST_DIR/e11_a2.out")" -eq 0 ]

echo "✓ Test 66 (e11_proto): a Describe answers the error its Execute would give (42703, 42P01, 0A000 once bound, the dynamic-table error, 42501 without an audit entry) without running the statement; DROP ROLE answers DROP ROLE, 42704 for a role that does not exist, IF EXISTS"
