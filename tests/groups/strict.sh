# Test group: statements the server does not implement are answered with an error. Before v0.9.6 they were
# answered with rows of table t, and writes naming another table (or using another WHERE form) changed table t.
# Port 15880.
if [ -n "$PG_BIN" ]; then
    ST_DIR="$TEST_DIR/strict_live"
    mkdir -p "$ST_DIR"
    YANTRA_STEPS=20000000 YANTRA_FILES="$ST_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1
    st_one() {  # st_one <statement>: one server process, one statement, output in $ST_OUT
        : > "$TEST_DIR/st.err"
        YANTRA_STEPS=4000000000 yantra-run --files "$ST_DIR" --record-events "$TEST_DIR/st.log" --listen "127.0.0.1:15880" build/kosha_pg.elf > /dev/null 2> "$TEST_DIR/st.err" &
        local pid=$!
        for _ in $(seq 1 100); do grep -q "socket: listening" "$TEST_DIR/st.err" 2>/dev/null && break; sleep 0.05; done
        ST_OUT=$("$PG_BIN/psql" "host=127.0.0.1 port=15880 user=x dbname=kosha sslmode=disable" -At "$@" 2>&1 || true)
        wait "$pid" || true
    }
    ST_SQL=(
        "SELECT version();" "FOO BAR;" "SHOW server_version;" "VACUUM;" "SELECT 1+1;" "DO 101;"
        "SELECT * FROM nosuch;" "SELECT nosuchcol FROM t;"
        "SELECT * FROM t WHERE id > 101;" "SELECT * FROM t WHERE val1 = 25000;" "SELECT * FROM t WHERE name = 'x';"
        "SELECT * FROM t WHERE id = 101 AND val1 > 99999;" "SELECT * FROM t WHERE id = 101 OR id = 102;"
        "SELECT * FROM t ORDER BY id;" "SELECT * FROM t LIMIT 1 OFFSET 1;"
        "DELETE FROM nosuch WHERE id = 101;" "UPDATE nosuch SET val1 = 5 WHERE id = 102;" "INSERT INTO nosuch VALUES (555, 1, 1);"
        "DELETE FROM t WHERE val1 = 24000;" "DELETE FROM t;" "UPDATE t SET val1 = 1;" "DELETE FROM t WHERE id > 102;"
        "DELETE FROM t WHERE id = 101 OR id = 102;" "UPDATE t SET val1 = 7 WHERE id > 0;" "UPDATE t SET val2 = val2 * 9 WHERE id = 101;"
        "INSERT INTO t VALUES (777, -5, 1);" "INSERT INTO t VALUES (1,2,3),(4,5,6);" "INSERT INTO t (id, val1, val2) VALUES (8, 8, 1);"
        "DEALLOCATE 101;"
    )
    ST_ARGS=()
    for ST_Q in "${ST_SQL[@]}"; do ST_ARGS+=(-c "$ST_Q"); done
    st_one "${ST_ARGS[@]}" -c "SELECT * FROM t;"
    # every one of them is an error, and table t still holds exactly its three rows, unchanged
    [ "$(grep -c "^ERROR:" <<< "$ST_OUT")" -eq "${#ST_SQL[@]}" ]
    [ "$(grep -c "ERROR:  relation does not exist" <<< "$ST_OUT")" -eq 4 ]
    [ "$(grep -c "ERROR:  column does not exist" <<< "$ST_OUT")" -eq 1 ]
    [ "$(grep -c "ERROR:  WHERE form not supported" <<< "$ST_OUT")" -eq 9 ]
    [ "$(grep -c "ERROR:  ORDER BY form not supported" <<< "$ST_OUT")" -eq 1 ]
    [ "$(grep -v "^ERROR:" <<< "$ST_OUT")" = "101|25000|1
102|26500|1
103|24000|2" ]
    YANTRA_STEPS=200000000 YANTRA_FILES="$ST_DIR" sassembly-run build/kosha_t1.elf select 0 2>&1 | grep -q "पङ्क्तिगणः 3 | योगफलम् 75500"
    # the forms that are implemented still answer as before
    st_one -c "SELECT * FROM t WHERE id = 102;" -c "select id, val1, name from t where id=102;" \
        -c "SELECT * FROM t WHERE val1 >= 25000;" -c "SELECT * FROM t WHERE val1 > 25000 LIMIT 5;" \
        -c "SELECT COUNT(*), SUM(val1) FROM t WHERE id BETWEEN 101 AND 102;" -c "SELECT * FROM t ORDER BY val1 DESC LIMIT 2;" \
        -c "SELECT val2, COUNT(*), SUM(val1), MAX(val1) FROM t GROUP BY val2 HAVING AVG(val1) >= 25000;" \
        -c "SELECT t.id, t.val1, d.id, d.budget FROM t JOIN depts d ON t.val2 = d.id;" \
        -c "UPDATE t SET val1=9 WHERE id=103;" -c "UPDATE t SET name = 'x;y WHERE' WHERE id = 103;" \
        -c "DELETE FROM t WHERE id = 101;" -c "INSERT INTO t VALUES (500,6,1);" -c "SELECT id, val1, name FROM t;"
    if grep -q "ERROR" <<< "$ST_OUT"; then false; fi
    [ "$ST_OUT" = "102|26500|1
102|26500|
101|25000|1
102|26500|1
102|26500|1
2|51500
102|26500|1
101|25000|1
1|2|51500|26500
101|25000|1|100000
102|26500|1|100000
103|24000|2|80000
UPDATE 1
UPDATE 1
DELETE 1
INSERT 0 1
102|26500|
103|9|x;y WHERE
500|6|" ]
    echo "✓ Test 37: unsupported statements, unknown tables and columns, and unsupported WHERE / ORDER BY forms are errors (29 statements; table t unchanged), implemented forms unchanged!"
fi
