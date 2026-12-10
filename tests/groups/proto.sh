# Test group "proto" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 16200-16249).
# The extended query protocol and the manifest check, v0.9.8:
#  1. a bound parameter is a value: quotes, semicolons, comment markers, keywords, `$1` and NULL inside it
#     cannot change the statement (table t, dynamic tables, vectors, role passwords); `'$1'` inside a quoted
#     literal is text; binary parameters, a 17th parameter (v0.9.9; a fifth up to v0.9.8), a parameter without a value and a statement
#     longer than 2,048 octets (512 up to v0.9.8) are errors
#  2. the Executes between two Syncs are one transaction: after an error the rest is skipped and everything
#     before it is taken back
#  3. CREATE | ALTER | DROP ROLE and CREATE RINGFENCE RULE are refused with 25001 inside a transaction block
#  4. a manifest that fails its checksum (or is cut short) ends the session with FATAL XX001 and is not
#     written over
#  5. the same through kosha-front --sessions
# The client is tools/proto/ext_client.py (psql cannot send several Executes before one Sync).
PR_DIR="$TEST_DIR/pr_live"
mkdir -p "$PR_DIR"
YANTRA_STEPS=20000000 YANTRA_FILES="$PR_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
# pr_one <dir> <script> <out> [user]: one server process, one client run
pr_one() {
    : > "$TEST_DIR/pr.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$TEST_DIR/pr.log" --listen "127.0.0.1:16200" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/pr.err" &
    local pid=$!
    for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/pr.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/proto/ext_client.py 127.0.0.1 16200 "$2" ${4:-x} > "$3" 2>&1 || true
    wait "$pid" || true
}

# --- 1. bound parameters are values
cat > "$TEST_DIR/pr_bind.txt" <<'PR_EOF'
Q CREATE TABLE notes (id INT, body TEXT);
XS ["INSERT INTO notes VALUES ($1, $2)", "1", "plain"]
XS ["INSERT INTO notes VALUES ($1, $2)", "2", "'x'); DELETE FROM notes; --"]
XS ["INSERT INTO notes VALUES ($1, $2)", "3", "it's; -- /* $1 $2 */ WHERE id = 1"]
XS ["INSERT INTO notes VALUES (4, '$1')", "ignored"]
XS ["INSERT INTO notes VALUES ($1, $2)", "5", "12345"]
XS ["INSERT INTO notes VALUES ($1, $2)", "6", null]
XS ["INSERT INTO notes VALUES ($1, $2)", "7", "tab\there \u0001\u007f ‘उद्धरण’"]
XS ["UPDATE notes SET body = $1 WHERE id = $2", "pwned', id = '77", "1"]
XS ["UPDATE notes SET body = $1 WHERE id = 99", "z' WHERE id = 1 OR id = '2"]
XS ["SELECT * FROM notes WHERE body = $1", "it's; -- /* $1 $2 */ WHERE id = 1"]
XS ["SELECT * FROM notes WHERE id = $1", "1 OR id > 0"]
XS ["DELETE FROM notes WHERE id = $1", "99 OR id > 0"]
XS ["DELETE FROM notes WHERE body = $1", "x' OR 'a' = 'a"]
Q SELECT * FROM notes;
Q CREATE TABLE mix (id INT, ok BOOLEAN, amt NUMERIC, tag TEXT);
XS ["INSERT INTO mix VALUES ($1, $2, $3, $4)", "1", "true", "12.5", "-7.25"]
XS ["INSERT INTO mix VALUES ($1, $2, $3, $4)", "2", "F", "-3", "true"]
XS ["INSERT INTO mix VALUES ($1, $2, $3, $4)", "-3", "t", "0.5", "42"]
XS ["SELECT * FROM mix WHERE tag = $1", "42"]
XS ["SELECT id FROM mix WHERE amt > $1", "-3.5"]
Q SELECT * FROM mix;
XS ["UPDATE t SET name = $1 WHERE id = $2", "O'Brien WHERE id > 0", "101"]
XS ["SELECT name FROM t WHERE id = $1", "101"]
XS ["SELECT COUNT(*) FROM t WHERE id = $1", "101 OR val1 >= 0"]
XS ["SELECT id FROM t WHERE id BETWEEN $1 AND $2", "101", "102"]
XS ["UPDATE t SET val1 = $1 WHERE id = $2", "777", "103"]
XS ["SELECT * FROM t WHERE id = $1", "103"]
XS ["SELECT id FROM t WHERE id = $1", {"bin": "00000065"}]
XS ["SELECT id FROM t WHERE id = $5", "101"]
XS ["SELECT id FROM t WHERE id = $2", "101"]
XS ["SELECT id FROM t WHERE id = $10", "101"]
XS ["SELECT id FROM t WHERE id = $1", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17"]
XS ["SELECT id FROM t WHERE id = $1"]
XS ["INSERT INTO vecs VALUES ($1, $2)", "901", "[1, 2, 3, 4]"]
XS ["SELECT id FROM vecs ORDER BY emb <-> $1 LIMIT 1", "[1, 2, 3, 4]"]
Q SELECT COUNT(*) FROM t;
Q SELECT COUNT(*) FROM notes;
SHOWDESC
XDS ["SELECT body, id FROM notes WHERE body = $1", "it's; -- /* $1 $2 */ WHERE id = 1"]
XDS ["SELECT val1, id FROM t WHERE id = $1", "101"]
PR_EOF
# v0.9.9: values of 2,048 octets together fit, 2,049 do not; a statement of 2,049 octets is refused at Parse
# (v0.9.8: 256 octets of values and 512 of text)
python3 - "$TEST_DIR" <<'PR_EOF'
import json, sys
d = sys.argv[1]
with open(d + "/pr_long.txt", "w") as f:
    f.write("Q CREATE TABLE wide (id INT, body TEXT);\n")
    f.write("XS " + json.dumps(["INSERT INTO wide VALUES ($1, $2)", "1", "a" * 2047]) + "\n")
    f.write("XS " + json.dumps(["INSERT INTO wide VALUES ($1, $2)", "2", "b" * 2048]) + "\n")
    f.write("XS " + json.dumps(["INSERT INTO wide VALUES (3, $1)" + " " * 1900, "c" * 2000]) + "\n")
    f.write("XS " + json.dumps(["SELECT id FROM wide WHERE id = 1" + " " * 2017]) + "\n")
    f.write("XS " + json.dumps(["SELECT id FROM wide WHERE id = 1" + " " * 2016]) + "\n")
    f.write("Q SELECT id FROM wide;\n")
PR_EOF
pr_one "$PR_DIR" "$TEST_DIR/pr_bind.txt" "$TEST_DIR/pr_bind.out"
cat > "$TEST_DIR/pr_bind.exp" <<'PR_EOF'
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag UPDATE 1
ready I
tag UPDATE 0
ready I
row 3|it's; -- /* $1 $2 */ WHERE id = 1
tag SELECT 1
ready I
err 22P02 invalid value for the column type (numbers and true/false bare, other types quoted)
ready I
err 22P02 invalid value for the column type (numbers and true/false bare, other types quoted)
ready I
tag DELETE 0
ready I
row 1|pwned', id = '77
row 2|'x'); DELETE FROM notes; --
row 3|it's; -- /* $1 $2 */ WHERE id = 1
row 4|$1
row 5|12345
row 6|NULL
PR_EOF
printf 'row 7|tab\there \001\177 ‘उद्धरण’\n' >> "$TEST_DIR/pr_bind.exp"
cat >> "$TEST_DIR/pr_bind.exp" <<'PR_EOF'
tag SELECT 7
ready I
tag CREATE TABLE
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
tag INSERT 0 1
ready I
row -3|t|0.5000|42
tag SELECT 1
ready I
row 1
row 2
row -3
tag SELECT 3
ready I
row 1|t|12.5000|-7.25
row 2|f|-3.0000|true
row -3|t|0.5000|42
tag SELECT 3
ready I
tag UPDATE 1
ready I
row O'Brien WHERE id > 0
tag SELECT 1
ready I
err 0A000 WHERE form not supported: use id = n, id BETWEEN a AND b, val1 >= n or val1 > n
ready I
row 101
row 102
tag SELECT 2
ready I
tag UPDATE 1
ready I
row 103|777|2
tag SELECT 1
ready I
err 0A000 binary parameters are not supported
ready I
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
err 54000 statement or parameters too long (2,048 octets; 16 parameters of 2,048 octets together)
ready I
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
tag INSERT 0 1
ready I
row 901|0
tag SELECT 1
ready I
row 3
tag SELECT 1
ready I
row 7
tag SELECT 1
ready I
desc body|id
row it's; -- /* $1 $2 */ WHERE id = 1|3
tag SELECT 1
ready I
desc val1|id
row 25000|101
tag SELECT 1
ready I
PR_EOF
diff "$TEST_DIR/pr_bind.exp" "$TEST_DIR/pr_bind.out" > "$TEST_DIR/pr_bind.diff"
pr_one "$PR_DIR" "$TEST_DIR/pr_long.txt" "$TEST_DIR/pr_long.out"
[ "$(grep -c '^tag INSERT 0 1$' "$TEST_DIR/pr_long.out")" -eq 2 ]
[ "$(grep -c '^err 54000 ' "$TEST_DIR/pr_long.out")" -eq 2 ]
[ "$(grep -c '^row 1$' "$TEST_DIR/pr_long.out")" -eq 2 ]
[ "$(grep -c '^row 3$' "$TEST_DIR/pr_long.out")" -eq 1 ]
[ "$(grep -c '^row ' "$TEST_DIR/pr_long.out")" -eq 3 ]

# --- 2. one transaction per batch, 3. role statements in a transaction block
PR_SEC="$TEST_DIR/pr_sec"; mkdir -p "$PR_SEC"
YANTRA_STEPS=20000000 YANTRA_FILES="$PR_SEC" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
cat > "$TEST_DIR/pr_batch.txt" <<'PR_EOF'
Q CREATE TABLE led (id INT, note TEXT);
X ["INSERT INTO t VALUES ($1, 5, 1)", "7001"]
X ["INSERT INTO led VALUES ($1, $2)", "1", "first"]
X ["INSERT INTO t VALUES ($1, 5, 1)", "7001"]
X ["INSERT INTO t VALUES ($1, 5, 1)", "7002"]
S
Q SELECT COUNT(*) FROM t WHERE id BETWEEN 7001 AND 7002;
Q SELECT COUNT(*) FROM led;
X ["INSERT INTO t VALUES ($1, 5, 1)", "7003"]
X ["INSERT INTO led VALUES ($1, $2)", "2", "second"]
X ["UPDATE t SET val1 = $1 WHERE id = $2", "77", "7003"]
X ["SELECT * FROM t WHERE id = $1", "7003"]
S
Q SELECT * FROM led;
XS ["INSERT INTO t VALUES ($1, 5, 1)", "7003"]
XS ["SELECT COUNT(*) FROM t WHERE id = $1", "7003"]
X ["SELECT COUNT(*) FROM t WHERE id = $1", "7003"]
X ["INSERT INTO t VALUES ($1, 5, 1)", "7006"]
X ["SELECT id FROM t WHERE id = $2", "1"]
S
Q SELECT COUNT(*) FROM t WHERE id = 7006;
XS ["BEGIN"]
XS ["INSERT INTO t VALUES ($1, 5, 1)", "7004"]
XS ["INSERT INTO t VALUES ($1, 5, 1)", "7004"]
XS ["SELECT COUNT(*) FROM t"]
XS ["COMMIT"]
Q SELECT COUNT(*) FROM t WHERE id = 7004;
XS ["BEGIN"]
XS ["INSERT INTO t VALUES ($1, 5, 1)", "7005"]
XS ["COMMIT"]
Q SELECT COUNT(*) FROM t WHERE id = 7005;
XS ["CREATE ROLE r1 WRITER PASSWORD $1", "Pw'one-1"]
X ["INSERT INTO t VALUES ($1, 5, 1)", "7007"]
X ["CREATE ROLE r2 WRITER PASSWORD $1", "Pw-two-2"]
S
Q SELECT COUNT(*) FROM t WHERE id = 7007;
Q BEGIN;
Q CREATE ROLE r3 READER PASSWORD 'Pw-three-3';
Q ROLLBACK;
Q CREATE ROLE r4 READER PASSWORD 'Pw-four-4'; SELECT * FROM nosuchtable;
Q ALTER ROLE r1 PASSWORD 'Pw-new-11'; SELECT 1;
Q DROP ROLE r1; SELECT 1;
Q BEGIN;
Q CREATE RINGFENCE RULE 10 all 127.0.0.1/32 TRUST;
Q ROLLBACK;
Q CREATE ROLE r5 READER PASSWORD 'Pw-five-5';
PR_EOF
cat > "$TEST_DIR/pr_batch.exp" <<'PR_EOF'
tag CREATE TABLE
ready I
tag INSERT 0 1
tag INSERT 0 1
err 23505 duplicate key value violates unique constraint "t_pkey"
ready I
row 0
tag SELECT 1
ready I
row 0
tag SELECT 1
ready I
tag INSERT 0 1
tag INSERT 0 1
tag UPDATE 1
row 7003|77|1
tag SELECT 1
ready I
row 2|second
tag SELECT 1
ready I
err 23505 duplicate key value violates unique constraint "t_pkey"
ready I
row 1
tag SELECT 1
ready I
row 1
tag SELECT 1
tag INSERT 0 1
err 08P01 a parameter of the statement has no bound value ($1 to $16 are available)
ready I
row 0
tag SELECT 1
ready I
tag BEGIN
ready T
tag INSERT 0 1
ready T
err 23505 duplicate key value violates unique constraint "t_pkey"
ready E
err 25P02 current transaction is aborted, commands ignored until end of transaction block
ready E
tag ROLLBACK
ready I
row 0
tag SELECT 1
ready I
tag BEGIN
ready T
tag INSERT 0 1
ready T
tag COMMIT
ready I
row 1
tag SELECT 1
ready I
tag CREATE ROLE
ready I
tag INSERT 0 1
err 25001 role and ringfence statements cannot run inside a transaction block
ready I
row 0
tag SELECT 1
ready I
tag BEGIN
ready T
err 25001 role and ringfence statements cannot run inside a transaction block
ready E
tag ROLLBACK
ready I
err 25001 role and ringfence statements cannot run inside a transaction block
ready I
err 25001 role and ringfence statements cannot run inside a transaction block
ready I
err 25001 role and ringfence statements cannot run inside a transaction block
ready I
tag BEGIN
ready T
err 25001 role and ringfence statements cannot run inside a transaction block
ready E
tag ROLLBACK
ready I
tag CREATE ROLE
ready I
PR_EOF
pr_one "$PR_SEC" "$TEST_DIR/pr_batch.txt" "$TEST_DIR/pr_batch.out"
diff "$TEST_DIR/pr_batch.exp" "$TEST_DIR/pr_batch.out" > "$TEST_DIR/pr_batch.diff"
# the roles that exist afterwards are r1 (its password holds a quote) and r5; r2, r3 and r4 do not
if [ -n "$PG_BIN" ]; then
    pr_login() {  # $1 role, $2 password: prints current_user or the error
        : > "$TEST_DIR/pr.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$PR_SEC" --record-events "$TEST_DIR/pr.log" --listen "127.0.0.1:16201" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/pr.err" &
        local pid=$!
        for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/pr.err" 2>/dev/null && break; sleep 0.05; done
        PGPASSWORD="$2" "$PG_BIN/psql" "host=127.0.0.1 port=16201 user=$1 dbname=kosha sslmode=disable" -Atc "SELECT current_user;" 2>&1 || true
        wait "$pid" || true
    }
    [ "$(pr_login r1 "Pw'one-1")" = "r1" ]
    [ "$(pr_login r5 "Pw-five-5")" = "r5" ]
    [ "$(pr_login r2 "Pw-two-2" | grep -c "access denied")" -eq 1 ]
    [ "$(pr_login r3 "Pw-three-3" | grep -c "access denied")" -eq 1 ]
    [ "$(pr_login r4 "Pw-four-4" | grep -c "access denied")" -eq 1 ]
fi

# --- 4. a damaged manifest is refused and left alone
PR_MF="$TEST_DIR/pr_mf"
pr_manifest() {  # $1 = python expression that turns the octets b into the damaged file
    rm -rf "$PR_MF"; mkdir -p "$PR_MF"
    YANTRA_STEPS=20000000 YANTRA_FILES="$PR_MF" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    python3 -c "
import sys
p = sys.argv[1] + '/कोषसूची'
b = bytearray(open(p, 'rb').read())
open(p, 'wb').write(bytes($1))" "$PR_MF"
    PR_SUM=$(shasum "$PR_MF/कोषसूची" | cut -d' ' -f1)
    printf 'Q SELECT COUNT(*) FROM t;\nQ INSERT INTO t VALUES (8001, 1, 1);\n' > "$TEST_DIR/pr_mf.txt"
    pr_one "$PR_MF" "$TEST_DIR/pr_mf.txt" "$TEST_DIR/pr_mf.out"
}
pr_manifest "b"
grep -qx "row 3" "$TEST_DIR/pr_mf.out"
grep -qx "tag INSERT 0 1" "$TEST_DIR/pr_mf.out"
pr_manifest "b[:41] + bytes([b[41] ^ 1]) + b[42:]"
grep -q "^err XX001 " "$TEST_DIR/pr_mf.out"
[ "$(grep -c "^row\|^tag" "$TEST_DIR/pr_mf.out" || true)" -eq 0 ]
[ "$(shasum "$PR_MF/कोषसूची" | cut -d' ' -f1)" = "$PR_SUM" ]
pr_manifest "b[:20]"
grep -q "^err XX001 " "$TEST_DIR/pr_mf.out"
[ "$(grep -c "^row\|^tag" "$TEST_DIR/pr_mf.out" || true)" -eq 0 ]
[ "$(shasum "$PR_MF/कोषसूची" | cut -d' ' -f1)" = "$PR_SUM" ]
pr_manifest "bytes([b[0] ^ 255]) + b[1:]"
grep -q "^err XX001 " "$TEST_DIR/pr_mf.out"
[ "$(shasum "$PR_MF/कोषसूची" | cut -d' ' -f1)" = "$PR_SUM" ]

# --- 5. through the front end with several sessions
PR_FD="$TEST_DIR/pr_front"; mkdir -p "$PR_FD"
YANTRA_STEPS=20000000 YANTRA_FILES="$PR_FD" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
: > "$TEST_DIR/pr_front.err"
./scripts/kosha-front --listen 127.0.0.1:16202 --sessions 2 --data "$PR_FD" > /dev/null 2> "$TEST_DIR/pr_front.err" &
PR_F=$!
for _ in $(seq 1 100); do grep -q "kosha-front: listening" "$TEST_DIR/pr_front.err" 2>/dev/null && break; sleep 0.05; done
grep -q "kosha-front: listening" "$TEST_DIR/pr_front.err"
cat > "$TEST_DIR/pr_fr.txt" <<'PR_EOF'
Q CREATE TABLE fl (id INT, note TEXT);
X ["INSERT INTO t VALUES ($1, 5, 1)", "7101"]
X ["INSERT INTO fl VALUES ($1, $2)", "1", "it's"]
X ["INSERT INTO t VALUES ($1, 5, 1)", "7101"]
S
X ["INSERT INTO t VALUES ($1, 5, 1)", "7102"]
X ["INSERT INTO fl VALUES ($1, $2)", "2", "x'); DELETE FROM fl; --"]
S
PR_EOF
printf 'Q SELECT COUNT(*) FROM t WHERE id BETWEEN 7101 AND 7102;\nQ SELECT * FROM fl;\n' > "$TEST_DIR/pr_fr2.txt"
python3 tools/proto/ext_client.py 127.0.0.1 16202 "$TEST_DIR/pr_fr.txt" > "$TEST_DIR/pr_fr.out" 2>&1 || true
python3 tools/proto/ext_client.py 127.0.0.1 16202 "$TEST_DIR/pr_fr2.txt" > "$TEST_DIR/pr_fr2.out" 2>&1 || true
kill "$PR_F" 2>/dev/null || true; wait "$PR_F" 2>/dev/null || true
[ "$(grep -c '^err 23505 ' "$TEST_DIR/pr_fr.out")" -eq 1 ]
[ "$(grep -c '^tag INSERT 0 1$' "$TEST_DIR/pr_fr.out")" -eq 4 ]
printf "row 1\ntag SELECT 1\nready I\nrow 2|x'); DELETE FROM fl; --\ntag SELECT 1\nready I\n" > "$TEST_DIR/pr_fr2.exp"
diff "$TEST_DIR/pr_fr2.exp" "$TEST_DIR/pr_fr2.out" > "$TEST_DIR/pr_fr2.diff"
echo "✓ Test 42: extended protocol - bound parameters are values (quotes, ';', comment markers, keywords, \$n, NULL, 2,048 octets and 16 values; binary and unbound refused), one transaction per batch of Executes (error skips the rest and takes the batch back), role statements refused in a transaction block (25001), damaged manifest refused with XX001 and left untouched, the same through kosha-front --sessions 2"
