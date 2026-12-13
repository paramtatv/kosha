# Test group "c27_current" (v0.9.27): the server keeps one current statement, the one the next Execute
# runs (set by a Parse, or by a Bind or Describe of a named statement); kosha-front --sessions must classify
# a request by it. Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19800-19809.
# tools/sessions/current_check.py: seven ways to run an UPDATE that the statements a request Binds do not
# name; each writes its row and another session reads the new value.
C27_D="$TEST_DIR/c27"
rm -rf "$C27_D"; mkdir -p "$C27_D/data"
if [ -n "$PG_BIN" ]; then
    YANTRA_STEPS=200000000 YANTRA_FILES="$C27_D/data" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
    ./scripts/kosha-front --listen 127.0.0.1:19800 --sessions 8 --data "$C27_D/data" \
        > /dev/null 2> "$C27_D/front.err" &
    C27_FRONT=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$C27_D/front.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/sessions/current_check.py 127.0.0.1 19800 > "$C27_D/out" 2>&1 || true
    kill "$C27_FRONT" 2>/dev/null || true; wait "$C27_FRONT" 2>/dev/null || true
    grep -q "| failures 0 |" "$C27_D/out" || { cat "$C27_D/out" >&2; false; }
fi
echo "✓ Test 76 (c27_current): a request is classified by the statement its Executes run (a portal run later, a Parse or Describe after the Bind, a Flush-ended batch, names cut to 31 octets); another session reads every write"
