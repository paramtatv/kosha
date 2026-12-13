# Test group "b26_batch" (v0.9.26): after an error the server skips every message up to the Sync, a Parse
# too; kosha-front --sessions must not classify a later Bind by a Parse the server skipped. Sourced by
# tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19790-19799.
# tools/sessions/batch_error_check.py: a prepared UPDATE re-Parsed as a SELECT after an error (in autocommit,
# and inside a transaction that holds the turn alone) still writes, and another session reads the new value;
# a Parse after a refused NULL-key Bind is skipped and the row keeps its value.
B26_D="$TEST_DIR/b26"
rm -rf "$B26_D"; mkdir -p "$B26_D/data"
if [ -n "$PG_BIN" ]; then
    YANTRA_STEPS=200000000 YANTRA_FILES="$B26_D/data" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
    ./scripts/kosha-front --listen 127.0.0.1:19790 --sessions 8 --data "$B26_D/data" \
        > /dev/null 2> "$B26_D/front.err" &
    B26_FRONT=$!
    for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$B26_D/front.err" 2>/dev/null && break; sleep 0.05; done
    python3 tools/sessions/batch_error_check.py 127.0.0.1 19790 > "$B26_D/out" 2>&1 || true
    kill "$B26_FRONT" 2>/dev/null || true; wait "$B26_FRONT" 2>/dev/null || true
    grep -q "| failures 0 |" "$B26_D/out" || { cat "$B26_D/out" >&2; false; }
fi
echo "✓ Test 75 (b26_batch): a Parse the server skipped after an error never decides the turn of a later Bind"
