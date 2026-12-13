# Test group "durable3" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 18200-18219).
# v0.9.9: a commit of one file goes through the journal too (in an encrypted directory as one sealed image
# that is written into the journal and then into the file); the role catalog, ring-fence rules and audit log
# are saved as one commit, the files written alone (login counter, policy, throttle) as commits of one file;
# a deleted file whose write the write-order table recorded (the sealed audit-chain key too) is refused;
# kosha-serve --anchor records the write-order state and stops on a directory put back whole from an older
# copy; a process that shares its turn with other readers never applies a journal left on disk.

D3_DIR="$TEST_DIR/durable3"
mkdir -p "$D3_DIR"
d3_ok() {   # d3_ok <output file>: a sweep line with "failures 0" and no line with another count
    grep -q "failures 0" "$1"
    if grep -q "FAIL" "$1"; then false; fi
    if grep -E "failures [1-9]" "$1"; then false; fi
}
d3_hex() { head -c 64 /dev/urandom | xxd -p -c 64 | head -c 64; }
d3_cli() { local d="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
d3_key() {
    local d="$1"; shift
    YANTRA_STEPS=4000000000 YANTRA_FILES="$d" YANTRA_INPUT="$D3_DIR/master.pem" YANTRA_INPUT_NAME=kosha_master.pem \
        sassembly-run build/kosha_t1.elf "$@" 2>&1
}
mkdir -p "$D3_DIR/keydir"
d3_cli "$D3_DIR/keydir" tde-init "$(d3_hex)" > /dev/null
mv "$D3_DIR/keydir/kosha_master.pem" "$D3_DIR/master.pem"

# 1. A deleted file is not taken for one that was never written: with a master key, a row page whose write
#    the write-order table recorded stops the engine when it is missing (v0.9.8 showed the rows of the other
#    pages, as if the deleted ones had never existed)
mkdir -p "$D3_DIR/del"
d3_key "$D3_DIR/del" > /dev/null
d3_key "$D3_DIR/del" insert 200 5 1 > /dev/null
d3_key "$D3_DIR/del" select 0 > "$D3_DIR/del.out"
grep -q "पङ्क्तिगणः 4" "$D3_DIR/del.out"
cp -R "$D3_DIR/del" "$D3_DIR/del0"
# v0.9.23: the first row (101) is on page 37, 101 mod 64
rm "$D3_DIR/del/कोषपृष्ठम्३७"
d3_key "$D3_DIR/del" select 0 > "$D3_DIR/del.out"
grep -q "गुप्तदोषः | 9 | कोषपृष्ठम्३७" "$D3_DIR/del.out"
if grep -q "पङ्क्तिगणः" "$D3_DIR/del.out"; then false; fi
# emptied, or replaced by plain octets, instead of deleted: refused the same way (it was taken as a file
# written before the key existed)
: > "$D3_DIR/del0/कोषपृष्ठम्३७"
d3_key "$D3_DIR/del0" select 0 > "$D3_DIR/del.out"
grep -q "गुप्तदोषः | 9 | कोषपृष्ठम्३७" "$D3_DIR/del.out"
if grep -q "पङ्क्तिगणः" "$D3_DIR/del.out"; then false; fi

# 2. The sealed audit-chain key (written before a tde-rekey) is in the table too: deleted, it is named
mkdir -p "$D3_DIR/lk"
d3_cli "$D3_DIR/lk" > /dev/null
d3_cli "$D3_DIR/lk" tde-init "$(d3_hex)" > /dev/null
d3_cli "$D3_DIR/lk" auth-init root 'Durable-Root-3' 64 | grep -q "अधिकारप्रारम्भः | 1"
d3_cli "$D3_DIR/lk" tde-rekey "$(d3_hex)" | grep -q "गुप्तकुञ्जीपरिवर्तनम् | 1 | 0"
[ -s "$D3_DIR/lk/कोषलेखकुञ्जी" ]
D3_HEAD="$(d3_cli "$D3_DIR/lk" audit-head | grep -E '^[0-9]+ [0-9a-f]{64}$')"
d3_cli "$D3_DIR/lk" audit-verify $D3_HEAD | grep -q "लेखपरीक्षा | 1 | 1 | 1"
rm "$D3_DIR/lk/कोषलेखकुञ्जी"
d3_cli "$D3_DIR/lk" audit-verify $D3_HEAD > "$D3_DIR/lk.out"
grep -q "गुप्तदोषः | 9 | कोषलेखकुञ्जी" "$D3_DIR/lk.out"
# and audit-head shows the next write number of the table, for anchoring outside the directory
mkdir -p "$D3_DIR/ah"
d3_key "$D3_DIR/ah" > /dev/null
d3_key "$D3_DIR/ah" audit-head | grep -Eq "^गुप्तक्रमाः \| [0-9]+$"

if [ -n "$PG_BIN" ]; then
    # 3. Server: an UPDATE of one row is a commit of one file. Ended after each file write (with the journal
    #    cut short, damaged, or its file cut short, emptied or missing): the rows are the old or the new ones.
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 18200 --work "$D3_DIR/one" --scenario single-file --torn > "$D3_DIR/one.out" 2>&1 || { cat "$D3_DIR/one.out" >&2; false; }
    d3_ok "$D3_DIR/one.out"
    grep -q "journal 80 octets, 21 damaged-journal cases, 3 cut-short file cases" "$D3_DIR/one.out"
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 18201 --work "$D3_DIR/onek" --scenario single-file --torn --key-file "$D3_DIR/master.pem" > "$D3_DIR/onek.out" 2>&1 || { cat "$D3_DIR/onek.out" >&2; false; }
    d3_ok "$D3_DIR/onek.out"
    grep -Eq "damaged-journal cases, [1-9][0-9]* cut-short file cases" "$D3_DIR/onek.out"
    # the journal of that commit: the page image itself (plain), the sealed image + "KOSHAJ1S" (encrypted)
    [ "$(head -c 4 "$D3_DIR/one/single-file/jstop/कोषदैनिकी")" = "EGAP" ]
    [ "$(tail -c 16 "$D3_DIR/onek/single-file/jstop/कोषदैनिकी" | head -c 8)" = "KOSHAJ1S" ]
    [ "$(head -c 8 "$D3_DIR/onek/single-file/jstop/कोषदैनिकी")" = "KOSHATDE" ]

    # 4. CREATE ROLE writes the role catalog, the ring-fence rules and the security log as one commit; the
    #    login before it saves them the same way. Stopped after any file write (and with the role's journal cut
    #    short, damaged, or one of its files cut short): the role is there with its password, or not at all.
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 18202 --work "$D3_DIR/role" --scenario role --torn > "$D3_DIR/role.out" 2>&1 || { cat "$D3_DIR/role.out" >&2; false; }
    d3_ok "$D3_DIR/role.out"
    grep -Eq "damaged-journal cases, [1-9][0-9]* cut-short file cases" "$D3_DIR/role.out"

    # 5. Several sessions (kosha-front --sessions) read at once while a journal left by an ended process is
    #    on disk: neither applies it (v0.9.8: both did, and with a master key one of them stopped with the
    #    write-order table refused); both see the whole commit, and the next write finishes it
    python3 tools/crash/sweep_shared.py --psql "$PG_BIN/psql" --port 18204 --work "$D3_DIR/shared" --runs 2 --key-file "$D3_DIR/master.pem" > "$D3_DIR/shared.out" 2>&1 || { cat "$D3_DIR/shared.out" >&2; false; }
    grep -q "^failures 0$" "$D3_DIR/shared.out"
    [ "$(grep -c "| ok$" "$D3_DIR/shared.out")" -eq 2 ]

    # 6. kosha-serve --anchor records the next write number of the write-order table ("<time> W <n>"); a
    #    directory put back whole from a copy taken before the last record stops the launcher (exit 3)
    D3_L="$D3_DIR/lch"
    mkdir -p "$D3_L"
    d3_cli "$D3_L" > /dev/null
    d3_cli "$D3_L" tde-init "$(d3_hex)" > /dev/null
    d3_cli "$D3_L" auth-init root 'Durable-Root-3' 64 | grep -q "अधिकारप्रारम्भः | 1"
    mv "$D3_L/kosha_master.pem" "$D3_DIR/lch.pem"
    d3_launch() {   # d3_launch <port>: one kosha-serve run with one login, waits for it to end
        ./scripts/kosha-serve --data "$D3_L" --port "$1" --key-file "$D3_DIR/lch.pem" --anchor "$D3_DIR/lch.anchor" > "$D3_DIR/lch.out" 2> "$D3_DIR/lch.err" &
        D3_PID=$!
        for _ in $(seq 1 150); do grep -q "socket: listening" "$D3_DIR/lch.err" 2>/dev/null && break; kill -0 "$D3_PID" 2>/dev/null || break; sleep 0.02; done
        sleep 0.12
        PGPASSWORD='Durable-Root-3' "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=root dbname=kosha sslmode=disable" -Atc "UPDATE t SET val1 = $1 WHERE id = 101;" > /dev/null 2>&1 || true
        wait "$D3_PID" || true
    }
    d3_launch 18206
    grep -Eq "^[^ ]+ W [0-9]+$" "$D3_DIR/lch.anchor"
    cp -R "$D3_L" "$D3_DIR/lch_old"
    d3_launch 18207
    grep -q "write order matches the anchor" "$D3_DIR/lch.out"
    [ "$(grep -cE '^[^ ]+ W [0-9]+$' "$D3_DIR/lch.anchor")" -eq 2 ]
    cp -R "$D3_DIR/lch_old/." "$D3_L/"
    D3_RC=0
    ./scripts/kosha-serve --data "$D3_L" --port 18208 --key-file "$D3_DIR/lch.pem" --anchor "$D3_DIR/lch.anchor" > "$D3_DIR/lch.out" 2> "$D3_DIR/lch.err" || D3_RC=$?
    [ "$D3_RC" -eq 3 ]
    grep -q "ALERT: the write-order table of the data directory is OLDER" "$D3_DIR/lch.err"
fi
echo "✓ Test 52 (durable3): one-file commits journaled (sealed image under a master key), role catalog saved as one commit, deleted tracked files and the chain key refused, whole-directory putback stopped by the anchor, shared turns never apply a left journal"
