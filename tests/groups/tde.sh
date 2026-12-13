# Data files at rest. Sourced by tests/run_tests.sh (uses TEST_DIR, PG_BIN). TCP ports 15700-15729, 16400-16419.
# With a master key every file that holds table data is encrypted (KOSHATDE header, HMAC-SHA256 tag,
# ChaCha20); without a key the files are what they were before (the groups above check that).
TDE_DIR="$TEST_DIR/tde_enc"       # keyed from the start
TDE_PLAIN="$TEST_DIR/tde_plain"   # same statements, no key: shows the plaintext patterns are real
TDE_MIG="$TEST_DIR/tde_mig"       # plain first, key later
mkdir -p "$TDE_DIR" "$TDE_PLAIN" "$TDE_MIG"
tde_cli() {  # tde_cli <dir> <command...>: output in $TEST_DIR/tde.cli
    local dir="$1"; shift
    YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$TEST_DIR/tde.cli" 2>&1 || true
}
tde_has() {  # tde_has <dir> <pattern> <command...>
    local dir="$1" pat="$2"; shift 2
    tde_cli "$dir" "$@"
    grep -q "$pat" "$TEST_DIR/tde.cli"
}
tde_sums() { (cd "$1" && find . -type f ! -name '.clock' -exec shasum {} + | sort -k2); }
# 0 when the hex pattern occurs in at least one file of the directory
# (grep -c reads its whole input: with `grep -q` a match early in a large file ends the pipe, xxd dies of
# SIGPIPE and, under pipefail, the match counts as "not found")
tde_hex_in() { local f; for f in "$1"/*; do [ -f "$f" ] || continue; if xxd -p "$f" | tr -d '\n' | grep -c "$2" > /dev/null; then return 0; fi; done; return 1; }
# every data file is an encrypted image (the marker has its own magic, the key and host files are not data)
tde_all_enc() {
    local f n=0
    for f in "$1"/कोष* "$1"/प्रतिकृतिलेखः; do
        [ -f "$f" ] || continue
        # v0.9.7: role, rule, audit, policy and counter files are data too; only the marker and the journal
        # of a rekey/decrypt have their own magic
        case "$(basename "$f")" in कोषगुप्तिः|कोषगुप्तक्रिया) continue ;; esac
        [ "$(xxd -p -l 8 "$f")" = "4b4f534841544445" ] || { echo "not encrypted: $f" >&2; return 1; }
        n=$((n + 1))
    done
    [ "$n" -gt 0 ]
}
TDE_SECRET="$(head -c 32 /dev/urandom | xxd -p -c 64)"
TDE_SECRET2="$(head -c 32 /dev/urandom | xxd -p -c 64)"

# 1. a key first, then 6,000 rows in one bulk load: rows on all 64 pages (v0.9.23), all encrypted
tde_has "$TDE_DIR" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
# the marker: magic, epoch, check value, format number 3 (56 octets; v0.9.7 wrote format 2, releases before it 48
# octets); the write-order table is there before the marker promises it
[ -s "$TDE_DIR/kosha_master.pem" ]
[ "$(wc -c < "$TDE_DIR/कोषगुप्तिः" | tr -d ' ')" -eq 56 ]
[ "$(xxd -p -s 48 -l 8 "$TDE_DIR/कोषगुप्तिः")" = "0300000000000000" ]
[ -s "$TDE_DIR/गुप्तक्रमाः" ]
[ "$(xxd -p -l 8 "$TDE_DIR/कोषगुप्तिः")" = "4b4f53484154444d" ]
# v0.9.23: the CLI places a row on page id mod 64, so 6,000 rows are on all 64 pages
tde_has "$TDE_DIR" "निवेशाः 6000 | अन्वेषणानि 20000 | योगफलम् 1091630000 | लिखितपृष्ठानि 64" bench-ops 6000
tde_has "$TDE_PLAIN" "निवेशाः 6000 | अन्वेषणानि 20000 | योगफलम् 1091630000 | लिखितपृष्ठानि 64" bench-ops 6000
[ -f "$TDE_DIR/कोषपृष्ठम्११" ]
[ -f "$TDE_DIR/कोषपृष्ठम्६३" ]
# an encrypted file is its plain twin plus 56 octets (24 header + 32 tag)
[ "$(wc -c < "$TDE_DIR/कोषपृष्ठम्११" | tr -d ' ')" -eq $(( $(wc -c < "$TDE_PLAIN/कोषपृष्ठम्११" | tr -d ' ') + 56 )) ]
[ "$(wc -c < "$TDE_DIR/कोषपृष्ठम्०" | tr -d ' ')" -eq $(( $(wc -c < "$TDE_PLAIN/कोषपृष्ठम्०" | tr -d ' ') + 56 )) ]
tde_all_enc "$TDE_DIR"
# an independent implementation (Python: RFC 8439 ChaCha20 checked against the RFC vector, hmac module) decrypts
# every file and recomputes every tag: 69 files, the 64 pages, the 144 KB index and the (emptied) commit
# journal included
python3 tools/tde/check_files.py "$TDE_DIR" > "$TEST_DIR/tde.check"
grep -q "^checked 69 | mismatches 0$" "$TEST_DIR/tde.check"
# a fresh process decrypts everything: same answers as the plain twin
tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः 6000 " status
tde_has "$TDE_DIR" "पङ्क्तिगणः 6000 | योगफलम् 330045000" select 0
tde_has "$TDE_DIR" "वृक्षप्राप्तम् 5999 | पृष्ठम् 47 | मानम् 99985 " find 5999
# a single-row transaction with a distinctive value (0x1122334455667788) lands on page 41 (9001 mod 64)
tde_has "$TDE_DIR" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
tde_has "$TDE_PLAIN" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
tde_has "$TDE_DIR" "वृक्षप्राप्तम् 9001 | पृष्ठम् 41 | मानम् 1234605616436508552 " find 9001
tde_hex_in "$TDE_PLAIN" "8877665544332211"
if tde_hex_in "$TDE_DIR" "8877665544332211"; then false; fi
# tde-status: every file intact under this key, none plain
tde_has "$TDE_DIR" "गुप्तदशा | 2 | " tde-status
grep -q "गुप्तपत्रम् | कोषपृष्ठम्11 | 2" "$TEST_DIR/tde.cli"
grep -q "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" "$TEST_DIR/tde.cli"
# the directory is bound to its key: a second tde-init is refused and the key file is not replaced
TDE_KEY_SUM="$(shasum < "$TDE_DIR/kosha_master.pem")"
tde_has "$TDE_DIR" "मुख्यकुञ्जीनिर्माणम् | 0 | गुप्तचिह्नम्अस्ति" tde-init "$TDE_SECRET2"
[ "$(shasum < "$TDE_DIR/kosha_master.pem")" = "$TDE_KEY_SUM" ]

if [ -n "$PG_BIN" ]; then
    tde_psql() {  # tde_psql <dir> <port> <statement>...  (server started directly, key file in the directory)
        local dir="$1" port="$2"; shift 2
        local args=() s
        for s in "$@"; do args+=(-c "$s"); done
        : > "$TEST_DIR/tde.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/tde.log" --listen "127.0.0.1:$port" build/kosha_pg.elf > "$TEST_DIR/tde.out" 2> "$TEST_DIR/tde.err" &
        local pid=$!
        for _ in $(seq 1 400); do
            if grep -q "socket: listening" "$TEST_DIR/tde.err" 2>/dev/null; then break; fi
            sleep 0.05
        done
        "$PG_BIN/psql" "host=127.0.0.1 port=$port user=paramtatv dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    # 2. the pgwire server on the encrypted directory: rows on pages above 7, TEXT, a dynamic table,
    #    vectors and graph data, each with a value that is easy to find in a plain file
    tde_load() {  # the same statements for the encrypted directory and its plain twin
        tde_psql "$1" "$2" "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT * FROM t WHERE id = 5999;" \
            "INSERT INTO t VALUES (7001, 777, 3);" "UPDATE t SET val1 = 123456 WHERE id = 5999;" \
            "UPDATE t SET name = 'गुप्तपाठः-ZEBRA-7731' WHERE id = 7001;" \
            "CREATE TABLE vault (id BIGINT, note TEXT);" "INSERT INTO vault VALUES (1, 'QUOKKA-DYN-5519');" \
            "INSERT INTO vecs VALUES (101, '[31337, 20, 30, 40]');" "INSERT INTO vecs VALUES (102, '[12, 19, 31, 38]');" \
            "SELECT * FROM cypher('g', \$\$ CREATE (:Scholar {id: 101, val: 48879}) \$\$) AS (v agtype);" \
            "SELECT * FROM cypher('g', \$\$ CREATE (:Scholar {id: 102, val: 7}) \$\$) AS (v agtype);" \
            "SELECT * FROM cypher('g', \$\$ CREATE (101)-[:KNOWS {w: 3}]->(102) \$\$) AS (e agtype);" \
            "SELECT * FROM t WHERE id = 5999;" "SELECT COUNT(*), SUM(val1) FROM t;"
    }
    TDE_PG="$(tde_load "$TDE_DIR" 15700)"
    TDE_PG_PLAIN="$(tde_load "$TDE_PLAIN" 15701)"
    [ "$TDE_PG" = "$TDE_PG_PLAIN" ]
    echo "$TDE_PG" | grep -qx "5999|99985|5"
    echo "$TDE_PG" | grep -qx "5999|123456|5"
    echo "$TDE_PG" | grep -q "^6002|"
    tde_all_enc "$TDE_DIR"
    [ -f "$TDE_DIR/कोषपाठः" ]
    [ -f "$TDE_DIR/कोषसारणयः" ]
    [ -f "$TDE_DIR/कोषसदिशः" ]
    [ -f "$TDE_DIR/कोषआलेखः" ]
    # at rest: each recognisable value is in the plain twin and in no file of the encrypted directory
    grep -a -q "ZEBRA-7731" "$TDE_PLAIN"/*
    if grep -a -q "ZEBRA-7731" "$TDE_DIR"/*; then false; fi
    grep -a -q "QUOKKA-DYN-5519" "$TDE_PLAIN"/*
    if grep -a -q "QUOKKA-DYN-5519" "$TDE_DIR"/*; then false; fi
    # the vector (31337, 20, 30, 40) as the vector file stores it: 16-bit words with the top bit set.
    # (Until v0.9.8 this line looked for 31337 as a 64-bit word, which is in no file; the check never ran,
    # because `a && ! b` does not stop a `set -e` script when `a` is false.)
    tde_hex_in "$TDE_PLAIN" "69fa14801e802880"
    if tde_hex_in "$TDE_DIR" "69fa14801e802880"; then false; fi
    tde_hex_in "$TDE_PLAIN" "efbe000000000000"   # vertex value 48879
    if tde_hex_in "$TDE_DIR" "efbe000000000000"; then false; fi
    tde_hex_in "$TDE_PLAIN" "40e2010000000000"   # val1 123456
    if tde_hex_in "$TDE_DIR" "40e2010000000000"; then false; fi
    if tde_hex_in "$TDE_DIR" "8877665544332211"; then false; fi
    # 3. restart: the server and the CLI engine both read back what the other wrote
    TDE_PG2="$(tde_psql "$TDE_DIR" 15702 "SELECT COUNT(*), SUM(val1) FROM t;" "SELECT id, val1, name FROM t WHERE id = 7001;" \
        "SELECT * FROM vault;" "SELECT id, dist FROM vecs ORDER BY emb <-> '[31337, 20, 30, 40]' LIMIT 1;" \
        "SELECT * FROM cypher('g', \$\$ MATCH (a {id: 101})-[:KNOWS*1..2]->(b) RETURN b \$\$) AS (v agtype);" \
        "SELECT * FROM t WHERE id = 9001;")"
    echo "$TDE_PG2" | grep -q "^6002|"
    echo "$TDE_PG2" | grep -qx "7001|777|गुप्तपाठः-ZEBRA-7731"
    echo "$TDE_PG2" | grep -q "QUOKKA-DYN-5519"
    echo "$TDE_PG2" | grep -qx "101|0"
    echo "$TDE_PG2" | grep -qx "102|1|7"
    echo "$TDE_PG2" | grep -qx "9001|1234605616436508552|3"
    tde_has "$TDE_DIR" "वृक्षप्राप्तम् 7001 | पृष्ठम् 25 | मानम् 777 " find 7001   # v0.9.21: the server's row is on page id mod 64
    tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः 6002 " status
fi

# 4. ARIES recovery over encrypted pages and an encrypted WAL: one committed insert redone, one open undone
tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः" status
TDE_BEFORE="$(sed -n 's/.*वृक्षकुञ्ज्यः \([0-9]*\) .*/\1/p' "$TEST_DIR/tde.cli")"
tde_has "$TDE_DIR" "दुर्घटनाप्रयोगः" crash-sim
[ "$(xxd -p -l 8 "$TDE_DIR/कोषअग्रलेखः")" = "4b4f534841544445" ]
tde_has "$TDE_DIR" "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 " recover
tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः $((TDE_BEFORE + 1)) " status
tde_all_enc "$TDE_DIR"

# 5. missing key and wrong key: refused loudly, and not one octet in the directory changes
mv "$TDE_DIR/kosha_master.pem" "$TEST_DIR/tde_key.keep"
TDE_SUM0="$(tde_sums "$TDE_DIR")"
tde_has "$TDE_DIR" "गुप्तकोषः | 3 | कुञ्जीनास्ति" status
if grep -q "वृक्षकुञ्ज्यः" "$TEST_DIR/tde.cli"; then false; fi
tde_has "$TDE_DIR" "गुप्तकोषः | 3 | कुञ्जीनास्ति" insert 9500 1 1
tde_has "$TDE_DIR" "गुप्तकोषः | 3 | कुञ्जीनास्ति"
tde_has "$TDE_DIR" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 0 | दोषाः [1-9]" tde-status
if [ -n "$PG_BIN" ]; then
    tde_psql "$TDE_DIR" 15703 "SELECT COUNT(*), SUM(val1) FROM t;" "INSERT INTO t VALUES (9501, 1, 1);" | grep -q "FATAL:  data directory is encrypted and the master key is missing"
fi
[ "$(tde_sums "$TDE_DIR")" = "$TDE_SUM0" ]
# another key (made in a scratch directory)
mkdir -p "$TEST_DIR/tde_other"
tde_has "$TEST_DIR/tde_other" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET2"
cp "$TEST_DIR/tde_other/kosha_master.pem" "$TDE_DIR/kosha_master.pem"
TDE_SUM1="$(tde_sums "$TDE_DIR")"
tde_has "$TDE_DIR" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" status
tde_has "$TDE_DIR" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" insert 9502 1 1
if [ -n "$PG_BIN" ]; then
    tde_psql "$TDE_DIR" 15704 "SELECT COUNT(*), SUM(val1) FROM t;" | grep -q "FATAL:  data directory is encrypted and the master key is missing or is not the key"
fi
[ "$(tde_sums "$TDE_DIR")" = "$TDE_SUM1" ]
# the right key again: everything is there
cp "$TEST_DIR/tde_key.keep" "$TDE_DIR/kosha_master.pem"
tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः $((TDE_BEFORE + 1)) " status
# the marker removed by hand (key still missing): an encrypted file is recognised by its header, nothing is written
mv "$TDE_DIR/kosha_master.pem" "$TEST_DIR/tde_key.keep"
mv "$TDE_DIR/कोषगुप्तिः" "$TEST_DIR/tde_marker.keep"
TDE_SUM2="$(tde_sums "$TDE_DIR")"
tde_has "$TDE_DIR" "गुप्तकोषः | 5 | कुञ्जीनास्ति" insert 9503 1 1
[ "$(tde_sums "$TDE_DIR")" = "$TDE_SUM2" ]
mv "$TEST_DIR/tde_marker.keep" "$TDE_DIR/कोषगुप्तिः"
mv "$TEST_DIR/tde_key.keep" "$TDE_DIR/kosha_master.pem"

# 6. one flipped octet in an encrypted page (in the ciphertext, and in the tag) is detected before use
TDE_BAD="$TEST_DIR/tde_bad"
for TDE_OFF in 300 30; do
    rm -rf "$TDE_BAD"; cp -R "$TDE_DIR" "$TDE_BAD"
    TDE_BYTE="$(xxd -p -s "$TDE_OFF" -l 1 "$TDE_BAD/कोषपृष्ठम्९")"
    if [ "$TDE_BYTE" = "5a" ]; then printf '\xa5' > "$TEST_DIR/tde.byte"; else printf '\x5a' > "$TEST_DIR/tde.byte"; fi
    dd if="$TEST_DIR/tde.byte" of="$TDE_BAD/कोषपृष्ठम्९" bs=1 seek="$TDE_OFF" conv=notrunc 2>/dev/null
    TDE_SUM3="$(tde_sums "$TDE_BAD")"
    tde_has "$TDE_BAD" "गुप्तकोषः | 6 | पत्रदोषः" status
    grep -q "गुप्तदोषः | 6 | " "$TEST_DIR/tde.cli"
    tde_has "$TDE_BAD" "गुप्तकोषः | 6 | पत्रदोषः" insert 9504 1 1
    tde_has "$TDE_BAD" "गुप्तपत्रम् | कोषपृष्ठम्9 | 3" tde-status
    grep -q "गुप्तपत्रम् | कोषपृष्ठम्8 | 2" "$TEST_DIR/tde.cli"
    if [ -n "$PG_BIN" ]; then
        tde_psql "$TDE_BAD" 15705 "SELECT COUNT(*), SUM(val1) FROM t;" "INSERT INTO t VALUES (9505, 1, 1);" | grep -q "FATAL:  encrypted data file failed its integrity check"
    fi
    [ "$(tde_sums "$TDE_BAD")" = "$TDE_SUM3" ]
done
# a home page with a flipped octet is named by tde-status as unreadable (3)
rm -rf "$TDE_BAD"; cp -R "$TDE_DIR" "$TDE_BAD"
TDE_BYTE="$(xxd -p -s 200 -l 1 "$TDE_BAD/कोषपृष्ठम्३")"
if [ "$TDE_BYTE" = "5a" ]; then printf '\xa5' > "$TEST_DIR/tde.byte"; else printf '\x5a' > "$TEST_DIR/tde.byte"; fi
dd if="$TEST_DIR/tde.byte" of="$TDE_BAD/कोषपृष्ठम्३" bs=1 seek=200 conv=notrunc 2>/dev/null
tde_has "$TDE_BAD" "गुप्तपत्रम् | कोषपृष्ठम्३ | 3" tde-status
grep -q "गुप्तपत्रम् | कोषपृष्ठम्२ | 2" "$TEST_DIR/tde.cli"

# 7. a database made without a key, given one later: plain files stay readable, each file is encrypted when
#    it is next written, and tde-encrypt converts the rest at once
tde_has "$TDE_MIG" "निवेशाः 4500 " bench-ops 4500
tde_has "$TDE_MIG" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
tde_hex_in "$TDE_MIG" "8877665544332211"
TDE_MIG_ROWS="$( tde_cli "$TDE_MIG" status; sed -n 's/.*वृक्षकुञ्ज्यः \([0-9]*\) .*/\1/p' "$TEST_DIR/tde.cli")"
[ "$TDE_MIG_ROWS" -eq 4501 ]
tde_has "$TDE_MIG" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
tde_has "$TDE_MIG" "गुप्तदशा | 2 | " tde-status
grep -q "गुप्तपत्रम् | कोषपृष्ठम्8 | 1" "$TEST_DIR/tde.cli"
grep -q "गुप्तसारः | अगुप्तानि [1-9][0-9]* | गुप्तानि 0 | दोषाः 0" "$TEST_DIR/tde.cli"
tde_has "$TDE_MIG" "वृक्षकुञ्ज्यः 4501 " status                       # plain files read with the key loaded
tde_has "$TDE_MIG" "निवेशःसफलः 9002" insert 9002 5 1                  # next write: touched files become encrypted
tde_has "$TDE_MIG" "गुप्तसारः | अगुप्तानि [1-9][0-9]* | गुप्तानि [1-9][0-9]* | दोषाः 0" tde-status
tde_has "$TDE_MIG" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [1-9][0-9]* | दोषाः 0" tde-encrypt
tde_has "$TDE_MIG" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [1-9][0-9]* | दोषाः 0" tde-status
tde_all_enc "$TDE_MIG"
if tde_hex_in "$TDE_MIG" "8877665544332211"; then false; fi
tde_has "$TDE_MIG" "वृक्षकुञ्ज्यः 4502 " status
tde_has "$TDE_MIG" "वृक्षप्राप्तम् 9001 | पृष्ठम् 41 | मानम् 1234605616436508552 " find 9001
# tde-encrypt without a usable key converts nothing and says so
mkdir -p "$TEST_DIR/tde_nokey"
tde_has "$TEST_DIR/tde_nokey" "निवेशाः 100 " bench-ops 100
TDE_SUM4="$(tde_sums "$TEST_DIR/tde_nokey")"
tde_has "$TEST_DIR/tde_nokey" "गुप्तसारः | अगुप्तानि [1-9][0-9]* | गुप्तानि 0 | दोषाः 0" tde-encrypt
[ "$(tde_sums "$TEST_DIR/tde_nokey")" = "$TDE_SUM4" ]
[ ! -e "$TEST_DIR/tde_nokey/कोषगुप्तिः" ]

# 8. scripts/kosha-serve --key-file: the key lives outside the data directory, the data files are encrypted
if [ -n "$PG_BIN" ]; then
    TDE_OUT="$TEST_DIR/tde_outside"
    mkdir -p "$TDE_OUT"
    mv "$TDE_DIR/kosha_master.pem" "$TDE_OUT/master.pem"
    tde_serve() {  # <port> <statement>...
        local port="$1"; shift
        local args=() s
        for s in "$@"; do args+=(-c "$s"); done
        ./scripts/kosha-serve --data "$TDE_DIR" --port "$port" --key-file "$TDE_OUT/master.pem" > "$TEST_DIR/tde_serve.out" 2> "$TEST_DIR/tde_serve.err" &
        local pid=$!
        # the launcher's checks decrypt the whole 6,000-row database a few times before it listens
        for _ in $(seq 1 600); do grep -q "socket: listening" "$TEST_DIR/tde_serve.err" 2>/dev/null && break; kill -0 "$pid" 2>/dev/null || break; sleep 0.05; done
        sleep 0.12
        "$PG_BIN/psql" "host=127.0.0.1 port=$port user=paramtatv dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    TDE_SRV="$(tde_serve 15706 "SELECT * FROM t WHERE id = 9001;" "INSERT INTO t VALUES (7002, 4660, 2);" "UPDATE t SET name = 'बाह्यकुञ्जी-OKAPI-4417' WHERE id = 7002;" "SELECT id, val1, name FROM t WHERE id = 7002;")"
    echo "$TDE_SRV" | grep -qx "9001|1234605616436508552|3"
    echo "$TDE_SRV" | grep -qx "7002|4660|बाह्यकुञ्जी-OKAPI-4417"
    [ ! -e "$TDE_DIR/kosha_master.pem" ]
    tde_all_enc "$TDE_DIR"
    if grep -a -q "OKAPI-4417" "$TDE_DIR"/*; then false; fi
    # started some other way, without the key: refused; nothing changes
    TDE_SUM5="$(tde_sums "$TDE_DIR")"
    tde_psql "$TDE_DIR" 15707 "SELECT COUNT(*), SUM(val1) FROM t;" | grep -q "FATAL:  data directory is encrypted and the master key is missing"
    [ "$(tde_sums "$TDE_DIR")" = "$TDE_SUM5" ]
    TDE_SRV2="$(tde_serve 15708 "SELECT id, val1, name FROM t WHERE id = 7002;")"
    echo "$TDE_SRV2" | grep -qx "7002|4660|बाह्यकुञ्जी-OKAPI-4417"
    # v0.9.7: with a master key the launcher does not keep the client event log (it is plain text);
    # --record-log / KOSHA_RECORD_LOG=1 asks for DATA/pg.log, which `make replay-pg` reads
    [ ! -e "$TDE_DIR/pg.log" ]
    TDE_SRV3="$(KOSHA_RECORD_LOG=1 tde_serve 16400 "SELECT id, val1 FROM t WHERE id = 7002;")"
    echo "$TDE_SRV3" | grep -q "^7002|4660"
    grep -q "WARNING: --record-log" "$TEST_DIR/tde_serve.err"
    # (the log holds what the client sent as hex octets: the statement text is in it)
    [ -s "$TDE_DIR/pg.log" ]
    grep -q "$(printf 'id = 7002' | xxd -p)" "$TDE_DIR/pg.log"
    tde_serve 16401 "SELECT id FROM t WHERE id = 7002;" | grep -q "^7002"
    grep -q "WARNING: .*pg.log is an event log of an earlier run" "$TEST_DIR/tde_serve.err"
    rm "$TDE_DIR/pg.log"
    mv "$TDE_OUT/master.pem" "$TDE_DIR/kosha_master.pem"
fi

# ---------------------------------------------------------------------------------------------------------
# v0.9.7
# ---------------------------------------------------------------------------------------------------------
TDE_SECRET3="$(head -c 32 /dev/urandom | xxd -p -c 64)"
TDE_SECRET4="$(head -c 32 /dev/urandom | xxd -p -c 64)"
tde_magic() { xxd -p -l 8 "$1"; }
TDE_ENC_MAGIC="4b4f534841544445"

# 9. roles, ringfence rules, audit log, start policy and the trusted-proxy key are encrypted with the data
TDE_AUTH="$TEST_DIR/tde_auth"; TDE_AUTH_PLAIN="$TEST_DIR/tde_auth_plain"
mkdir -p "$TDE_AUTH" "$TDE_AUTH_PLAIN"
tde_has "$TDE_AUTH" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
for TDE_D in "$TDE_AUTH" "$TDE_AUTH_PLAIN"; do
    tde_has "$TDE_D" "निवेशाः 300 " bench-ops 300
    tde_has "$TDE_D" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
    tde_has "$TDE_D" "अधिकारप्रारम्भः | 1" auth-init wombatadmin 'Wombat-Pass-1' 64
    tde_has "$TDE_D" "प्रतिनिधिकुञ्जी | 1" auth-proxy-init "$TDE_SECRET2"
    tde_has "$TDE_D" "नीतिः | 1 | 1" auth-policy 1 1
done
for TDE_F in कोषअधिकारः कोषपरिमण्डलः कोषसुरक्षालेखः कोषनीतिः कोषप्रतिनिधिकुञ्जी; do
    [ "$(tde_magic "$TDE_AUTH/$TDE_F")" = "$TDE_ENC_MAGIC" ] || { echo "not encrypted: $TDE_F" >&2; false; }
    [ "$(tde_magic "$TDE_AUTH_PLAIN/$TDE_F")" != "$TDE_ENC_MAGIC" ]
done
tde_all_enc "$TDE_AUTH"
# the audit log names the role in a plain directory and in no file of the encrypted one
grep -a -q "wombatadmin" "$TDE_AUTH_PLAIN/कोषसुरक्षालेखः"
if grep -a -q "wombatadmin" "$TDE_AUTH"/*; then false; fi
python3 tools/tde/check_files.py "$TDE_AUTH" > "$TEST_DIR/tde.check"
grep -q "^marker | bound | epoch [0-9]* | key ok$" "$TEST_DIR/tde.check"
grep -q "^plain | 0$" "$TEST_DIR/tde.check"
grep -q "^कोषसुरक्षालेखः | [0-9]* | ok$" "$TEST_DIR/tde.check"
grep -q "^checked [0-9]* | mismatches 0$" "$TEST_DIR/tde.check"
# everything is read back: the role and its weak verifier, the policy, the keyed audit chain and its head
tde_has "$TDE_AUTH" "wombatadmin 64" auth-weak
tde_has "$TDE_AUTH" "नीतिः | 1 | 1" auth-policy
tde_has "$TDE_AUTH" "लेखपरीक्षा | 1 |" audit-verify
TDE_HEAD="$(YANTRA_STEPS=4000000000 YANTRA_FILES="$TDE_AUTH" sassembly-run build/kosha_t1.elf audit-head 2>/dev/null | grep -E '^[0-9]+ [0-9a-f]{64}$')"
[ -n "$TDE_HEAD" ]
tde_has "$TDE_AUTH" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
# a plain directory keeps the catalog form every release wrote without a key ("AUTH" magic ...401)
[ "$(tde_magic "$TDE_AUTH_PLAIN/कोषअधिकारः")" = "4155544800000000" ]
# a damaged audit log is a damaged log (never an empty one that verifies), the data stays served, and
# audit-reseal replaces it
cp -R "$TDE_AUTH" "$TEST_DIR/tde_auth_bad"
printf '\x5a\xa5' | dd of="$TEST_DIR/tde_auth_bad/कोषसुरक्षालेखः" bs=1 seek=90 conv=notrunc 2>/dev/null
tde_has "$TEST_DIR/tde_auth_bad" "लेखपरीक्षा | 0 |" audit-verify
tde_has "$TEST_DIR/tde_auth_bad" "वृक्षकुञ्ज्यः 301 " status
tde_has "$TEST_DIR/tde_auth_bad" "लेखपुनर्मुद्रणम् | 1" audit-reseal
tde_has "$TEST_DIR/tde_auth_bad" "लेखपरीक्षा | 1 | 1" audit-verify
# without the key: the audit log does not verify, the policy is the strict one, no role is listed
mv "$TDE_AUTH/kosha_master.pem" "$TEST_DIR/tde_auth_key.keep"
tde_has "$TDE_AUTH" "लेखपरीक्षा | 0 |" audit-verify
tde_has "$TDE_AUTH" "नीतिः | 1 | 1" auth-policy
tde_cli "$TDE_AUTH" auth-weak; ! grep -q "wombatadmin" "$TEST_DIR/tde.cli"
mv "$TEST_DIR/tde_auth_key.keep" "$TDE_AUTH/kosha_master.pem"

# 10. a role catalog in the v0.9.6 form (inner layer under the master key, one fixed nonce) still loads,
#     and is rewritten without that layer by tde-encrypt and before a tde-rekey
TDE_OLDCAT="$TEST_DIR/tde_oldcat"
cp -R "$TDE_AUTH" "$TDE_OLDCAT"
python3 tools/tde/make_legacy_catalog.py "$TDE_OLDCAT" | grep -q "^legacy catalog written"
if cmp -s "$TDE_OLDCAT/कोषअधिकारः" "$TDE_AUTH/कोषअधिकारः"; then false; fi
tde_has "$TDE_OLDCAT" "wombatadmin 64" auth-weak
TDE_CAT_SUM="$(shasum < "$TDE_OLDCAT/कोषअधिकारः")"
tde_has "$TDE_OLDCAT" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" tde-encrypt
[ "$(shasum < "$TDE_OLDCAT/कोषअधिकारः")" != "$TDE_CAT_SUM" ]
tde_has "$TDE_OLDCAT" "wombatadmin 64" auth-weak
# the rewritten file is a v0.9.7 catalog: the conversion tool accepts it again, and refuses its own output
python3 tools/tde/make_legacy_catalog.py "$TDE_OLDCAT" | grep -q "^legacy catalog written"
if python3 tools/tde/make_legacy_catalog.py "$TDE_OLDCAT" > /dev/null 2>&1; then false; fi
# ... and a catalog in the old form survives a rekey (it is converted first); recorded audit heads stay valid
tde_has "$TDE_OLDCAT" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey "$TDE_SECRET3"
tde_has "$TDE_OLDCAT" "wombatadmin 64" auth-weak
tde_has "$TDE_OLDCAT" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
# a catalog written before the directory had a key (plain file, built-in inner key) loads with the key present
TDE_LATE="$TEST_DIR/tde_late"
cp -R "$TDE_AUTH_PLAIN" "$TDE_LATE"
tde_has "$TDE_LATE" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
tde_has "$TDE_LATE" "wombatadmin 64" auth-weak
tde_has "$TDE_LATE" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" tde-encrypt
tde_all_enc "$TDE_LATE"
tde_has "$TDE_LATE" "wombatadmin 64" auth-weak
if grep -a -q "wombatadmin" "$TDE_LATE"/*; then false; fi

# 11. the marker removed while the key is present
TDE_NOMARK="$TEST_DIR/tde_nomark"
cp -R "$TDE_AUTH" "$TDE_NOMARK"
rm "$TDE_NOMARK/कोषगुप्तिः"
# right key: the encrypted manifest is recognised, the marker is put back and the engine says so
tde_has "$TDE_NOMARK" "गुप्तचिह्नम् | पुनःस्थापितम्" status
grep -q "वृक्षकुञ्ज्यः 301 " "$TEST_DIR/tde.cli"
[ "$(wc -c < "$TDE_NOMARK/कोषगुप्तिः" | tr -d ' ')" -eq 56 ]
tde_cli "$TDE_NOMARK" status; ! grep -q "पुनःस्थापितम्" "$TEST_DIR/tde.cli"
tde_has "$TDE_NOMARK" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" tde-status
# another key and no marker: refused as a wrong key before anything is written
rm "$TDE_NOMARK/कोषगुप्तिः"
cp "$TEST_DIR/tde_other/kosha_master.pem" "$TDE_NOMARK/kosha_master.pem"
TDE_SUM6="$(tde_sums "$TDE_NOMARK")"
tde_has "$TDE_NOMARK" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" status
tde_has "$TDE_NOMARK" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" insert 9600 1 1
tde_cli "$TDE_NOMARK" auth-unlock wombatadmin
[ "$(tde_sums "$TDE_NOMARK")" = "$TDE_SUM6" ]
# no key and no marker: a new key is NOT made over the encrypted files
rm "$TDE_NOMARK/kosha_master.pem"
TDE_SUM7="$(tde_sums "$TDE_NOMARK")"
tde_has "$TDE_NOMARK" "मुख्यकुञ्जीनिर्माणम् | 0 | गुप्तचिह्नम्अस्ति" tde-init "$TDE_SECRET4"
[ ! -e "$TDE_NOMARK/kosha_master.pem" ]
[ "$(tde_sums "$TDE_NOMARK")" = "$TDE_SUM7" ]

# 12. tde-status / tde-encrypt cover a file over 2 MB and the segment / chunk / totals files of a grown
#     table store (files with those names are placed in the directory; these commands do not parse them)
TDE_BIG="$TEST_DIR/tde_big"
mkdir -p "$TDE_BIG"
tde_has "$TDE_BIG" "निवेशाः 100 " bench-ops 100
head -c 2500000 /dev/urandom > "$TDE_BIG/कोषपाठः"
head -c 5000 /dev/urandom > "$TDE_BIG/कोषसारणीखण्डः०"
head -c 5000 /dev/urandom > "$TDE_BIG/कोषसारणीखण्डः१०२३"
head -c 4096 /dev/urandom > "$TDE_BIG/कोषसारणीदत्तम्७"
head -c 4096 /dev/urandom > "$TDE_BIG/कोषसारणीदत्तम्२०४७"
head -c 40 /dev/urandom > "$TDE_BIG/कोषसारणीशीर्षम्"
cp -R "$TDE_BIG" "$TEST_DIR/tde_big_plain"
TDE_BIG_FILES="कोषपाठः कोषसारणीखण्डः० कोषसारणीखण्डः१०२३ कोषसारणीदत्तम्७ कोषसारणीदत्तम्२०४७ कोषसारणीशीर्षम्"
tde_has "$TDE_BIG" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
tde_has "$TDE_BIG" "गुप्तपत्रम् | कोषपाठः | 1" tde-status
tde_has "$TDE_BIG" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" tde-encrypt
for TDE_F in $TDE_BIG_FILES; do
    grep -q "गुप्तपत्रम् | $TDE_F | 1" "$TEST_DIR/tde.cli" || { echo "not converted: $TDE_F" >&2; false; }
    [ "$(wc -c < "$TDE_BIG/$TDE_F" | tr -d ' ')" -eq $(( $(wc -c < "$TEST_DIR/tde_big_plain/$TDE_F" | tr -d ' ') + 56 )) ]
done
tde_all_enc "$TDE_BIG"
tde_has "$TDE_BIG" "गुप्तपत्रम् | कोषपाठः | 2" tde-status
grep -q "गुप्तपत्रम् | कोषसारणीखण्डः१०२३ | 2" "$TEST_DIR/tde.cli"
grep -q "गुप्तपत्रम् | कोषसारणीदत्तम्२०४७ | 2" "$TEST_DIR/tde.cli"
grep -q "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" "$TEST_DIR/tde.cli"
# one flipped octet 2.2 MB into the large file is found
cp "$TDE_BIG/कोषपाठः" "$TEST_DIR/tde_big.keep"
TDE_BYTE="$(xxd -p -s 2200000 -l 1 "$TDE_BIG/कोषपाठः")"
if [ "$TDE_BYTE" = "5a" ]; then printf '\xa5' > "$TEST_DIR/tde.byte"; else printf '\x5a' > "$TEST_DIR/tde.byte"; fi
dd if="$TEST_DIR/tde.byte" of="$TDE_BIG/कोषपाठः" bs=1 seek=2200000 conv=notrunc 2>/dev/null
tde_has "$TDE_BIG" "गुप्तपत्रम् | कोषपाठः | 3" tde-status
cp "$TEST_DIR/tde_big.keep" "$TDE_BIG/कोषपाठः"
# rekey and decrypt carry the large and the numbered files too; decrypted, they are the original octets
tde_has "$TDE_BIG" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey "$TDE_SECRET3"
grep -q "गुप्तपत्रम् | कोषपाठः | 1" "$TEST_DIR/tde.cli"
grep -q "गुप्तपत्रम् | कोषसारणीखण्डः१०२३ | 1" "$TEST_DIR/tde.cli"
python3 tools/tde/check_files.py "$TDE_BIG" > "$TEST_DIR/tde.check"
grep -q "^कोषसारणीदत्तम्२०४७ | 4096 | ok$" "$TEST_DIR/tde.check"
grep -q "^कोषपाठः | 2500000 | ok$" "$TEST_DIR/tde.check"
grep -q "^checked [0-9]* | mismatches 0$" "$TEST_DIR/tde.check"
tde_has "$TDE_BIG" "गुप्तविमोचनम् | 1 | 0" tde-decrypt
for TDE_F in $TDE_BIG_FILES कोषपृष्ठम्३ कोषवृक्षः; do
    cmp -s "$TDE_BIG/$TDE_F" "$TEST_DIR/tde_big_plain/$TDE_F" || { echo "differs after decrypt: $TDE_F" >&2; false; }
done

# 13. tde-rekey with the key file in the data directory: refused where it cannot run, interrupted after the
#     files (`stop1` stops there, as a crash would), not served meanwhile, completed by running it again
TDE_RK="$TEST_DIR/tde_rekey"
cp -R "$TDE_AUTH" "$TDE_RK"
cp -R "$TDE_AUTH" "$TEST_DIR/tde_rekey_before"
cp "$TDE_RK/kosha_master.pem" "$TEST_DIR/tde_rk_old.pem"
tde_has "$TDE_AUTH_PLAIN" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 2" tde-rekey "$TDE_SECRET3"      # no key loaded
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 5" tde-rekey                            # no new key given
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 1" tde-rekey "$TDE_SECRET3" stop1
[ -s "$TDE_RK/kosha_master.new.pem" ]
cmp -s "$TDE_RK/kosha_master.pem" "$TEST_DIR/tde_rk_old.pem"
# every file is under the new key now, the marker still names the old one, the journal says "pending"
python3 tools/tde/check_files.py "$TDE_RK" "$TDE_RK/kosha_master.pem" "$TDE_RK/kosha_master.new.pem" > "$TEST_DIR/tde.check"
grep -q "^rekey | tde-rekey pending" "$TEST_DIR/tde.check"
grep -q "^कोषसूची | [0-9]* | ok (key 2)$" "$TEST_DIR/tde.check"
grep -q "^checked [0-9]* | mismatches 0$" "$TEST_DIR/tde.check"
if python3 tools/tde/check_files.py "$TDE_RK" > /dev/null; then false; fi
# three files put back as they were before (old key): the state a crash in the middle of the walk leaves
for TDE_F in कोषपृष्ठम्३ कोषअधिकारः कोषसूची; do cp "$TEST_DIR/tde_rekey_before/$TDE_F" "$TDE_RK/$TDE_F"; done
TDE_SUM8="$(tde_sums "$TDE_RK")"
tde_has "$TDE_RK" "गुप्तकोषः | 7 | क्रियाअपूर्णा" status
tde_has "$TDE_RK" "गुप्तकोषः | 7 | क्रियाअपूर्णा" insert 9601 1 1
tde_has "$TDE_RK" "मुख्यकुञ्जीनिर्माणम् | 0 | गुप्तचिह्नम्अस्ति" tde-init "$TDE_SECRET4"
tde_has "$TDE_RK" "गुप्तविमोचनम् | 0 | 3" tde-decrypt
if [ -n "$PG_BIN" ]; then
    tde_psql "$TDE_RK" 16402 "SELECT COUNT(*) FROM t;" "INSERT INTO t VALUES (9602, 1, 1);" | grep -q "FATAL:  data directory is encrypted"
fi
# a new key other than the one the rekey was started with is refused
cp "$TDE_RK/kosha_master.new.pem" "$TEST_DIR/tde_rk_new.pem"
cp "$TEST_DIR/tde_other/kosha_master.pem" "$TDE_RK/kosha_master.new.pem"
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 7" tde-rekey
cp "$TEST_DIR/tde_rk_new.pem" "$TDE_RK/kosha_master.new.pem"
[ "$(tde_sums "$TDE_RK")" = "$TDE_SUM8" ]
# run again: the three old-key files move (1), the others are already there (2), the key file is replaced
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey
grep -q "गुप्तपत्रम् | कोषपृष्ठम्३ | 1" "$TEST_DIR/tde.cli"
grep -q "गुप्तपत्रम् | कोषसूची | 1" "$TEST_DIR/tde.cli"
grep -q "गुप्तपत्रम् | कोषपृष्ठम्२ | 2" "$TEST_DIR/tde.cli"
cmp -s "$TDE_RK/kosha_master.pem" "$TEST_DIR/tde_rk_new.pem"
if grep -q "BEGIN" "$TDE_RK/kosha_master.new.pem"; then false; fi
tde_has "$TDE_RK" "वृक्षकुञ्ज्यः 301 " status
tde_has "$TDE_RK" "मानम् 1234605616436508552 " find 9001
tde_has "$TDE_RK" "wombatadmin 64" auth-weak
tde_has "$TDE_RK" "नीतिः | 1 | 1" auth-policy
# the audit chain key did not change with the master key: the head recorded before the rekey still verifies
tde_has "$TDE_RK" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
tde_all_enc "$TDE_RK"
python3 tools/tde/check_files.py "$TDE_RK" > "$TEST_DIR/tde.check"
grep -q "^marker | bound | epoch [0-9]* | key ok$" "$TEST_DIR/tde.check"
if grep -q "^rekey |" "$TEST_DIR/tde.check"; then false; fi
grep -q "^plain | 0$" "$TEST_DIR/tde.check"
grep -q "^checked [0-9]* | mismatches 0$" "$TEST_DIR/tde.check"
# the old key opens nothing any more
if python3 tools/tde/check_files.py "$TDE_RK" "$TEST_DIR/tde_rk_old.pem" > "$TEST_DIR/tde.check"; then false; fi
grep -q "^marker | bound | epoch [0-9]* | KEY MISMATCH$" "$TEST_DIR/tde.check"
cp "$TDE_RK/kosha_master.pem" "$TEST_DIR/tde_rk_new.keep"
cp "$TEST_DIR/tde_rk_old.pem" "$TDE_RK/kosha_master.pem"
tde_has "$TDE_RK" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" status
cp "$TEST_DIR/tde_rk_new.keep" "$TDE_RK/kosha_master.pem"
# a second rekey, stopped after the key file was replaced (`stop3`): the loaded key is already the new one
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 1" tde-rekey "$TDE_SECRET4" stop3
if cmp -s "$TDE_RK/kosha_master.pem" "$TEST_DIR/tde_rk_new.keep"; then false; fi
tde_has "$TDE_RK" "गुप्तकोषः | 7 | क्रियाअपूर्णा" status
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey
tde_has "$TDE_RK" "वृक्षकुञ्ज्यः 301 " status
tde_has "$TDE_RK" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
# the same key again is refused
cp "$TDE_RK/kosha_master.pem" "$TDE_RK/kosha_master.new.pem"
tde_has "$TDE_RK" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 6" tde-rekey
printf 'moved\n' > "$TDE_RK/kosha_master.new.pem"

# 14. tde-rekey with both keys outside the data directory: the machine's input window holds the old key
#     followed by the new one; no key is written into the directory at any point
TDE_XK="$TEST_DIR/tde_xkey"
cp -R "$TDE_AUTH" "$TDE_XK"
mv "$TDE_XK/kosha_master.pem" "$TEST_DIR/tde_x_old.pem"
cp "$TEST_DIR/tde_other/kosha_master.pem" "$TEST_DIR/tde_x_new.pem"
cat "$TEST_DIR/tde_x_old.pem" "$TEST_DIR/tde_x_new.pem" > "$TEST_DIR/tde_x_both.pem"
tde_xcli() {  # tde_xcli <dir> <key file handed over through the input window> <command...>
    local dir="$1" key="$2"; shift 2
    YANTRA_INPUT="$key" YANTRA_INPUT_NAME=kosha_master.pem YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$TEST_DIR/tde.cli" 2>&1 || true
}
tde_xhas() { local dir="$1" key="$2" pat="$3"; shift 3; tde_xcli "$dir" "$key" "$@"; grep -q "$pat" "$TEST_DIR/tde.cli"; }
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_old.pem" "वृक्षकुञ्ज्यः 301 " status
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_both.pem" "वृक्षकुञ्ज्यः 301 " status           # the first block is the key in use
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_old.pem" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 5" tde-rekey
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_both.pem" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 1" tde-rekey stop1
cp -R "$TDE_XK" "$TEST_DIR/tde_xkey_b"
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_old.pem" "गुप्तकोषः | 7 | क्रियाअपूर्णा" status
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_both.pem" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey
grep -q "नवकुञ्जीस्रोतः | 1 | बाह्यकुञ्जी 1" "$TEST_DIR/tde.cli"
[ ! -e "$TDE_XK/kosha_master.pem" ]
[ ! -e "$TDE_XK/kosha_master.new.pem" ]
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_new.pem" "वृक्षकुञ्ज्यः 301 " status
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_new.pem" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
tde_xhas "$TDE_XK" "$TEST_DIR/tde_x_old.pem" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" status
python3 tools/tde/check_files.py "$TDE_XK" "$TEST_DIR/tde_x_new.pem" | grep -q "^checked [0-9]* | mismatches 0$"
# the interrupted copy, completed with the new key alone (every file already opens with it)
tde_xhas "$TEST_DIR/tde_xkey_b" "$TEST_DIR/tde_x_new.pem" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey
tde_xhas "$TEST_DIR/tde_xkey_b" "$TEST_DIR/tde_x_new.pem" "वृक्षकुञ्ज्यः 301 " status
# ... but not while a file still needs the old key: nothing is finished, both keys are asked for
cp -R "$TDE_AUTH" "$TEST_DIR/tde_xkey_c"
rm "$TEST_DIR/tde_xkey_c/kosha_master.pem"
tde_xhas "$TEST_DIR/tde_xkey_c" "$TEST_DIR/tde_x_both.pem" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 1" tde-rekey stop1
cp "$TDE_AUTH/कोषपृष्ठम्३" "$TEST_DIR/tde_xkey_c/कोषपृष्ठम्३"
tde_xhas "$TEST_DIR/tde_xkey_c" "$TEST_DIR/tde_x_new.pem" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 8" tde-rekey
tde_xhas "$TEST_DIR/tde_xkey_c" "$TEST_DIR/tde_x_new.pem" "गुप्तकोषः | 7 | क्रियाअपूर्णा" status
tde_xhas "$TEST_DIR/tde_xkey_c" "$TEST_DIR/tde_x_both.pem" "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0" tde-rekey
tde_xhas "$TEST_DIR/tde_xkey_c" "$TEST_DIR/tde_x_new.pem" "वृक्षकुञ्ज्यः 301 " status

# 15. tde-decrypt: back to plain files (restartable), the marker says "decrypted on purpose", the directory
#     stays plain with the key still present, and tde-encrypt binds it again
TDE_DEC="$TEST_DIR/tde_dec"
cp -R "$TDE_RK" "$TDE_DEC"
tde_has "$TDE_DEC" "गुप्तविमोचनम् | 0 | 1" tde-decrypt stop1
tde_has "$TDE_DEC" "गुप्तकोषः | 7 | क्रियाअपूर्णा" status
tde_has "$TDE_DEC" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 3" tde-rekey "$TDE_SECRET3"
cp "$TDE_RK/कोषपृष्ठम्३" "$TDE_DEC/कोषपृष्ठम्३"                                  # one file still encrypted
tde_has "$TDE_DEC" "गुप्तविमोचनम् | 1 | 0" tde-decrypt
grep -q "गुप्तपत्रम् | कोषपृष्ठम्३ | 1" "$TEST_DIR/tde.cli"
grep -q "गुप्तपत्रम् | कोषपृष्ठम्२ | 2" "$TEST_DIR/tde.cli"
[ "$(wc -c < "$TDE_DEC/कोषगुप्तिः" | tr -d ' ')" -eq 16 ]
[ "$(tde_magic "$TDE_DEC/कोषगुप्तिः")" = "4b4f534841544450" ]
for TDE_P in "$TDE_DEC"/कोष* ; do
    case "$(basename "$TDE_P")" in कोषलेखकुञ्जी) continue ;; esac     # the kept audit-chain key stays sealed
    [ "$(tde_magic "$TDE_P")" != "$TDE_ENC_MAGIC" ] || { echo "still encrypted: $TDE_P" >&2; false; }
done
[ "$(tde_magic "$TDE_DEC/कोषलेखकुञ्जी")" = "$TDE_ENC_MAGIC" ]
tde_hex_in "$TDE_DEC" "8877665544332211"
grep -a -q "wombatadmin" "$TDE_DEC/कोषसुरक्षालेखः"
[ "$(tde_magic "$TDE_DEC/कोषअधिकारः")" = "4155544800000000" ]
for TDE_F in कोषपृष्ठम्३ कोषवृक्षः कोषविभागः; do cmp -s "$TDE_DEC/$TDE_F" "$TDE_AUTH_PLAIN/$TDE_F" || { echo "differs from the plain twin: $TDE_F" >&2; false; }; done
tde_has "$TDE_DEC" "वृक्षकुञ्ज्यः 301 " status
tde_has "$TDE_DEC" "wombatadmin 64" auth-weak
tde_has "$TDE_DEC" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
tde_has "$TDE_DEC" "गुप्तदशा | 1 | " tde-status
grep -q "गुप्तसारः | अगुप्तानि [1-9][0-9]* | गुप्तानि 1 | दोषाः 0" "$TEST_DIR/tde.cli"
# writes stay plain although the key is there; a new key cannot be made over it; a second decrypt has nothing to do
tde_has "$TDE_DEC" "निवेशःसफलः 9700" insert 9700 81985529216486895 2
tde_hex_in "$TDE_DEC" "efcdab8967452301"
[ "$(tde_magic "$TDE_DEC/कोषसूची")" != "$TDE_ENC_MAGIC" ]
tde_has "$TDE_DEC" "मुख्यकुञ्जीनिर्माणम् | 0 | गुप्तचिह्नम्अस्ति" tde-init "$TDE_SECRET4"
tde_has "$TDE_DEC" "गुप्तविमोचनम् | 0 | 4" tde-decrypt
# tde-encrypt: encrypted again under the same key
tde_has "$TDE_DEC" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि [0-9]* | दोषाः 0" tde-encrypt
grep -q "गुप्तदशा | 2 | " "$TEST_DIR/tde.cli"
[ "$(wc -c < "$TDE_DEC/कोषगुप्तिः" | tr -d ' ')" -eq 56 ]
tde_all_enc "$TDE_DEC"
if tde_hex_in "$TDE_DEC" "efcdab8967452301"; then false; fi
if grep -a -q "wombatadmin" "$TDE_DEC"/*; then false; fi
tde_has "$TDE_DEC" "मानम् 81985529216486895 " find 9700
tde_has "$TDE_DEC" "wombatadmin 64" auth-weak
tde_has "$TDE_DEC" "लेखपरीक्षा | 1 | [0-9]* | 1$" audit-verify $TDE_HEAD
python3 tools/tde/check_files.py "$TDE_DEC" | grep -q "^checked [0-9]* | mismatches 0$"
echo "✓ Test 33b: roles/rules/audit/policy/proxy key encrypted, v0.9.6 role catalog migrated, removed marker noticed, files over 2 MB and table-store segment/chunk names covered, tde-rekey (key in the directory and keys outside, interrupted and resumed, audit heads kept) & tde-decrypt / re-encrypt verified!"
echo "✓ Test 33: data files at rest (all 64 pages, manifest, WAL, index, TEXT, dynamic tables, vectors, graph: KOSHATDE + HMAC tag; restart, ARIES, missing/wrong key refused, tamper detected, plain-to-encrypted migration, kosha-serve --key-file) verified!"
