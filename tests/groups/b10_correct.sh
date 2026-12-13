# Test group "b10_correct" (v0.9.10; sourced from tests/run_tests.sh; uses TEST_DIR; TCP ports 19280-19283).
# 1. A statement that meets a damaged page (or a page that fails its tag in a keyed directory) sends NO answer
#    before FATAL XX001. Up to v0.9.9 the rows, the command tag or both went out first ("tag SELECT 0",
#    "tag INSERT 0 1", "row 5632") - with the simple protocol, the extended protocol and several statements
#    in one query string.
# 2. In a directory without a key, a page file that the manifest says holds rows and that is missing or
#    shorter than 40 octets is refused by the server (FATAL XX001, nothing written) and by the CLI. Up to
#    v0.9.9 such a page was taken for an empty one: the rows on it vanished and the next write replaced it.
#    A fresh directory and a small one (overflow pages never created) are still served.
# 3. The FATAL text for a directory without a key names what happened (damaged, cut short or missing);
#    a keyed directory keeps "encrypted data file failed its integrity check".
# 4. CREATE ROLE / ALTER ROLE / DROP ROLE inside BEGIN ... COMMIT|ROLLBACK are part of the transaction
#    (up to v0.9.9 they were refused with 25001): COMMIT keeps them, ROLLBACK and an error drop them, and
#    the audit chain stays intact.

B10_DIR="$TEST_DIR/b10"
mkdir -p "$B10_DIR"
# v0.9.23: the CLI puts 93 or 94 of the 6,000 rows on each page; 5999 is on page 47 (3,800 octets)
B10_PAGE="कोषपृष्ठम्४७"
B10_PLAIN_TEXT="data file is damaged, cut short or missing; refusing to serve this data directory"
b10_cli() { local d="$1"; shift; YANTRA_STEPS=8000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
b10_kcli() { local d="$1"; shift; YANTRA_INPUT="$B10_DIR/master.pem" YANTRA_INPUT_NAME=kosha_master.pem YANTRA_STEPS=8000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
b10_flip() { python3 -c "
import sys
p = sys.argv[1]
b = bytearray(open(p, 'rb').read())
b[2000] ^= 1
open(p, 'wb').write(bytes(b))" "$1"; }
b10_sums() { (cd "$1" && find . -type f ! -name pg.log -print0 | sort -z | xargs -0 shasum) | shasum | cut -d' ' -f1; }
b10_serve() {  # b10_serve DIR SCRIPT OUT PORT [KEYFILE]: one direct server session driven by tools/proto/ext_client.py
    : > "$B10_DIR/srv$4.err"
    if [ -n "${5:-}" ]; then
        YANTRA_INPUT="$5" YANTRA_INPUT_NAME=kosha_master.pem YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$B10_DIR/srv$4.log" --listen "127.0.0.1:$4" build/kosha_pg.elf > /dev/null 2> "$B10_DIR/srv$4.err" &
    else
        YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$B10_DIR/srv$4.log" --listen "127.0.0.1:$4" build/kosha_pg.elf > /dev/null 2> "$B10_DIR/srv$4.err" &
    fi
    B10_PID=$!
    for _ in $(seq 1 200); do grep -q "socket: listening" "$B10_DIR/srv$4.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/proto/ext_client.py 127.0.0.1 "$4" "$2" > "$3" 2>&1 || true
    wait "$B10_PID" || true
}
b10_none() { [ "$(grep -c "^row\|^tag\|^desc" "$1" || true)" -eq 0 ]; }

# 1. no answer before the FATAL: page 47 is left on disk by the warm-up session (lazy loading), then damaged
mkdir -p "$B10_DIR/base"
b10_cli "$B10_DIR/base" bench-ops 6000 > /dev/null
printf 'Q SELECT * FROM t WHERE id = 1;\n' > "$B10_DIR/warm.txt"
b10_serve "$B10_DIR/base" "$B10_DIR/warm.txt" "$B10_DIR/warm.out" 19280
grep -qx "row 1|10015|2" "$B10_DIR/warm.out"
b10_flip "$B10_DIR/base/$B10_PAGE"
B10_N=0
# v0.9.21: the INSERT is of a key the damaged page may hold (5999), so its uniqueness check reads that page;
# a new row such as 7001 goes to page id mod 64 and does not need it
for B10_Q in 'Q SELECT * FROM t WHERE id = 5999;' 'Q INSERT INTO t VALUES (5999, 1, 1);' 'Q SELECT COUNT(*) FROM t;' \
             'Q DELETE FROM t WHERE id = 5999;' 'Q SELECT 1; SELECT * FROM t WHERE id > 5990;' \
             'XS ["SELECT * FROM t WHERE id = $1", "5999"]'; do
    B10_N=$((B10_N + 1))
    rm -rf "$B10_DIR/c"
    cp -R "$B10_DIR/base" "$B10_DIR/c"
    B10_SUM=$(b10_sums "$B10_DIR/c")
    printf '%s\n' "$B10_Q" > "$B10_DIR/q$B10_N.txt"
    b10_serve "$B10_DIR/c" "$B10_DIR/q$B10_N.txt" "$B10_DIR/q$B10_N.out" 19280
    b10_none "$B10_DIR/q$B10_N.out"
    if grep -q "Reset" "$B10_DIR/q$B10_N.out"; then :; else grep -q "^err XX001 $B10_PLAIN_TEXT" "$B10_DIR/q$B10_N.out"; fi
    [ "$(b10_sums "$B10_DIR/c")" = "$B10_SUM" ]
done

# 1b. the same in a keyed directory (the page fails its tag)
b10_cli "$B10_DIR" tde-init "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" > /dev/null
mv "$B10_DIR/kosha_master.pem" "$B10_DIR/master.pem"
mkdir -p "$B10_DIR/kbase"
b10_kcli "$B10_DIR/kbase" bench-ops 6000 > /dev/null
b10_serve "$B10_DIR/kbase" "$B10_DIR/warm.txt" "$B10_DIR/kwarm.out" 19281 "$B10_DIR/master.pem"
grep -qx "row 1|10015|2" "$B10_DIR/kwarm.out"
b10_flip "$B10_DIR/kbase/$B10_PAGE"
for B10_Q in 'Q SELECT COUNT(*) FROM t;' 'Q UPDATE t SET val1 = 5 WHERE id = 5999;'; do
    B10_N=$((B10_N + 1))
    rm -rf "$B10_DIR/c"
    cp -R "$B10_DIR/kbase" "$B10_DIR/c"
    printf '%s\n' "$B10_Q" > "$B10_DIR/q$B10_N.txt"
    b10_serve "$B10_DIR/c" "$B10_DIR/q$B10_N.txt" "$B10_DIR/q$B10_N.out" 19281 "$B10_DIR/master.pem"
    b10_none "$B10_DIR/q$B10_N.out"
    grep -q "^err XX001 encrypted data file failed its integrity check" "$B10_DIR/q$B10_N.out"
done

# 2. missing or cut-short page files without a key: server and CLI refuse, nothing written
rm -rf "$B10_DIR/base"
mkdir -p "$B10_DIR/base"
b10_cli "$B10_DIR/base" bench-ops 6000 > /dev/null
printf 'Q SELECT COUNT(*) FROM t;\nQ INSERT INTO t VALUES (7001, 1, 1);\n' > "$B10_DIR/m.txt"
for B10_HOW in rm47 cut0 empty5; do
    rm -rf "$B10_DIR/c" "$B10_DIR/cc"
    cp -R "$B10_DIR/base" "$B10_DIR/c"
    case $B10_HOW in
        rm47) rm "$B10_DIR/c/$B10_PAGE" ;;
        cut0) python3 -c "import sys; open(sys.argv[1], 'r+b').truncate(39)" "$B10_DIR/c/कोषपृष्ठम्०" ;;
        empty5) : > "$B10_DIR/c/कोषपृष्ठम्५" ;;
    esac
    cp -R "$B10_DIR/c" "$B10_DIR/cc"
    B10_SUM=$(b10_sums "$B10_DIR/c")
    b10_serve "$B10_DIR/c" "$B10_DIR/m.txt" "$B10_DIR/m_$B10_HOW.out" 19282
    b10_none "$B10_DIR/m_$B10_HOW.out"
    grep -q "^err XX001 $B10_PLAIN_TEXT" "$B10_DIR/m_$B10_HOW.out"
    [ "$(b10_sums "$B10_DIR/c")" = "$B10_SUM" ]
    B10_SUM=$(b10_sums "$B10_DIR/cc")
    b10_cli "$B10_DIR/cc" insert 7001 1 1 > "$B10_DIR/mc_$B10_HOW.out"
    grep -q "गुप्तदोषः | 6 | कोषपृष्ठम्" "$B10_DIR/mc_$B10_HOW.out"
    if grep -q "निवेशःसफलः" "$B10_DIR/mc_$B10_HOW.out"; then false; fi
    [ "$(b10_sums "$B10_DIR/cc")" = "$B10_SUM" ]
done
# a fresh directory and a small one are still served
mkdir -p "$B10_DIR/fresh" "$B10_DIR/small"
b10_cli "$B10_DIR/small" bench-ops 100 > /dev/null
printf 'Q INSERT INTO t VALUES (7001, 2, 3);\nQ SELECT COUNT(*) FROM t WHERE id = 7001;\n' > "$B10_DIR/f.txt"
b10_serve "$B10_DIR/fresh" "$B10_DIR/f.txt" "$B10_DIR/fresh.out" 19282
grep -qx "row 1" "$B10_DIR/fresh.out"
b10_serve "$B10_DIR/small" "$B10_DIR/f.txt" "$B10_DIR/small.out" 19282
grep -qx "row 1" "$B10_DIR/small.out"
if grep -q "^err" "$B10_DIR/fresh.out" "$B10_DIR/small.out"; then false; fi

# 4. role statements inside a transaction
mkdir -p "$B10_DIR/roles"
cat > "$B10_DIR/r.txt" << 'EOF'
Q BEGIN;
Q CREATE ROLE ra READER PASSWORD 'Pw-raaa-1';
Q CREATE ROLE rb READER PASSWORD 'Pw-rbbb-1';
Q SELECT * FROM pg_roles;
Q COMMIT;
Q BEGIN;
Q CREATE ROLE rc READER PASSWORD 'Pw-rccc-1';
Q DROP ROLE ra;
Q ROLLBACK;
Q BEGIN;
Q CREATE ROLE rd READER PASSWORD 'Pw-rddd-1';
Q SELECT * FROM nosuchtable;
Q COMMIT;
Q SELECT * FROM pg_roles;
EOF
b10_serve "$B10_DIR/roles" "$B10_DIR/r.txt" "$B10_DIR/r.out" 19283
if grep -q "25001" "$B10_DIR/r.out"; then false; fi
[ "$(grep -c "^tag CREATE ROLE" "$B10_DIR/r.out")" -eq 4 ]
grep -q "^tag ROLLBACK" "$B10_DIR/r.out"
grep -q "^err 42P01" "$B10_DIR/r.out"
[ "$(grep -c "^row ra|\|^row rb|" "$B10_DIR/r.out")" -eq 4 ]
if grep -q "^row rc|\|^row rd|" "$B10_DIR/r.out"; then false; fi
# the catalog on disk holds the committed roles only (a later login: ra works, rc and rd do not exist),
# and the audit chain still verifies
b10_login() {  # b10_login USER PASSWORD: one psql login against the roles directory
    : > "$B10_DIR/login.err"
    YANTRA_STEPS=4000000000 yantra-run --files "$B10_DIR/roles" --record-events "$B10_DIR/login.log" --listen "127.0.0.1:19283" build/kosha_pg.elf > /dev/null 2> "$B10_DIR/login.err" &
    B10_PID=$!
    for _ in $(seq 1 200); do grep -q "socket: listening" "$B10_DIR/login.err" 2>/dev/null && break; sleep 0.05; done
    PGPASSWORD="$2" "$PG_BIN/psql" "host=127.0.0.1 port=19283 user=$1 dbname=kosha sslmode=disable" -Atc "SELECT current_user;" 2>&1 || true
    wait "$B10_PID" || true
}
if [ -n "$PG_BIN" ]; then
    [ "$(b10_login ra Pw-raaa-1)" = "ra" ]
    b10_login rc Pw-rccc-1 | grep -q "FATAL"
    b10_login rd Pw-rddd-1 | grep -q "FATAL"
fi
b10_cli "$B10_DIR/roles" audit-verify | grep -q "^लेखपरीक्षा | 1 | "

echo "✓ Test 61 (b10_correct): a damaged or failed page sends no answer before FATAL XX001 (simple, extended, several statements, keyed), missing or cut-short pages are refused without a key by the server and the CLI (fresh and small directories still served), the FATAL text names the cause, and role statements inside BEGIN ... COMMIT|ROLLBACK follow the transaction"
