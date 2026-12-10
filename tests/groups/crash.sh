# Test group "crash" (sourced from tests/run_tests.sh; uses TEST_DIR and PG_BIN; TCP ports 16300-16399).
# A process that is ended in the middle of a checkpoint, a transaction-id freeze or a server COMMIT must leave
# files that start as the state before or the state after it - never a mixture (v0.9.7: the new images of all
# changed page files and of the manifest go into the WAL file in one write before any of them is replaced).
# The process is really ended here: it runs with an instruction budget (YANTRA_STEPS) that runs out part-way.
# tools/crash/sweep.py finds every file write of the stopped command by bisection and stops right after each one.
# This group runs a sample of its scenarios (the others, and the server ones in tools/crash/sweep_pg.py, take longer).

CRASH_DIR="$TEST_DIR/crash"
mkdir -p "$CRASH_DIR"
# crash_ok <output file> <min>: no failure, and at least <min> distinct intermediate states were really produced
crash_ok() {
    local out="$1" min="$2" line n
    grep -q "failures" "$out"
    if grep -q "FAIL" "$out"; then false; fi
    while IFS= read -r line; do
        case "$line" in *"failures 0"*) ;; *"failures"*) return 1 ;; *) continue ;; esac
        n="$(printf '%s\n' "$line" | sed -nE 's/.*\| (file writes|distinct states seen) ([0-9]+) \|.*/\2/p')"
        [ -n "$n" ] && [ "$n" -ge "$min" ] || return 1
    done < "$out"
}

# 1. CLI checkpoint: an UPDATE and a DELETE (page + manifest change together), stopped after each file write;
#    plus the journal on its own (v0.9.8: its own file, 35 kinds of damage, see tests/groups/crash2.sh):
#    whole -> the state after, damaged -> the state that stop has without a journal
python3 tools/crash/sweep.py --work "$CRASH_DIR/cli" --scenario update --scenario delete --journal-checks > "$CRASH_DIR/cli.out" 2>&1 || { cat "$CRASH_DIR/cli.out" >&2; false; }
crash_ok "$CRASH_DIR/cli.out" 4
[ "$(grep -c "36 journal cases" "$CRASH_DIR/cli.out")" -eq 2 ]

# 2. Transaction-id freeze (vacuum checkpoint, manifest, page rewrite, manifest) followed by the write that
#    caused it, stopped after each file write and at 8 arbitrary instruction counts
python3 tools/crash/sweep.py --work "$CRASH_DIR/freeze" --scenario freeze-small --random 8 > "$CRASH_DIR/freeze.out" 2>&1 || { cat "$CRASH_DIR/freeze.out" >&2; false; }
crash_ok "$CRASH_DIR/freeze.out" 10

# 3. The same on a directory that is encrypted at rest (the journal is one encrypted image)
python3 tools/crash/sweep.py --work "$CRASH_DIR/tde" --scenario update-encrypted > "$CRASH_DIR/tde.out" 2>&1 || { cat "$CRASH_DIR/tde.out" >&2; false; }
crash_ok "$CRASH_DIR/tde.out" 4

# 4. Server: a psql session whose COMMIT changes two page files and the manifest is ended inside the COMMIT
if [ -n "$PG_BIN" ]; then
    python3 tools/crash/sweep_pg.py --psql "$PG_BIN/psql" --port 16300 --work "$CRASH_DIR/pg" --scenario transfer --coarse 10 > "$CRASH_DIR/pg.out" 2>&1 || { cat "$CRASH_DIR/pg.out" >&2; false; }
    crash_ok "$CRASH_DIR/pg.out" 2
fi
echo "✓ Test 40 (crash): process ended inside a checkpoint, a transaction-id freeze, an encrypted checkpoint and a server COMMIT - the files always start as the state before or after"
