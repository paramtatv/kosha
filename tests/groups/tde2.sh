# Data files at rest, v0.9.8. Sourced by tests/run_tests.sh (uses TEST_DIR, PG_BIN). TCP ports 16450-16499.
#   format 3 (Poly1305 inside the HMAC tag), the write-order table and rollback detection, the format number in
#   the refusal of a newer directory, the way down to v0.9.7 and back, kosha-serve --rekey / --decrypt /
#   --encrypt, no key copy beside the server, and the password-change policy for weak verifiers.
T2="$TEST_DIR/tde2"
mkdir -p "$T2"
t2_cli() {  # t2_cli <dir> <command...>: output in $T2/cli
    local dir="$1"; shift
    YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$T2/cli" 2>&1 || true
}
t2_has() { local dir="$1" pat="$2"; shift 2; t2_cli "$dir" "$@"; grep -a -q "$pat" "$T2/cli"; }
t2_xcli() {  # t2_xcli <dir> <key file for the input window> <command...>
    local dir="$1" key="$2"; shift 2
    YANTRA_INPUT="$key" YANTRA_INPUT_NAME=kosha_master.pem YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" > "$T2/cli" 2>&1 || true
}
t2_xhas() { local dir="$1" key="$2" pat="$3"; shift 3; t2_xcli "$dir" "$key" "$@"; grep -a -q "$pat" "$T2/cli"; }
t2_not() { if "$@"; then return 1; fi; }   # `! cmd` never fails a `set -e` script; this does
t2_copy() { mkdir -p "$2"; cp "$1"/* "$1"/.[!.]* "$2"/ 2>/dev/null || true; }
T2_S1="$(head -c 32 /dev/urandom | xxd -p -c 64)"
T2_S2="$(head -c 32 /dev/urandom | xxd -p -c 64)"
T2_ORDER="गुप्तक्रमाः"

# 1. format 3: header octet 15 is 3, the marker has format 3 and the write-order table is beside it; the
#    independent check (Python: ChaCha20 and Poly1305 from RFC 8439, hmac module) opens every file
T2_D="$T2/d"; mkdir -p "$T2_D"
t2_has "$T2_D" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$T2_S1"
t2_has "$T2_D" "निवेशाः 300 " bench-ops 300
t2_has "$T2_D" "निवेशःसफलः 9001" insert 9001 111 3
[ "$(xxd -p -s 15 -l 1 "$T2_D/कोषपृष्ठम्०")" = "03" ]
[ "$(xxd -p -s 48 -l 8 "$T2_D/कोषगुप्तिः")" = "0300000000000000" ]
[ -s "$T2_D/$T2_ORDER" ]
[ "$(xxd -p -l 8 "$T2_D/$T2_ORDER")" = "4b4f534841544445" ]
# v0.9.23: 300 rows from the CLI are on all 64 pages, so a directory here has 64 page files and 5 others
# (up to v0.9.22: 8 page files, 12 to 14 files in all); the v0.9.7 engine does not count the write-order
# table (68); after kosha-serve --rekey the pinned audit-chain key (कोषलेखकुञ्जी) is one file more (70)
python3 tools/tde/check_files.py "$T2_D" > "$T2/check"
grep -q "^order | [0-9]* recorded | next [0-9]* | older than recorded 0$" "$T2/check"
grep -q "^checked 69 | mismatches 0$" "$T2/check"

# 2. rollback: an older, perfectly valid copy of one file put back in place is refused (state 9, the file is
#    named), by the engine and by the independent check; nothing is served from the directory
t2_copy "$T2_D" "$T2/old"
t2_has "$T2_D" "निवेशःसफलः 9002" insert 9002 222 3
t2_copy "$T2_D" "$T2/roll"
T2_ROLLED=""
for T2_F in "$T2_D"/कोषपृष्ठम्*; do
    T2_B="$(basename "$T2_F")"
    if ! cmp -s "$T2_F" "$T2/old/$T2_B"; then cp "$T2/old/$T2_B" "$T2/roll/$T2_B"; T2_ROLLED="$T2_B"; break; fi
done
[ -n "$T2_ROLLED" ]
t2_has "$T2/roll" "गुप्तदोषः | 9 | $T2_ROLLED" find 9002
grep -a -q "गुप्तकोषः | 9 | " "$T2/cli" && t2_not grep -a -q "वृक्षप्राप्तम्" "$T2/cli"
t2_has "$T2/roll" "गुप्तकोषः | 9 | " insert 9003 1 1
t2_has "$T2/roll" "गुप्तदशा | 9 | " tde-status
python3 tools/tde/check_files.py "$T2/roll" > "$T2/check" && false
grep -q "^order | [0-9]* recorded | next [0-9]* | older than recorded 1$" "$T2/check"
grep -q "^checked 69 | mismatches 0$" "$T2/check"        # every tag is right: only the order gives it away
# the same file from the directory itself is fine
cp "$T2_D/$T2_ROLLED" "$T2/roll/$T2_ROLLED"
t2_has "$T2/roll" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
# every file rolled back but the table kept: refused as well
t2_copy "$T2/old" "$T2/roll2"; cp "$T2_D/$T2_ORDER" "$T2/roll2/$T2_ORDER"
t2_has "$T2/roll2" "गुप्तदोषः | 9 | " find 9001
# the table removed while the marker promises one: refused, the table is named
t2_copy "$T2_D" "$T2/notable"; rm "$T2/notable/$T2_ORDER"
t2_has "$T2/notable" "गुप्तदोषः | 9 | $T2_ORDER" find 9002
# a table that does not open (one octet changed): refused
t2_copy "$T2_D" "$T2/badtable"
printf '\x5a' | dd of="$T2/badtable/$T2_ORDER" bs=1 seek=70 conv=notrunc 2>/dev/null
t2_has "$T2/badtable" "गुप्तदोषः | 9 | $T2_ORDER" find 9002
python3 tools/tde/check_files.py "$T2/badtable" > "$T2/check" && false
grep -q "^order | DOES NOT OPEN" "$T2/check"

# 3. not a rollback: files that are newer than the table (the state a crash between writing a file and
#    recording it leaves), and crash recovery itself
t2_copy "$T2_D" "$T2/ahead"; cp "$T2/old/$T2_ORDER" "$T2/ahead/$T2_ORDER"
t2_has "$T2/ahead" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
t2_has "$T2/ahead" "निवेशःसफलः 9003" insert 9003 333 3
t2_has "$T2/ahead" "वृक्षप्राप्तम् 9003 " find 9003
python3 tools/tde/check_files.py "$T2/ahead" | grep -q "older than recorded 0$"
t2_copy "$T2_D" "$T2/crash"
t2_has "$T2/crash" "वृक्षकुञ्ज्यः" status
T2_BEFORE="$(sed -n 's/.*वृक्षकुञ्ज्यः \([0-9]*\) .*/\1/p' "$T2/cli")"
t2_has "$T2/crash" "दुर्घटनाप्रयोगः" crash-sim
t2_has "$T2/crash" "पुनर्प्राप्तिः | पुनःकृतम् 1 | प्रत्यावर्तितम् 1 " recover
t2_not grep -a -q "गुप्तदोषः" "$T2/cli"
t2_has "$T2/crash" "वृक्षकुञ्ज्यः $((T2_BEFORE + 1)) " status
t2_not grep -a -q "गुप्तदोषः" "$T2/cli"
python3 tools/tde/check_files.py "$T2/crash" > "$T2/check"
grep -q "older than recorded 0$" "$T2/check"
grep -q "| mismatches 0$" "$T2/check"

# the audit log: an older copy is a damaged log (audit-verify 0) as a log whose tag fails is; the data stays
# served and audit-reseal starts a new chain, as for any damaged log (the head recorded outside the directory,
# kosha-serve --anchor, also catches it)
t2_copy "$T2_D" "$T2/aud"
t2_has "$T2/aud" "अधिकारप्रारम्भः | 1" auth-init wombatadmin 'Wombat-Pass-1' 64
t2_has "$T2/aud" "लेखपरीक्षा | 1 | " audit-verify
cp "$T2/aud/कोषसुरक्षालेखः" "$T2/aud_log.old"
t2_has "$T2/aud" "नीतिः | 0 | 0" auth-policy 0 0
t2_not cmp -s "$T2/aud/कोषसुरक्षालेखः" "$T2/aud_log.old"
t2_has "$T2/aud" "लेखपरीक्षा | 1 | " audit-verify
cp "$T2/aud_log.old" "$T2/aud/कोषसुरक्षालेखः"
t2_has "$T2/aud" "लेखपरीक्षा | 0 | " audit-verify
t2_has "$T2/aud" "वृक्षप्राप्तम् 9002 " find 9002
t2_not grep -a -q "गुप्तदोषः" "$T2/cli"
python3 tools/tde/check_files.py "$T2/aud" > "$T2/check" && false
grep -q "^कोषसुरक्षालेखः | [0-9]* | ok | OLDER THAN RECORDED$" "$T2/check"
t2_has "$T2/aud" "लेखपुनर्मुद्रणम् | 1" audit-reseal
t2_has "$T2/aud" "लेखपरीक्षा | 1 | " audit-verify
python3 tools/tde/check_files.py "$T2/aud" | grep -q "older than recorded 0$"

# 4. a directory written by a later release (marker format 4): refused with the format number
t2_copy "$T2_D" "$T2/newer"
printf '\x04' | dd of="$T2/newer/कोषगुप्तिः" bs=1 seek=48 conv=notrunc 2>/dev/null
T2_SUM="$(cd "$T2/newer" && shasum ./* | shasum)"
t2_has "$T2/newer" "गुप्तदोषः | 8 | गुप्तरूपसङ्ख्या 4" find 9002
grep -a -q "गुप्तकोषः | 8 | " "$T2/cli" && t2_not grep -a -q "वृक्षप्राप्तम्" "$T2/cli"
t2_has "$T2/newer" "गुप्तकोषः | 8 | " insert 9005 1 1
[ "$(cd "$T2/newer" && shasum ./* | shasum)" = "$T2_SUM" ]

# 5. a directory in the form v0.9.7 wrote (format 0 images, marker format 2, no table) is read as it is and
#    moves to format 3 as files are written; tde-encrypt rewrites the rest
t2_copy "$T2_D" "$T2/v097"
python3 tools/tde/make_v097_files.py "$T2/v097" | grep -q "^v0.9.7 form written | 69 files$"
[ "$(xxd -p -s 15 -l 1 "$T2/v097/कोषपृष्ठम्०")" = "00" ]
[ ! -e "$T2/v097/$T2_ORDER" ]
t2_has "$T2/v097" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
t2_has "$T2/v097" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 69 | दोषाः 0" tde-status
python3 tools/tde/check_files.py "$T2/v097" | grep -q "^checked 69 | mismatches 0$"
t2_has "$T2/v097" "निवेशःसफलः 9004" insert 9004 444 3
[ "$(xxd -p -s 48 -l 8 "$T2/v097/कोषगुप्तिः")" = "0300000000000000" ]
[ -s "$T2/v097/$T2_ORDER" ]
t2_has "$T2/v097" "वृक्षप्राप्तम् 9004 " find 9004
t2_has "$T2/v097" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 69 | दोषाः 0" tde-encrypt
T2_OLDFORM=0
for T2_F in "$T2/v097"/कोष*; do
    case "$(basename "$T2_F")" in कोषगुप्तिः|कोषगुप्तक्रिया) continue ;; esac
    [ "$(xxd -p -s 15 -l 1 "$T2_F")" = "03" ] || T2_OLDFORM=$((T2_OLDFORM + 1))
done
[ "$T2_OLDFORM" -eq 0 ]
python3 tools/tde/check_files.py "$T2/v097" > "$T2/check"
grep -q "older than recorded 0$" "$T2/check"
grep -q "^checked 69 | mismatches 0$" "$T2/check"
# the real v0.9.7 engine, when this checkout has it in its history: it reads what the aid wrote, refuses a
# v0.9.8 directory, and the way down (tde-decrypt here, tde-encrypt there) and back up works
T2_OLD_ELF=""
if git cat-file -e 1abfc23:build/kosha_t1.elf 2>/dev/null; then
    git show 1abfc23:build/kosha_t1.elf > "$T2/v097.elf"
    T2_OLD_ELF="$T2/v097.elf"
fi
if [ -n "$T2_OLD_ELF" ]; then
    t2_old() { local dir="$1" pat="$2"; shift 2; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run "$T2_OLD_ELF" "$@" > "$T2/cli" 2>&1 || true; grep -a -q "$pat" "$T2/cli"; }
    t2_copy "$T2_D" "$T2/v097b"
    python3 tools/tde/make_v097_files.py "$T2/v097b" > /dev/null
    t2_old "$T2/v097b" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
    t2_copy "$T2_D" "$T2/down"
    t2_old "$T2/down" "गुप्तकोषः | 3 | " find 9002                       # v0.9.7 does not serve a v0.9.8 directory
    t2_has "$T2/down" "गुप्तविमोचनम् | 1 | 0" tde-decrypt
    t2_old "$T2/down" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
    t2_old "$T2/down" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 68 | दोषाः 0" tde-encrypt
    t2_old "$T2/down" "निवेशःसफलः 9006" insert 9006 666 3
    [ "$(xxd -p -s 15 -l 1 "$T2/down/कोषपृष्ठम्०")" = "00" ]
    t2_has "$T2/down" "वृक्षप्राप्तम् 9006 | पृष्ठम् [0-9]* | मानम् 666 " find 9006      # ... and up again
    t2_has "$T2/down" "निवेशःसफलः 9007" insert 9007 777 3
    t2_has "$T2/down" "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 69 | दोषाः 0" tde-encrypt
    python3 tools/tde/check_files.py "$T2/down" > "$T2/check"
    grep -q "older than recorded 0$" "$T2/check"
    grep -q "^checked 69 | mismatches 0$" "$T2/check"
    T2_DOWN_NOTE="v0.9.7 engine from git: reads the older form, refuses format 3, decrypt/encrypt down and up"
else
    T2_DOWN_NOTE="v0.9.7 engine not in this checkout's history: that part skipped"
fi

# 6. kosha-serve --rekey / --decrypt / --encrypt: the offline commands with the key outside the directory;
#    the journal of a finished run is removed, an interrupted run is finished by the same command and the
#    server does not start in between
T2_K="$T2/keys"; mkdir -p "$T2_K" "$T2/other"
t2_has "$T2/other" "मुख्यकुञ्जीनिर्माणम् | 1" tde-init "$T2_S2"
mv "$T2/other/kosha_master.pem" "$T2_K/new.pem"
t2_copy "$T2_D" "$T2/lr"; mv "$T2/lr/kosha_master.pem" "$T2_K/old.pem"
./scripts/kosha-serve --data "$T2/lr" --key-file "$T2_K/old.pem" --rekey "$T2_K/new.pem" > "$T2/serve.out" 2>&1
grep -q "every data file is now under the key in" "$T2/serve.out"
[ ! -e "$T2/lr/कोषगुप्तक्रिया" ]
[ ! -e "$T2/lr/kosha_master.pem" ]
[ ! -e "$T2/lr/kosha_master.new.pem" ]
python3 tools/tde/check_files.py "$T2/lr" "$T2_K/new.pem" > "$T2/check"
grep -q "older than recorded 0$" "$T2/check"
grep -q "^checked 70 | mismatches 0$" "$T2/check"
t2_xhas "$T2/lr" "$T2_K/new.pem" "वृक्षप्राप्तम् 9002 | पृष्ठम् [0-9]* | मानम् 222 " find 9002
t2_xhas "$T2/lr" "$T2_K/old.pem" "गुप्तकोषः | 4 | कुञ्जीभिन्ना" find 9002
# the old key no longer runs anything: exit 4, nothing changes
T2_SUM="$(cd "$T2/lr" && shasum ./* | shasum)"
T2_RC=0; ./scripts/kosha-serve --data "$T2/lr" --key-file "$T2_K/old.pem" --decrypt > "$T2/serve.out" 2>&1 || T2_RC=$?
[ "$T2_RC" -eq 4 ]
grep -q "decrypt NOT finished" "$T2/serve.out"
[ "$(cd "$T2/lr" && shasum ./* | shasum)" = "$T2_SUM" ]
# a rekey stopped after the first files (as a crash would): the launcher refuses to serve, --rekey finishes it
t2_copy "$T2_D" "$T2/li"; rm "$T2/li/kosha_master.pem"
cat "$T2_K/old.pem" "$T2_K/new.pem" > "$T2_K/both.pem"
t2_xhas "$T2/li" "$T2_K/both.pem" "गुप्तकुञ्जीपरिवर्तनम् | 0 | 1" tde-rekey stop1
[ -e "$T2/li/कोषगुप्तक्रिया" ]
T2_RC=0; ./scripts/kosha-serve --data "$T2/li" --port 16450 --key-file "$T2_K/old.pem" > "$T2/serve.out" 2>&1 || T2_RC=$?
[ "$T2_RC" -eq 2 ]
grep -q -- "--rekey" "$T2/serve.out"
./scripts/kosha-serve --data "$T2/li" --key-file "$T2_K/old.pem" --rekey "$T2_K/new.pem" > "$T2/serve.out" 2>&1
[ ! -e "$T2/li/कोषगुप्तक्रिया" ]
python3 tools/tde/check_files.py "$T2/li" "$T2_K/new.pem" | grep -q "^checked 70 | mismatches 0$"
t2_xhas "$T2/li" "$T2_K/new.pem" "वृक्षप्राप्तम् 9002 " find 9002
# --decrypt and --encrypt
./scripts/kosha-serve --data "$T2/lr" --key-file "$T2_K/new.pem" --decrypt > "$T2/serve.out" 2>&1
grep -q "every data file is plain now" "$T2/serve.out"
[ ! -e "$T2/lr/कोषगुप्तक्रिया" ]
[ "$(xxd -p -l 8 "$T2/lr/कोषपृष्ठम्०")" != "4b4f534841544445" ]
t2_xhas "$T2/lr" "$T2_K/new.pem" "वृक्षप्राप्तम् 9002 " find 9002
./scripts/kosha-serve --data "$T2/lr" --key-file "$T2_K/new.pem" --encrypt > "$T2/serve.out" 2>&1
grep -q "गुप्तसारः | अगुप्तानि 0 | गुप्तानि 70 | दोषाः 0" "$T2/serve.out"
python3 tools/tde/check_files.py "$T2/lr" "$T2_K/new.pem" > "$T2/check"
grep -q "older than recorded 0$" "$T2/check"
grep -q "^checked 70 | mismatches 0$" "$T2/check"
t2_xhas "$T2/lr" "$T2_K/new.pem" "वृक्षप्राप्तम् 9002 " find 9002
# with the key inside the directory: DATA/kosha_master.pem is replaced, no staging copy is left
t2_copy "$T2_D" "$T2/lin"
./scripts/kosha-serve --data "$T2/lin" --rekey "$T2_K/new.pem" > "$T2/serve.out" 2>&1
cmp -s "$T2/lin/kosha_master.pem" "$T2_K/new.pem"
[ ! -e "$T2/lin/kosha_master.new.pem" ]
[ ! -e "$T2/lin/कोषगुप्तक्रिया" ]
t2_has "$T2/lin" "वृक्षप्राप्तम् 9002 " find 9002
# refused while a launcher is serving the directory (a fresh .clock)
date +%s > "$T2/lin/.clock"
T2_RC=0; ./scripts/kosha-serve --data "$T2/lin" --decrypt > "$T2/serve.out" 2>&1 || T2_RC=$?
[ "$T2_RC" -ne 0 ]
[ "$(xxd -p -l 8 "$T2/lin/कोषपृष्ठम्०")" = "4b4f534841544445" ]
rm -f "$T2/lin/.clock"

if [ -n "$PG_BIN" ]; then
    t2_wait() { for _ in $(seq 1 600); do grep -q "socket: listening" "$1" 2>/dev/null && break; kill -0 "$2" 2>/dev/null || break; sleep 0.05; done; sleep 0.12; }
    # 7. the server on a rolled-back directory and on a newer format: FATAL, with the reason
    t2_direct() {  # t2_direct <dir> <port> <statement>: server started directly, key in the directory
        : > "$T2/pg.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$1" --record-events "$T2/pg.log" --listen "127.0.0.1:$2" build/kosha_pg.elf > "$T2/pg.out" 2> "$T2/pg.err" &
        local pid=$!
        t2_wait "$T2/pg.err" "$pid"
        "$PG_BIN/psql" "host=127.0.0.1 port=$2 user=paramtatv dbname=kosha sslmode=disable" -At -c "$3" 2>&1 || true
        wait "$pid" || true
    }
    cp "$T2/old/$T2_ROLLED" "$T2/roll/$T2_ROLLED"
    t2_direct "$T2/roll" 16451 "SELECT COUNT(*) FROM t;" > "$T2/psql.out"
    grep -q "FATAL:  encrypted data file failed its integrity check" "$T2/psql.out"
    grep -a -q "गुप्तदोषः | 9 | $T2_ROLLED" "$T2/pg.out"
    t2_direct "$T2/newer" 16452 "SELECT COUNT(*) FROM t;" > "$T2/psql.out"
    grep -q "FATAL:  data files are in format 4; this server reads formats up to 3" "$T2/psql.out"
    t2_direct "$T2_D" 16453 "SELECT COUNT(*) FROM t;" | grep -qx "302"

    # 8. kosha-serve --key-file with TLS inside the server: the key reaches the machine on a pipe, the
    #    launcher's private input file holds the TLS material only (v0.9.7 put a copy of the master key there)
    if command -v openssl > /dev/null 2>&1; then
        T2_C="$T2/cert"; mkdir -p "$T2_C"
        openssl genpkey -algorithm ed25519 -out "$T2_C/key.pem" 2> /dev/null
        openssl req -new -x509 -key "$T2_C/key.pem" -out "$T2_C/cert.pem" -days 2 -subj "/CN=localhost" 2> /dev/null
        t2_copy "$T2_D" "$T2/tls"; mv "$T2/tls/kosha_master.pem" "$T2_K/tls.pem"
        T2_KEY_B64="$(sed -n 2p "$T2_K/tls.pem")"
        T2_TMPBASE="$T2/tmp"; mkdir -p "$T2_TMPBASE"
        TMPDIR="$T2_TMPBASE" ./scripts/kosha-serve --data "$T2/tls" --port 16454 --key-file "$T2_K/tls.pem" --tls-cert "$T2_C/cert.pem" --tls-key "$T2_C/key.pem" > "$T2/serve.out" 2> "$T2/serve.err" &
        T2_PID=$!
        t2_wait "$T2/serve.err" "$T2_PID"
        # while it serves: no file the launcher wrote holds the key, in its state directory or beside the data
        T2_LEAK=0
        while IFS= read -r T2_F; do
            if grep -a -q -F "$T2_KEY_B64" "$T2_F" 2>/dev/null; then T2_LEAK=$((T2_LEAK + 1)); fi
            if python3 -c "import base64,sys; k=base64.b64decode(sys.argv[1]); sys.exit(0 if k in open(sys.argv[2],'rb').read() else 1)" "$T2_KEY_B64" "$T2_F" 2>/dev/null; then T2_LEAK=$((T2_LEAK + 1)); fi
        done < <(find "$T2_TMPBASE" "$T2/tls" -type f)
        T2_TLS="$("$PG_BIN/psql" "host=127.0.0.1 port=16454 user=paramtatv dbname=kosha sslmode=require" -At -c "SELECT COUNT(*) FROM t;" 2>&1 || true)"
        wait "$T2_PID" || true
        [ "$T2_LEAK" -eq 0 ]
        echo "$T2_TLS" | grep -qx "302"
        [ ! -e "$T2/tls/kosha_master.pem" ]
        T2_TLS_NOTE="TLS + --key-file without a key copy"
    else
        T2_TLS_NOTE="openssl missing: TLS + --key-file part skipped"
    fi

    # 9. weak password verifiers: with the password-change policy (auth-policy <clock> 2, kosha-serve
    #    --weak-change) such a role logs in, but runs nothing until it has set a new password itself
    T2_W="$T2/weak"; mkdir -p "$T2_W"
    t2_has "$T2_W" "निवेशाः 300 " bench-ops 300
    t2_has "$T2_W" "अधिकारप्रारम्भः | 1" auth-init wombatadmin 'Wombat-Pass-1' 64
    t2_has "$T2_W" "wombatadmin 64" auth-weak
    t2_weak() {  # t2_weak <port> <password> <launcher option or ""> <statement>...
        local port="$1" pw="$2" opt="$3"; shift 3
        local args=() s
        for s in "$@"; do args+=(-c "$s"); done
        # shellcheck disable=SC2086
        ./scripts/kosha-serve --data "$T2_W" --port "$port" $opt > "$T2/serve.out" 2> "$T2/serve.err" &
        local pid=$!
        t2_wait "$T2/serve.err" "$pid"
        PGPASSWORD="$pw" "$PG_BIN/psql" "host=127.0.0.1 port=$port user=wombatadmin dbname=kosha sslmode=disable" -At "${args[@]}" 2>&1 || true
        wait "$pid" || true
    }
    # without a policy the weak role works as before (and the launcher warns)
    t2_weak 16455 'Wombat-Pass-1' "" "SELECT COUNT(*) FROM t;" | grep -qx "300"
    grep -q "WARNING: 1 role(s) still have a password verifier below 4096 iterations" "$T2/serve.err"
    # with it: every statement is refused, also another role's password and a wrong form ...
    t2_weak 16456 'Wombat-Pass-1' "--weak-change" "SELECT COUNT(*) FROM t;" "INSERT INTO t VALUES (9100, 1, 1);" \
        "CREATE ROLE mole READER DEPT 2 PASSWORD 'molepw';" "ALTER ROLE mole PASSWORD 'Other-Pass-9';" \
        "ALTER ROLE wombatadmin UNLOCK;" "BEGIN;" > "$T2/psql.out"
    grep -q "password-change policy recorded" "$T2/serve.out"
    [ "$(grep -c "ERROR:  password change required" "$T2/psql.out")" -eq 6 ]
    t2_not grep -qx "300" "$T2/psql.out"
    t2_has "$T2_W" "नीतिः | 0 | 2" auth-policy
    t2_has "$T2_W" "wombatadmin 64" auth-weak
    t2_has "$T2_W" "वृक्षकुञ्ज्यः 300 " status
    # ... until the role sets its own password: the same session goes on unrestricted (policy is in the
    # directory now, so no option is needed)
    t2_weak 16457 'Wombat-Pass-1' "" "SELECT COUNT(*) FROM t;" "ALTER ROLE wombatadmin PASSWORD 'Wombat-Pass-2';" \
        "SELECT COUNT(*) FROM t;" "INSERT INTO t VALUES (9100, 1, 1);" "SELECT COUNT(*) FROM t;" > "$T2/psql.out"
    [ "$(grep -c "ERROR:  password change required" "$T2/psql.out")" -eq 1 ]
    grep -qx "ALTER ROLE" "$T2/psql.out"
    grep -qx "300" "$T2/psql.out"
    grep -qx "301" "$T2/psql.out"
    t2_cli "$T2_W" auth-weak; t2_not grep -a -q "wombatadmin" "$T2/cli"
    # the new password logs in without restriction, the old one no longer does
    t2_weak 16458 'Wombat-Pass-2' "" "SELECT COUNT(*) FROM t;" | grep -qx "301"
    t2_not grep -q "WARNING: 1 role(s) still have" "$T2/serve.err"
    t2_weak 16459 'Wombat-Pass-1' "" "SELECT COUNT(*) FROM t;" > "$T2/psql.out"
    t2_not grep -qx "301" "$T2/psql.out" && grep -q "FATAL" "$T2/psql.out"
    # --strict and --weak-change exclude each other
    T2_RC=0; ./scripts/kosha-serve --data "$T2_W" --port 16460 --strict --weak-change > "$T2/serve.out" 2>&1 || T2_RC=$?
    [ "$T2_RC" -eq 2 ]
    T2_PG_NOTE="server: rollback and newer format answered with FATAL, $T2_TLS_NOTE, password-change policy for weak verifiers"
else
    T2_PG_NOTE="psql missing: server parts skipped"
fi
echo "✓ Test 33c: format 3 files (Poly1305 inside the tag) & write-order table, a rolled-back file refused (state 9) while crash states are not, newer format named (state 8), v0.9.7 form read and migrated ($T2_DOWN_NOTE), kosha-serve --rekey/--decrypt/--encrypt with journal clean-up and resume ($T2_PG_NOTE) verified!"
