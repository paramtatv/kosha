# Data files at rest. Sourced by tests/run_tests.sh (uses TEST_DIR, PG_BIN). TCP ports 15700-15729.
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
tde_hex_in() { local f; for f in "$1"/*; do [ -f "$f" ] || continue; if xxd -p "$f" | tr -d '\n' | grep -q "$2"; then return 0; fi; done; return 1; }
# every data file is an encrypted image (the marker has its own magic, the key and host files are not data)
tde_all_enc() {
    local f n=0
    for f in "$1"/कोष* "$1"/प्रतिकृतिलेखः; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in कोषगुप्तिः|कोषअधिकारः|कोषपरिमण्डलः|कोषसुरक्षालेखः|कोषसत्रगणकः|कोषनीतिः|कोषजालताला|कोषप्रतिनिधिकुञ्जी|कोषप्रतिनिधिगणकः) continue ;; esac
        [ "$(xxd -p -l 8 "$f")" = "4b4f534841544445" ] || { echo "not encrypted: $f" >&2; return 1; }
        n=$((n + 1))
    done
    [ "$n" -gt 0 ]
}
TDE_SECRET="$(head -c 32 /dev/urandom | xxd -p -c 64)"
TDE_SECRET2="$(head -c 32 /dev/urandom | xxd -p -c 64)"

# 1. a key first, then 6,000 rows in one bulk load: 8 home pages + overflow pages 8..11, all encrypted
tde_has "$TDE_DIR" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$TDE_SECRET"
[ -s "$TDE_DIR/kosha_master.pem" ] && [ "$(wc -c < "$TDE_DIR/कोषगुप्तिः" | tr -d ' ')" -eq 48 ]
[ "$(xxd -p -l 8 "$TDE_DIR/कोषगुप्तिः")" = "4b4f53484154444d" ]
tde_has "$TDE_DIR" "निवेशाः 6000 | अन्वेषणानि 20000 | योगफलम् 1091630000 | लिखितपृष्ठानि 12" bench-ops 6000
tde_has "$TDE_PLAIN" "निवेशाः 6000 | अन्वेषणानि 20000 | योगफलम् 1091630000 | लिखितपृष्ठानि 12" bench-ops 6000
[ -f "$TDE_DIR/कोषपृष्ठम्११" ] && [ ! -e "$TDE_DIR/कोषपृष्ठम्१२" ]
# an encrypted file is its plain twin plus 56 octets (24 header + 32 tag)
[ "$(wc -c < "$TDE_DIR/कोषपृष्ठम्११" | tr -d ' ')" -eq $(( $(wc -c < "$TDE_PLAIN/कोषपृष्ठम्११" | tr -d ' ') + 56 )) ]
[ "$(wc -c < "$TDE_DIR/कोषपृष्ठम्०" | tr -d ' ')" -eq $(( $(wc -c < "$TDE_PLAIN/कोषपृष्ठम्०" | tr -d ' ') + 56 )) ]
tde_all_enc "$TDE_DIR"
# an independent implementation (Python: RFC 8439 ChaCha20 checked against the RFC vector, hmac module) decrypts
# every file and recomputes every tag: 16 files, overflow pages and the 144 KB index included
python3 tools/tde/check_files.py "$TDE_DIR" > "$TEST_DIR/tde.check"
grep -q "^checked 16 | mismatches 0$" "$TEST_DIR/tde.check"
# a fresh process decrypts everything: same answers as the plain twin
tde_has "$TDE_DIR" "वृक्षकुञ्ज्यः 6000 " status
tde_has "$TDE_DIR" "पङ्क्तिगणः 6000 | योगफलम् 330045000" select 0
tde_has "$TDE_DIR" "वृक्षप्राप्तम् 5999 | पृष्ठम् 11 | मानम् 99985 " find 5999
# a single-row transaction with a distinctive value (0x1122334455667788) lands in overflow page 11
tde_has "$TDE_DIR" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
tde_has "$TDE_PLAIN" "निवेशःसफलः 9001" insert 9001 1234605616436508552 3
tde_has "$TDE_DIR" "वृक्षप्राप्तम् 9001 | पृष्ठम् 11 | मानम् 1234605616436508552 " find 9001
tde_hex_in "$TDE_PLAIN" "8877665544332211"
! tde_hex_in "$TDE_DIR" "8877665544332211"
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
        YANTRA_STEPS=4000000000 yantra-run --files "$dir" --record-events "$TEST_DIR/tde.log" --listen "127.0.0.1:$port" build/kosha_pg.elf > "$TEST_DIR/tde.out" 2> "$TEST_DIR/tde.err" &
        local pid=$!
        for _ in $(seq 1 400); do
            if grep -q "socket: listening" "$TEST_DIR/tde.err" 2>/dev/null; then break; fi
            sleep 0.05
        done
        "$PG_BIN/psql" "host=127.0.0.1 port=$port user=paramtatv dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    # 2. the pgwire server on the encrypted directory: rows in overflow pages, TEXT, a dynamic table,
    #    vectors and graph data, each with a value that is easy to find in a plain file
    tde_load() {  # the same statements for the encrypted directory and its plain twin
        tde_psql "$1" "$2" "SELECT COUNT(*) FROM t;" "SELECT * FROM t WHERE id = 5999;" \
            "INSERT INTO t VALUES (7001, 777, 3);" "UPDATE t SET val1 = 123456 WHERE id = 5999;" \
            "UPDATE t SET name = 'गुप्तपाठः-ZEBRA-7731' WHERE id = 7001;" \
            "CREATE TABLE vault (id BIGINT, note TEXT);" "INSERT INTO vault VALUES (1, 'QUOKKA-DYN-5519');" \
            "INSERT INTO vecs VALUES (101, '[31337, 20, 30, 40]');" "INSERT INTO vecs VALUES (102, '[12, 19, 31, 38]');" \
            "SELECT * FROM cypher('g', \$\$ CREATE (:Scholar {id: 101, val: 48879}) \$\$) AS (v agtype);" \
            "SELECT * FROM cypher('g', \$\$ CREATE (:Scholar {id: 102, val: 7}) \$\$) AS (v agtype);" \
            "SELECT * FROM cypher('g', \$\$ CREATE (101)-[:KNOWS {w: 3}]->(102) \$\$) AS (e agtype);" \
            "SELECT * FROM t WHERE id = 5999;" "SELECT COUNT(*) FROM t;"
    }
    TDE_PG="$(tde_load "$TDE_DIR" 15700)"
    TDE_PG_PLAIN="$(tde_load "$TDE_PLAIN" 15701)"
    [ "$TDE_PG" = "$TDE_PG_PLAIN" ]
    echo "$TDE_PG" | grep -qx "5999|99985|5"
    echo "$TDE_PG" | grep -qx "5999|123456|5"
    echo "$TDE_PG" | grep -q "^6002|"
    tde_all_enc "$TDE_DIR"
    [ -f "$TDE_DIR/कोषपाठः" ] && [ -f "$TDE_DIR/कोषसारणयः" ] && [ -f "$TDE_DIR/कोषसदिशः" ] && [ -f "$TDE_DIR/कोषआलेखः" ]
    # at rest: each recognisable value is in the plain twin and in no file of the encrypted directory
    grep -a -q "ZEBRA-7731" "$TDE_PLAIN"/* && ! grep -a -q "ZEBRA-7731" "$TDE_DIR"/*
    grep -a -q "QUOKKA-DYN-5519" "$TDE_PLAIN"/* && ! grep -a -q "QUOKKA-DYN-5519" "$TDE_DIR"/*
    tde_hex_in "$TDE_PLAIN" "697a000000000000" && ! tde_hex_in "$TDE_DIR" "697a000000000000"      # vector component 31337
    tde_hex_in "$TDE_PLAIN" "efbe000000000000" && ! tde_hex_in "$TDE_DIR" "efbe000000000000"      # vertex value 48879
    tde_hex_in "$TDE_PLAIN" "40e2010000000000" && ! tde_hex_in "$TDE_DIR" "40e2010000000000"      # val1 123456
    ! tde_hex_in "$TDE_DIR" "8877665544332211"
    # 3. restart: the server and the CLI engine both read back what the other wrote
    TDE_PG2="$(tde_psql "$TDE_DIR" 15702 "SELECT COUNT(*) FROM t;" "SELECT id, val1, name FROM t WHERE id = 7001;" \
        "SELECT * FROM vault;" "SELECT id, dist FROM vecs ORDER BY emb <-> '[31337, 20, 30, 40]' LIMIT 1;" \
        "SELECT * FROM cypher('g', \$\$ MATCH (a {id: 101})-[:KNOWS*1..2]->(b) RETURN b \$\$) AS (v agtype);" \
        "SELECT * FROM t WHERE id = 9001;")"
    echo "$TDE_PG2" | grep -q "^6002|"
    echo "$TDE_PG2" | grep -qx "7001|777|गुप्तपाठः-ZEBRA-7731"
    echo "$TDE_PG2" | grep -q "QUOKKA-DYN-5519"
    echo "$TDE_PG2" | grep -qx "101|0"
    echo "$TDE_PG2" | grep -qx "102|1|7"
    echo "$TDE_PG2" | grep -qx "9001|1234605616436508552|3"
    tde_has "$TDE_DIR" "वृक्षप्राप्तम् 7001 | पृष्ठम् 11 | मानम् 777 " find 7001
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
! grep -q "वृक्षकुञ्ज्यः" "$TEST_DIR/tde.cli"
tde_has "$TDE_DIR" "गुप्तकोषः | 3 | कुञ्जीनास्ति" insert 9500 1 1
tde_has "$TDE_DIR" "गुप्तकोषः | 3 | कुञ्जीनास्ति"
tde_has "$TDE_DIR" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 0 | दोषाः [1-9]" tde-status
if [ -n "$PG_BIN" ]; then
    tde_psql "$TDE_DIR" 15703 "SELECT COUNT(*) FROM t;" "INSERT INTO t VALUES (9501, 1, 1);" | grep -q "FATAL:  data directory is encrypted and the master key is missing"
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
    tde_psql "$TDE_DIR" 15704 "SELECT COUNT(*) FROM t;" | grep -q "FATAL:  data directory is encrypted and the master key is missing or is not the key"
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
        tde_psql "$TDE_BAD" 15705 "SELECT COUNT(*) FROM t;" "INSERT INTO t VALUES (9505, 1, 1);" | grep -q "FATAL:  encrypted data file failed its integrity check"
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
! tde_hex_in "$TDE_MIG" "8877665544332211"
tde_has "$TDE_MIG" "वृक्षकुञ्ज्यः 4502 " status
tde_has "$TDE_MIG" "वृक्षप्राप्तम् 9001 | पृष्ठम् 8 | मानम् 1234605616436508552 " find 9001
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
    ! grep -a -q "OKAPI-4417" "$TDE_DIR"/*
    # started some other way, without the key: refused; nothing changes
    TDE_SUM5="$(tde_sums "$TDE_DIR")"
    tde_psql "$TDE_DIR" 15707 "SELECT COUNT(*) FROM t;" | grep -q "FATAL:  data directory is encrypted and the master key is missing"
    [ "$(tde_sums "$TDE_DIR")" = "$TDE_SUM5" ]
    TDE_SRV2="$(tde_serve 15708 "SELECT id, val1, name FROM t WHERE id = 7002;")"
    echo "$TDE_SRV2" | grep -qx "7002|4660|बाह्यकुञ्जी-OKAPI-4417"
    mv "$TDE_OUT/master.pem" "$TDE_DIR/kosha_master.pem"
fi
echo "✓ Test 33: data files at rest (pages incl. overflow, manifest, WAL, index, TEXT, dynamic tables, vectors, graph: KOSHATDE + HMAC tag; restart, ARIES, missing/wrong key refused, tamper detected, plain-to-encrypted migration, kosha-serve --key-file) verified!"
