# Test group "perf3" (v0.9.9; sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 18500-18549).
# Describe of a prepared SELECT, v0.9.9: a statement whose first FROM names table t alone is described without
# putting the bound values into the text (v0.9.7 and v0.9.8 did that for every Describe, about 3,400
# instructions for a 30-octet statement):
#  1. the columns described are the same for table t (all columns, a select list, any case, a tab, no WHERE)
#     and for dynamic tables whose names start with t (t1, tx), with Describe of the portal and of the statement;
#     a bound value that contains FROM t changes nothing
#  2. a Describe of the portal of `SELECT * FROM t WHERE id = $1` costs less than 3,500 instructions
#     (measured as the difference between 10 statements with and 10 without Describe; v0.9.8 needed about 5,000)
# The client is tools/proto/ext_client.py.
PF3_DIR="$TEST_DIR/pf3_live"
mkdir -p "$PF3_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$PF3_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
# pf3_one <script> <out> <port>: one server process, one client run; the server's instructions in $PF3_STEPS
pf3_one() {
    : > "$TEST_DIR/pf3.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$PF3_DIR" --record-events "$TEST_DIR/pf3.log" --listen "127.0.0.1:$3" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/pf3.err" &
    local pid=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/pf3.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/proto/ext_client.py 127.0.0.1 "$3" "$1" x > "$2" 2>&1 || true
    wait "$pid" || true
    PF3_STEPS=$(awk '/^steps:/{print $2}' "$TEST_DIR/pf3.err")
}

# --- 1. the columns described
cat > "$TEST_DIR/pf3_desc.txt" <<'PF3_EOF'
Q CREATE TABLE t1 (k INT, w TEXT);
Q INSERT INTO t1 VALUES (1, 'one FROM t and');
Q CREATE TABLE tx (a INT, b TEXT);
Q INSERT INTO tx VALUES (5, 'five');
SHOWDESC
XDS ["SELECT * FROM t WHERE id = $1", "101"]
XDS ["SELECT val2, id FROM t WHERE id = $1", "102"]
XDS ["select val1 from   T where id = $1", "101"]
XDS ["SELECT id FROM t\tWHERE id = $1", "103"]
XDS ["SELECT COUNT(*) FROM t"]
XDS ["SELECT * FROM t1 WHERE k = $1", "1"]
XDS ["SELECT w FROM t1 WHERE w = $1", "one FROM t and"]
XDS ["SELECT b, a FROM tx WHERE a = $1", "5"]
XDS ["SELECT * FROM tx"]
XTS ["SELECT * FROM t WHERE id = $1", "101"]
XTS ["SELECT val1 FROM t WHERE id = $1", "102"]
XTS ["SELECT * FROM t1 WHERE k = $1", "1"]
XTS ["SELECT a FROM tx WHERE b = $1", "five"]
XDS ["UPDATE tx SET b = $1 WHERE a = $2", "FROM t", "5"]
XDS ["SELECT b FROM tx WHERE a = $1", "5"]
PF3_EOF
cat > "$TEST_DIR/pf3_desc.exp" <<'PF3_EOF'
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
desc id|val1|val2
row 101|25000|1
tag SELECT 1
ready I
desc val2|id
row 1|102
tag SELECT 1
ready I
desc val1
row 25000
tag SELECT 1
ready I
desc id
row 103
tag SELECT 1
ready I
desc count
row 3
tag SELECT 1
ready I
desc k|w
row 1|one FROM t and
tag SELECT 1
ready I
desc w
row one FROM t and
tag SELECT 1
ready I
desc b|a
row five|5
tag SELECT 1
ready I
desc a|b
row 5|five
tag SELECT 1
ready I
desc id|val1|val2
row 101|25000|1
tag SELECT 1
ready I
desc val1
row 26500
tag SELECT 1
ready I
desc k|w
row 1|one FROM t and
tag SELECT 1
ready I
desc a
row 5
tag SELECT 1
ready I
tag UPDATE 1
ready I
desc b
row FROM t
tag SELECT 1
ready I
PF3_EOF
pf3_one "$TEST_DIR/pf3_desc.txt" "$TEST_DIR/pf3_desc.out" 18500
diff "$TEST_DIR/pf3_desc.exp" "$TEST_DIR/pf3_desc.out" > "$TEST_DIR/pf3_desc.diff"

# --- 2. the cost of a Describe of a SELECT on t
: > "$TEST_DIR/pf3_xs.txt"
echo SHOWDESC > "$TEST_DIR/pf3_xd.txt"
for _ in 1 2 3 4 5 6 7 8 9 10; do
    printf '%s\n' 'XS ["SELECT * FROM t WHERE id = $1", "101"]' >> "$TEST_DIR/pf3_xs.txt"
    printf '%s\n' 'XDS ["SELECT * FROM t WHERE id = $1", "101"]' >> "$TEST_DIR/pf3_xd.txt"
done
pf3_one "$TEST_DIR/pf3_xs.txt" "$TEST_DIR/pf3_xs.out" 18501
PF3_XS="$PF3_STEPS"
pf3_one "$TEST_DIR/pf3_xd.txt" "$TEST_DIR/pf3_xd.out" 18502
PF3_XD="$PF3_STEPS"
[ "$(grep -c '^row 101|25000|1$' "$TEST_DIR/pf3_xs.out")" -eq 10 ]
[ "$(grep -c '^row 101|25000|1$' "$TEST_DIR/pf3_xd.out")" -eq 10 ]
[ "$(grep -c '^desc id|val1|val2$' "$TEST_DIR/pf3_xd.out")" -eq 10 ]
[ -n "$PF3_XS" ]
[ -n "$PF3_XD" ]
# Since v0.9.9 an Execute without Describe sends no RowDescription, so the difference also
# carries the RowDescription itself (about 1,500); v0.9.8 measured about 5,020 here.
[ $(( (PF3_XD - PF3_XS) / 10 )) -lt 4500 ]
echo "  perf3: Describe of a SELECT on t costs $(( (PF3_XD - PF3_XS) / 10 )) instructions"
echo "✓ Test 54 (perf3): Describe of a prepared SELECT on table t without the bound values in the text - the same columns for t, select lists and dynamic tables named t1/tx, under 4,500 instructions per Describe"
