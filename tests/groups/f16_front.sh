# Test group "f16_front" (v0.9.16): what kosha-front answers itself, and the waits it can stop.
# Sourced by tests/run_tests.sh; uses TEST_DIR. Ports 19750-19759.
# tools/proto/front_check.py, on a new data directory under kosha-front --sessions 2:
# 1. ParameterStatus at login and a cancel key of the front end's own; SHOW, current_setting(), version(),
#    current_schema(), current_database(), now(), SET / RESET of the settings shown, in simple and extended protocol.
# 2. The statements the server picks by their first letter (A, B, C, R): RESET is answered here, ABORT / END /
#    START TRANSACTION become ROLLBACK / COMMIT / BEGIN, every other form is refused (0A000), and a refusal inside
#    a transaction fails it as PostgreSQL does (25P02, COMMIT answers ROLLBACK, nothing kept).
# 3. statement_timeout and cancel requests end a wait for a row lock or for the turn with 57014.
# 4. (v0.9.17) column types the server would not keep as declared (SMALLINT, SERIAL, VARCHAR(n), CHAR, NUMERIC(p, s),
#    REAL / DOUBLE PRECISION, TIME / TIMESTAMPTZ, arrays, unknown names), CREATE TABLE IF NOT EXISTS /
#    TEMP / UNLOGGED / AS / LIKE, and ALTERs the server ignores are refused (0A000); the types it keeps go through.
F16_D="$TEST_DIR/f16"
rm -rf "$F16_D"; mkdir -p "$F16_D/data"
YANTRA_STEPS=20000000000 YANTRA_FILES="$F16_D/data" sassembly-run build/kosha_t1.elf > /dev/null 2>&1
: > "$F16_D/front.err"
./scripts/kosha-front --listen 127.0.0.1:19750 --sessions 2 --data "$F16_D/data" > /dev/null 2> "$F16_D/front.err" &
F16_FRONT=$!
for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$F16_D/front.err" 2>/dev/null && break; sleep 0.05; done
F16_OK=0
python3 tools/proto/front_check.py 19750 > "$F16_D/check.out" 2>&1 || F16_OK=1
kill "$F16_FRONT" 2>/dev/null || true; wait "$F16_FRONT" 2>/dev/null || true
if [ "$F16_OK" != 0 ]; then cat "$F16_D/check.out"; exit 1; fi
grep -q "front_check: all checks passed" "$F16_D/check.out"
echo "✓ Test 71 (f16_front): SHOW / current_setting() / version() / current_schema() / current_database() / now() and login parameters answered by the front end (simple & extended); statements the server picks by their first letter refused or turned into BEGIN / COMMIT / ROLLBACK, a refusal failing the transaction (25P02); statement_timeout and cancel requests end lock and turn waits with 57014; column types not kept as declared, CREATE TABLE forms the server misreads and ALTERs it ignores refused (0A000)"
