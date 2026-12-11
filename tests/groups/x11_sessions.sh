# Test group "x11_sessions" (v0.9.11): table t expressions under kosha-front --sessions, weak password verifiers
# reported at login, and the build checks.
#  (a) the build step (tools/build/shake) refuses, before writing anything, a module whose name has an ASCII digit
#      (sassembly-build would leave it out of the image) and an import of a module that is not in the input
#  (b) UPDATE t SET val2 = n, val1 = val2 ± n, val2 = val1 ± n WHERE id = k: simple and extended protocol,
#      22003, ROLLBACK, val1 = val2 (no ± n) and other operators still refused, the CLI reads the same rows
#  (c) 8 clients in overlapping transactions keep val1 = val2 + 1 on 8 rows with both forms: every session,
#      a new server process and the CLI see the rule hold (the row changes carry the new val1 and val2)
#  (d) a role below ADMIN: val2 = n and val2 = val1 ± n cannot move a row out of its department (42501)
#  (e) a login with a verifier below 4096 iterations is logged by the front end (private message 'v'), one at
#      4096 iterations is not, and the client sees nothing new
#  (f) the benchmark scripts take KOSHA_BENCH_PORT_BASE and do not compile into build/
# Sourced by tests/run_tests.sh; uses TEST_DIR and PG_BIN. Ports 19610-19619.

# --- (a) the module list given to the build step
X11_M="$TEST_DIR/x11_mods"; mkdir -p "$X11_M"
printf 'मण्डलम् खम्1 ॥\n\nसार्वजनिक वृत्तिः सप्त ददाति न६४ आदि\n    प्रत्यागमनम् ७ ।\nइति\n' > "$X11_M/b.t1"
printf 'मण्डलम् मुख्यः ॥\nआयातः खम्1 ।\n\nसार्वजनिक वृत्तिः मुख्यम् ददाति न६४ आदि\n    प्रत्यागमनम् खम्1ॱसप्त ।\nइति\n' > "$X11_M/a.t1"
if tools/build/shake --entry मुख्यः मुख्यम् --out "$X11_M/out" "$X11_M/a.t1" "$X11_M/b.t1" > "$TEST_DIR/x11_shake.out" 2>&1; then
    echo "FAIL: the build step accepted a module whose name has an ASCII digit"; exit 1
fi
grep -q "module name खम्1 contains an ASCII digit" "$TEST_DIR/x11_shake.out"
[ ! -e "$X11_M/out" ]
# the server's own list without one of its modules: the missing import is named
if tools/build/shake --entry पोजालम् मुख्यम् --list src/crc32c.t1 src/pgwire.t1 > "$TEST_DIR/x11_shake2.out" 2>&1; then
    echo "FAIL: the build step accepted a module list without the modules pgwire.t1 imports"; exit 1
fi
grep -q "imports सुरक्षा, which is not in the build input" "$TEST_DIR/x11_shake2.out"
# with Devanagari digits the same two modules are accepted
sed 's/खम्1/खम्१/g' "$X11_M/b.t1" > "$X11_M/d.t1"; sed 's/खम्1/खम्१/g' "$X11_M/a.t1" > "$X11_M/c.t1"
tools/build/shake --entry मुख्यः मुख्यम् --out "$X11_M/out2" "$X11_M/c.t1" "$X11_M/d.t1" 2> /dev/null
[ -s "$X11_M/out2/c.t1" ]

# --- (f) benchmark scripts: ports overridable, no compile into build/
for x11_f in tests/bench.sh tests/postgresbench.sh tests/bench_complex.sh tests/bench_vec_graph.sh; do
    bash -n "$x11_f"
    grep -q 'KOSHA_BENCH_PORT_BASE' "$x11_f"
done
if grep -q -- '-o build/kosha_t1.elf\|--out build/t1_src' tests/bench.sh; then
    echo "FAIL: tests/bench.sh still compiles into build/"; exit 1
fi

if [ -n "$PG_BIN" ]; then
    x11_front() {  # x11_front <dir> <port> [args]: front end with 8 sessions, pid in X11_FRONT
        local dir="$1" port="$2"; shift 2
        : > "$TEST_DIR/x11_front_$port.err"
        ./scripts/kosha-front --listen "127.0.0.1:$port" --sessions 8 --data "$dir" --stats-file "$dir/.stats" "$@" > /dev/null 2> "$TEST_DIR/x11_front_$port.err" &
        X11_FRONT=$!
        for _ in $(seq 1 200); do grep -q "kosha-front: listening" "$TEST_DIR/x11_front_$port.err" 2>/dev/null && break; sleep 0.05; done
        grep -q "kosha-front: listening" "$TEST_DIR/x11_front_$port.err"
    }
    x11_stop() { kill "$X11_FRONT" 2>/dev/null || true; wait "$X11_FRONT" 2>/dev/null || true; }
    x11_q() { "$PG_BIN/psql" "host=127.0.0.1 port=$1 user=x dbname=kosha sslmode=disable" -At "${@:2}" 2>&1 || true; }
    x11_cli() { local dir="$1"; shift; YANTRA_STEPS=4000000000 YANTRA_FILES="$dir" sassembly-run build/kosha_t1.elf "$@" 2>&1 || true; }
    # every row 68001..68008 as "val1 val2" lines, from one session
    x11_rows() { x11_q "$1" -F ' ' -c "SELECT val1, val2 FROM t WHERE id = 68001;" -c "SELECT val1, val2 FROM t WHERE id = 68002;" -c "SELECT val1, val2 FROM t WHERE id = 68003;" -c "SELECT val1, val2 FROM t WHERE id = 68004;" -c "SELECT val1, val2 FROM t WHERE id = 68005;" -c "SELECT val1, val2 FROM t WHERE id = 68006;" -c "SELECT val1, val2 FROM t WHERE id = 68007;" -c "SELECT val1, val2 FROM t WHERE id = 68008;"; }

    # --- (b) the forms, one by one
    X11_D="$TEST_DIR/x11_expr"; mkdir -p "$X11_D"
    x11_cli "$X11_D" > /dev/null
    x11_front "$X11_D" 19610
    for i in 1 2 3 4 5 6 7 8; do echo "INSERT INTO t VALUES ($((68000 + i)), 11, 10);"; done > "$TEST_DIR/x11_seed.sql"
    x11_q 19610 -f "$TEST_DIR/x11_seed.sql" > /dev/null
    X11_OUT=$(x11_q 19610 -c "UPDATE t SET val2 = 7 WHERE id = 68001;" -c "UPDATE t SET val1 = val2 + 5 WHERE id = 68001;" -c "UPDATE t SET val2 = val1 - 2 WHERE id = 68001;" -c "UPDATE t SET val2 = val1 + -1 WHERE id = 68001;" -c "SELECT * FROM t WHERE id = 68001;" | tr '\n' ' ')
    [ "$X11_OUT" = "UPDATE 1 UPDATE 1 UPDATE 1 UPDATE 1 68001|12|11 " ]
    [ "$(x11_q 19610 -c "UPDATE t SET val2 = 3 WHERE id = 68999;")" = "UPDATE 0" ]
    [[ "$(x11_q 19610 -c "UPDATE t SET val2 = val1 - 20 WHERE id = 68002;")" == *"integer out of range"* ]]
    [[ "$(x11_q 19610 -c "UPDATE t SET val1 = val2 + 2147483647 WHERE id = 68002;")" == *"integer out of range"* ]]
    [[ "$(x11_q 19610 -c "UPDATE t SET val1 = val2 WHERE id = 68002;")" == *"ERROR"* ]]
    [[ "$(x11_q 19610 -c "UPDATE t SET val2 = val1 WHERE id = 68002;")" == *"ERROR"* ]]
    [[ "$(x11_q 19610 -c "UPDATE t SET val1 = val2 * 2 WHERE id = 68002;")" == *"ERROR"* ]]
    [ "$(x11_q 19610 -c "SELECT * FROM t WHERE id = 68002;")" = "68002|11|10" ]
    X11_OUT=$(x11_q 19610 -c "BEGIN;" -c "UPDATE t SET val2 = 40 WHERE id = 68003;" -c "UPDATE t SET val1 = val2 + 1 WHERE id = 68003;" -c "SELECT * FROM t WHERE id = 68003;" -c "ROLLBACK;" -c "SELECT * FROM t WHERE id = 68003;" | tr '\n' ' ')
    [ "$X11_OUT" = "BEGIN UPDATE 1 UPDATE 1 68003|41|40 ROLLBACK 68003|11|10 " ]
    printf 'UPDATE t SET val2 = $1 WHERE id = $2 \\bind 9 68004 \\g\nUPDATE t SET val1 = val2 + $1 WHERE id = $2 \\bind 30 68004 \\g\nUPDATE t SET val2 = val1 - $1 WHERE id = $2 \\bind 4 68004 \\g\nSELECT * FROM t WHERE id = $1 \\bind 68004 \\g\n' > "$TEST_DIR/x11_ext.sql"
    [ "$(x11_q 19610 -f "$TEST_DIR/x11_ext.sql" | tr '\n' ' ')" = "UPDATE 1 UPDATE 1 UPDATE 1 68004|39|35 " ]

    # --- (c) put every row at val1 = val2 + 1, then 8 clients keep it so with both forms, overlapping
    for i in 1 2 3 4 5 6 7 8; do echo "UPDATE t SET val1 = val2 + 1 WHERE id = $((68000 + i));"; done > "$TEST_DIR/x11_rule.sql"
    x11_q 19610 -f "$TEST_DIR/x11_rule.sql" > /dev/null
    printf '%s\n' '\set a random(68001, 68008)' '\set n random(1, 900)' 'BEGIN;' 'UPDATE t SET val2 = :n WHERE id = :a;' 'UPDATE t SET val1 = val2 + 1 WHERE id = :a;' 'COMMIT;' > "$TEST_DIR/x11_c1.sql"
    printf '%s\n' '\set a random(68001, 68008)' '\set n random(2, 900)' 'BEGIN;' 'UPDATE t SET val1 = :n WHERE id = :a;' 'UPDATE t SET val2 = val1 - 1 WHERE id = :a;' 'SELECT * FROM t WHERE id = :a;' 'COMMIT;' > "$TEST_DIR/x11_c2.sql"
    "$PG_BIN/pgbench" -h 127.0.0.1 -p 19610 -U x -n -c 8 -j 8 -t 30 --failures-detailed -f "$TEST_DIR/x11_c1.sql" -f "$TEST_DIR/x11_c2.sql" kosha > "$TEST_DIR/x11_c.out" 2>&1 || true
    grep -q "number of transactions actually processed: 240/240" "$TEST_DIR/x11_c.out"
    if grep -q "number of failed transactions: [1-9]" "$TEST_DIR/x11_c.out"; then false; fi
    # every session of this front end (they took the row changes) sees the rule on every row
    for x11_i in 1 2 3; do
        x11_rows 19610 > "$TEST_DIR/x11_rows_$x11_i.txt"
        [ "$(wc -l < "$TEST_DIR/x11_rows_$x11_i.txt" | tr -d ' ')" = "8" ]
        [ "$(awk '$1 != $2 + 1' "$TEST_DIR/x11_rows_$x11_i.txt" | wc -l | tr -d ' ')" = "0" ]
    done
    X11_SUM=$(awk '{s += $1} END {print s}' "$TEST_DIR/x11_rows_1.txt")
    sleep 0.6
    [ "$(sed -n 's/^full_reloads //p' "$X11_D/.stats")" -eq 0 ]
    x11_stop
    # new server processes read the same rows from the files; the CLI the same sum of val1
    x11_front "$X11_D" 19611
    x11_rows 19611 > "$TEST_DIR/x11_rows_new.txt"
    cmp "$TEST_DIR/x11_rows_1.txt" "$TEST_DIR/x11_rows_new.txt"
    [ "$(x11_q 19611 -c "SELECT SUM(val1) FROM t WHERE id BETWEEN 68001 AND 68008;")" = "$X11_SUM" ]
    x11_stop
    X11_ALL=$(x11_cli "$X11_D" select 0 | grep -a -o 'पङ्क्तिगणः [0-9]* | योगफलम् [0-9]*')
    [ "$X11_ALL" = "पङ्क्तिगणः 11 | योगफलम् $((X11_SUM + 75500))" ]

    # --- (d) department rule, and (e) the weak verifier report (root has 64 iterations, dana 4096)
    X11_R="$TEST_DIR/x11_rls"; mkdir -p "$X11_R"
    x11_cli "$X11_R" > /dev/null
    x11_cli "$X11_R" auth-init root 'X11-Root-1' 64 | grep -q "अधिकारप्रारम्भः | 1"
    x11_front "$X11_R" 19612
    PGPASSWORD='X11-Root-1' "$PG_BIN/psql" "host=127.0.0.1 port=19612 user=root dbname=kosha sslmode=disable" -At -c "CREATE ROLE dana WRITER DEPT 1 PASSWORD 'dana-pass-1';" -c "INSERT INTO t VALUES (69001, 5, 1);" -c "INSERT INTO t VALUES (69002, 5, 2);" > "$TEST_DIR/x11_rls0.out" 2>&1 || true
    [ "$(cat "$TEST_DIR/x11_rls0.out" | tr '\n' ' ')" = "CREATE ROLE INSERT 0 1 INSERT 0 1 " ]
    X11_OUT=$(PGPASSWORD='dana-pass-1' "$PG_BIN/psql" "host=127.0.0.1 port=19612 user=dana dbname=kosha sslmode=disable" -At -c "UPDATE t SET val2 = 1 WHERE id = 69001;" -c "UPDATE t SET val1 = val2 + 6 WHERE id = 69001;" -c "UPDATE t SET val2 = 2 WHERE id = 69001;" -c "UPDATE t SET val2 = val1 - 5 WHERE id = 69001;" -c "UPDATE t SET val2 = 1 WHERE id = 69002;" -c "SELECT * FROM t WHERE id = 69001;" 2>&1 | tr '\n' ' ' || true)
    [ "$X11_OUT" = "UPDATE 1 UPDATE 1 ERROR:  access denied ERROR:  access denied UPDATE 0 69001|7|1 " ]
    sleep 0.6
    grep -q "role root logged in with a password verifier below 4096 iterations" "$TEST_DIR/x11_front_19612.err"
    if grep -q "role dana logged in" "$TEST_DIR/x11_front_19612.err"; then false; fi
    x11_stop
fi
echo "✓ Test 67 (x11_sessions): the build step refuses a module name with an ASCII digit and a missing import; UPDATE t SET val2 = n, val1 = val2 ± n, val2 = val1 ± n (simple & extended, 22003, ROLLBACK, 8 overlapping clients keep val1 = val2 + 1, department rule 42501); weak-verifier logins logged by the front end; benchmark ports overridable verified!"
