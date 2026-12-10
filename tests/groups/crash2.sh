# Test group "crash2" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 16250-16299).
# v0.9.8: one commit covers every store. The new images of all files a checkpoint or a server COMMIT changes
# (row pages, manifest, index and department files, text, vector, graph and dynamic-table stores) are
# collected and written into the journal file `कोषदैनिकी` in one file write before any of them is replaced.
# A process ended after any file write must leave files that start as the state before or the state after,
# in every store at once; a journal that was cut short while it was being written must be dropped.
# The processes are really ended (instruction budget, as in the group "crash"). This group runs a sample;
# the full sweeps are tools/crash/sweep.py and tools/crash/sweep_pg.py without --coarse.

CRASH2_DIR="$TEST_DIR/crash2"
mkdir -p "$CRASH2_DIR"
# crash2_ok <output file> <min>: no failure, and at least <min> distinct intermediate states were really produced
crash2_ok() {
    local out="$1" min="$2" line n
    grep -q "failures" "$out"
    if grep -q "FAIL" "$out"; then false; fi
    while IFS= read -r line; do
        case "$line" in *"failures 0"*) ;; *"failures"*) return 1 ;; *) continue ;; esac
        n="$(printf '%s\n' "$line" | sed -nE 's/.*\| (file writes|distinct states seen) ([0-9]+) \|.*/\2/p')"
        [ -n "$n" ] && [ "$n" -ge "$min" ] || return 1
    done < "$out"
}

# 1. CLI checkpoint (pages, manifest, index and department files in one commit), stopped after each file
#    write; the index and department files are compared octet for octet with the old or the new side.
#    Then the journal file of the stop right after its own write is damaged in 35 ways (cut in the header, in
#    a record header, in a name, in an image, before and inside the sums; zeros from each of those offsets to
#    the full length; single changed bits; trailing octets): each must start as that stop does without a
#    journal, WAL records replayed, and the damaged journal must be gone afterwards.
python3 tools/crash/sweep.py --work "$CRASH2_DIR/cli" --scenario insert --scenario update --journal-checks > "$CRASH2_DIR/cli.out" 2>&1 || { cat "$CRASH2_DIR/cli.out" >&2; false; }
crash2_ok "$CRASH2_DIR/cli.out" 4
[ "$(grep -c "36 journal cases" "$CRASH2_DIR/cli.out")" -eq 2 ]

# 2. The same with a master key that is not in the data directory (handed over through the input window, as
#    scripts/kosha-serve --key-file does): the journal is one encrypted image, a cut one fails its tag
mkdir -p "$CRASH2_DIR/keydir"
YANTRA_STEPS=4000000000 YANTRA_FILES="$CRASH2_DIR/keydir" sassembly-run build/kosha_t1.elf tde-init 202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f > /dev/null 2>&1
mv "$CRASH2_DIR/keydir/kosha_master.pem" "$CRASH2_DIR/master.pem"
python3 tools/crash/sweep.py --work "$CRASH2_DIR/key" --scenario update --journal-checks --key-file "$CRASH2_DIR/master.pem" > "$CRASH2_DIR/key.out" 2>&1 || { cat "$CRASH2_DIR/key.out" >&2; false; }
crash2_ok "$CRASH2_DIR/key.out" 4
grep -q "journal cases" "$CRASH2_DIR/key.out"
[ ! -e "$CRASH2_DIR/key/update/base/kosha_master.pem" ]
[ "$(head -c 8 "$CRASH2_DIR/key/update/base/कोषसूची")" = "KOSHATDE" ]

# 3. A directory left by v0.9.7 with its journal still in the WAL file is finished by this build; one cut
#    short is ignored, as v0.9.7 did
c2cli() { local d="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$d" sassembly-run build/kosha_t1.elf "$@" 2>&1; }
mkdir -p "$CRASH2_DIR/lgA" "$CRASH2_DIR/lgB" "$CRASH2_DIR/lgC" "$CRASH2_DIR/lgD"
c2cli "$CRASH2_DIR/lgA" insert 101 5 1 > /dev/null
c2cli "$CRASH2_DIR/lgA" insert 102 6 2 > /dev/null
cp "$CRASH2_DIR/lgA/"* "$CRASH2_DIR/lgB/"
c2cli "$CRASH2_DIR/lgB" update 102 66 > /dev/null
c2cli "$CRASH2_DIR/lgB" insert 200 7 1 > /dev/null
cp "$CRASH2_DIR/lgA/"* "$CRASH2_DIR/lgC/"
cp "$CRASH2_DIR/lgA/"* "$CRASH2_DIR/lgD/"
python3 tools/crash/legacy_journal.py "$CRASH2_DIR/lgC" "$CRASH2_DIR/lgB" > /dev/null
python3 tools/crash/legacy_journal.py "$CRASH2_DIR/lgD" "$CRASH2_DIR/lgB" --cut 3 > /dev/null
c2cli "$CRASH2_DIR/lgC" select 0 > "$CRASH2_DIR/lgC.out"
grep -q "पङ्क्तिगणः 3 | योगफलम् 78" "$CRASH2_DIR/lgC.out"
[ "$(wc -c < "$CRASH2_DIR/lgC/कोषअग्रलेखः" | tr -d ' ')" -eq 8 ]
c2cli "$CRASH2_DIR/lgD" select 0 > "$CRASH2_DIR/lgD.out"
grep -q "पङ्क्तिगणः 2 | योगफलम् 11" "$CRASH2_DIR/lgD.out"

if [ -n "$PG_BIN" ]; then
    # 4. Server: one COMMIT that changes two row pages, the manifest, the text store, the vector store, the
    #    graph store and a dynamic table, ended inside the COMMIT. Table t, the texts, the nearest vectors, a
    #    graph traversal and the dynamic table together must be the state before or the state after.
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 16250 --work "$CRASH2_DIR/pg" --scenario all-stores --coarse 8 > "$CRASH2_DIR/pg.out" 2>&1 || { cat "$CRASH2_DIR/pg.out" >&2; false; }
    crash2_ok "$CRASH2_DIR/pg.out" 3

    # 5. Server with the master key outside the data directory: a transfer ended inside its COMMIT
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 16251 --work "$CRASH2_DIR/pgkey" --scenario transfer --coarse 6 --key-file "$CRASH2_DIR/master.pem" > "$CRASH2_DIR/pgkey.out" 2>&1 || { cat "$CRASH2_DIR/pgkey.out" >&2; false; }
    crash2_ok "$CRASH2_DIR/pgkey.out" 2

    # 6. The server finishes a v0.9.7 journal too
    cp "$CRASH2_DIR/lgA/"* "$CRASH2_DIR/lgC/"
    python3 tools/crash/legacy_journal.py "$CRASH2_DIR/lgC" "$CRASH2_DIR/lgB" > /dev/null
    : > "$CRASH2_DIR/lg.err"
    YANTRA_STEPS=200000000 yantra-run --files "$CRASH2_DIR/lgC" --record-events "$CRASH2_DIR/lg.ev" --listen 127.0.0.1:16252 build/kosha_pg.elf > "$CRASH2_DIR/lg.srv" 2> "$CRASH2_DIR/lg.err" &
    C2_PID=$!
    for _ in $(seq 1 100); do
        if grep -q "socket: listening" "$CRASH2_DIR/lg.err" 2>/dev/null; then break; fi
        sleep 0.05
    done
    "$PG_BIN/psql" "host=127.0.0.1 port=16252 user=paramtatv dbname=kosha sslmode=disable connect_timeout=5" -At -c "SELECT * FROM t;" > "$CRASH2_DIR/lg.psql" 2>&1 || true
    wait "$C2_PID" || true
    grep -q "^102|66|2$" "$CRASH2_DIR/lg.psql"
    grep -q "^200|7|1$" "$CRASH2_DIR/lg.psql"

    # 7. Several sessions (kosha-front --sessions): one session's process is ended inside its COMMIT, after the
    #    journal and before its files; the other session, connected throughout, must see the whole commit
    #    and leave the journal emptied
    python3 tools/crash/sweep_sessions.py --psql "$PG_BIN/psql" --port 16253 --work "$CRASH2_DIR/sess" --from 0 --to 1200 --step 400 > "$CRASH2_DIR/sess.out" 2>&1 || { cat "$CRASH2_DIR/sess.out" >&2; false; }
    grep -q "^failures 0$" "$CRASH2_DIR/sess.out"
    grep -Eq "A ended \| journal left by A [0-9]{3,} b*a?b+ \| B sees after \| journal then (8|[0-9]{3,}) \| new server sees after" "$CRASH2_DIR/sess.out"
fi
echo "✓ Test 46 (crash2): one commit for every store - CLI and server ended after each file write (all stores on one side), 35 kinds of damaged journal dropped, master key outside the directory, v0.9.7 journal finished, a session ended inside its COMMIT finished by another session"
