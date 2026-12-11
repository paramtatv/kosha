#!/usr/bin/env bash
set -Eeuo pipefail
# v0.9.8: a step that fails says which one. Several steps run with their output discarded or filtered
# (the compile through grep, initdb and pg_ctl to /dev/null); when one of them failed, the script used to
# stop with nothing but make's "Error 1".
trap 'rc=$?; echo "bench: stopped at line $LINENO with status $rc: $BASH_COMMAND" >&2' ERR
KOSHA_VERSION="$(cat "$(dirname "$0")/../VERSION")"

cd "$(dirname "$0")/.."
export YANTRA_STEPS=100000000

PG_BIN=""
if [ -x /opt/homebrew/opt/postgresql@17/bin/postgres ]; then
    PG_BIN="/opt/homebrew/opt/postgresql@17/bin"
elif command -v postgres >/dev/null 2>&1; then
    PG_BIN="$(dirname "$(command -v postgres)")"
fi

# Same source list as T1_SRCS in the Makefile (kosha.t1 imports crypto.t1 and auth_catalog.t1 since v0.9.0)
ENGINE_SRCS="src/crc32c.t1 src/crypto.t1 src/ed25519.t1 src/btree.t1 src/locks.t1 src/security.t1 src/tde_admin.t1 src/auth_catalog.t1 src/ha_raft.t1 src/complex_bench.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1 src/schema_catalog.t1 src/dyn_admin.t1 src/kosha.t1"

echo "=== कोषDB (KoshaDB) v$KOSHA_VERSION vs PostgreSQL 17 Head-to-Head Benchmark ==="
echo "Host             : $(uname -s) $(uname -m)"
echo "Source           : $(cat $ENGINE_SRCS | wc -l | tr -d ' ') lines (16 engine modules) + $(wc -l < src/pgwire.t1 | tr -d ' ') lines pgwire v3.0 server"
echo "Stage 1 ELF64    : $(wc -c < build/kosha_t1.elf | tr -d ' ') bytes (engine) | $(wc -c < build/kosha_pg.elf | tr -d ' ') bytes (pgwire v3.0 TCP server)"

echo ""
echo "--- 1. Native Stage 1 15-Module Compile (sassembly-build) ---"
# v0.9.9: as `make build` does, the image is compiled from copies without the routines the CLI never calls
# (tools/build/shake.py); the timed step is the compile itself
# v0.9.11: compiled into a temporary directory; the benchmark no longer rewrites build/kosha_t1.elf or
# build/t1_src (it runs the image `make build` made, and says so when that image is not the one the sources give)
BUILD_TMP=$(mktemp -d "${TMPDIR:-/tmp}/kosha_bench_build.XXXXXX")
python3 tools/build/shake.py --entry कोषः मुख्यम् --out "$BUILD_TMP/t1_src" $ENGINE_SRCS > /dev/null 2>&1
ENGINE_SHAKEN=""
for f in $ENGINE_SRCS; do ENGINE_SHAKEN="$ENGINE_SHAKEN $BUILD_TMP/t1_src/$(basename "$f")"; done
BUILD_OUT=$(/usr/bin/time -p sassembly-build --entry कोषः मुख्यम् -o "$BUILD_TMP/kosha_t1.elf" $ENGINE_SHAKEN 2>&1) || {
    echo "bench: sassembly-build failed. Its output:" >&2
    echo "$BUILD_OUT" >&2
    rm -rf "$BUILD_TMP"
    exit 1
}
grep -E "^(real|user|sys)" <<< "$BUILD_OUT"
if ! cmp -s "$BUILD_TMP/kosha_t1.elf" build/kosha_t1.elf; then
    echo "bench: note: build/kosha_t1.elf differs from what the sources compile to (run make build); measuring build/kosha_t1.elf"
fi
rm -rf "$BUILD_TMP"

BENCH_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v07_pgbench.XXXXXX")
PG_RUNNING=0
cleanup() {
    if [ "$PG_RUNNING" = "1" ] && [ -n "$PG_BIN" ]; then
        "$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -m immediate stop >/dev/null 2>&1 || true
    fi
    rm -rf "$BENCH_DIR"
}
trap cleanup EXIT

KOSHA_DIR="$BENCH_DIR/kosha_data"
mkdir -p "$KOSHA_DIR"
YANTRA_FILES="$KOSHA_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1

ELF_SHA=$(shasum -a 256 < build/kosha_t1.elf | cut -d' ' -f1)
NATIVE_BIN=$(ls -1 "$HOME/.cache/sassembly-native/$ELF_SHA"/*/image.native | head -n 1)

echo ""
echo "--- 2. KoshaDB v$KOSHA_VERSION Native Mach-O arm64 (256-Table CRC-32C + 8 PG Types + 32K Pool + pgvector + Apache AGE) ---"
echo "Native Mach-O    : $(du -h "$NATIVE_BIN" | cut -f1) ($NATIVE_BIN)"
rm -rf "${KOSHA_DIR:?}"/*
/usr/bin/time -l sh -c "YANTRA_STEPS=100000000 YANTRA_FILES='$KOSHA_DIR' '$NATIVE_BIN' >/dev/null 2>&1" 2>&1 | grep -E "real|maximum resident set size|peak memory footprint"

# Time a workload loop. A run that fails, or a timer that prints nothing, stops the benchmark with the
# exit status and the raw output, instead of a bare "Error 1" (numbers from a partial loop are not results).
run_timed() {
    local label="$1" script="$2" out rc
    set +e
    out=$(/usr/bin/time -p sh -c "$script" 2>&1)
    rc=$?
    set -e
    echo "$out" | grep -E "^(real|user|sys)" || true
    if [ "$rc" -ne 0 ] || echo "$out" | grep -q "KOSHA_RUN_FAILED" || ! echo "$out" | grep -q "^real"; then
        echo "bench: workload $label did not complete cleanly (timer exit status $rc). Raw output:" >&2
        echo "$out" >&2
        exit 1
    fi
}

echo "A) 20 consecutive cold runs (2-table MVCC + JOIN + GROUP BY + ORDER BY + 8-page CRC-32C checkpoint):"
run_timed A '
  for i in $(seq 1 20); do
    rm -rf "'"${KOSHA_DIR:?}"'"/*
    YANTRA_STEPS=100000000 YANTRA_FILES="'"$KOSHA_DIR"'" "'"$NATIVE_BIN"'" >/dev/null 2>&1 || echo "KOSHA_RUN_FAILED iteration=$i status=$?"
  done
'

echo "B) 10 consecutive runs of Sustained Scale Workload (1,000 MVCC inserts + B+Tree build + 10,000 O(log N) lookups + 8-page CRC-32C flush):"
run_timed B '
  for i in $(seq 1 10); do
    rm -rf "'"${KOSHA_DIR:?}"'"/*
    YANTRA_STEPS=100000000 YANTRA_FILES="'"$KOSHA_DIR"'" "'"$NATIVE_BIN"'" bench-ops >/dev/null 2>&1 || echo "KOSHA_RUN_FAILED iteration=$i status=$?"
  done
'

echo "C) 10 consecutive runs of 4K Scale Workload (4,000 MVCC inserts + B+Tree build + 20,000 O(log N) lookups + 8-page CRC-32C flush):"
run_timed C '
  for i in $(seq 1 10); do
    rm -rf "'"${KOSHA_DIR:?}"'"/*
    YANTRA_STEPS=1000000000 YANTRA_FILES="'"$KOSHA_DIR"'" "'"$NATIVE_BIN"'" bench-ops 4000 >/dev/null 2>&1 || echo "KOSHA_RUN_FAILED iteration=$i status=$?"
  done
'

if [ -n "$PG_BIN" ]; then
    echo ""
    echo "--- 3. Local $("$PG_BIN/postgres" --version) (Same Apple Silicon Host, Dedicated Ephemeral Cluster) ---"
    "$PG_BIN/initdb" -D "$BENCH_DIR/pgdata" --no-locale -E UTF8 --auth=trust > "$BENCH_DIR/initdb.out" 2>&1 || {
        echo "bench: initdb failed:" >&2; cat "$BENCH_DIR/initdb.out" >&2; exit 1; }
    # v0.9.11: KOSHA_BENCH_PORT_BASE moves every benchmark port (bench.sh base+0, bench_complex.sh +1,
    # bench_vec_graph.sh +2, postgresbench.sh +5 and +6..+8); unset, the ports are those of earlier releases.
    # A PostgreSQL left over from an interrupted run, or a second benchmark on the same port, makes this start fail.
    PGPORT=$(( ${KOSHA_BENCH_PORT_BASE:-15543} + 0 ))
    "$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -o "-p $PGPORT -k $BENCH_DIR -c listen_addresses=127.0.0.1" -l "$BENCH_DIR/pg.log" start > "$BENCH_DIR/pg_ctl.out" 2>&1 || {
        echo "bench: the PostgreSQL cluster did not start on port $PGPORT (is another one using it?):" >&2
        cat "$BENCH_DIR/pg_ctl.out" "$BENCH_DIR/pg.log" >&2 2>/dev/null || true
        exit 1
    }
    PG_RUNNING=1
    "$PG_BIN/createdb" -h 127.0.0.1 -p "$PGPORT" benchdb

    PG_MASTER_PID=$(head -n 1 "$BENCH_DIR/pgdata/postmaster.pid")
    PG_RSS_KB=$(ps -o rss= -p "$PG_MASTER_PID" | tr -d ' ')
    echo "PostgreSQL server process RSS (postmaster alone, idle): ${PG_RSS_KB} KB"

    SQL_A="$BENCH_DIR/bench_a.sql"
    cat > "$SQL_A" << 'EOF'
DROP TABLE IF EXISTS t, depts;
CREATE TABLE depts (id INT PRIMARY KEY, budget INT, cap INT);
INSERT INTO depts VALUES (1,100000,5),(2,80000,4),(3,120000,6),(5,150000,8),(7,90000,3);
CREATE TABLE t (id INT PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_dept ON t(val2);
BEGIN;
INSERT INTO t VALUES (101, 25000, 1), (102, 22000, 1), (103, 24000, 2), (104, 20000, 2);
COMMIT;
BEGIN;
UPDATE t SET val1 = 26500 WHERE id = 102;
COMMIT;
BEGIN;
INSERT INTO t VALUES (999, 99999, 9);
DELETE FROM t WHERE id = 103;
ROLLBACK;
BEGIN;
DELETE FROM t WHERE id = 104;
COMMIT;
VACUUM t;
SELECT id, val1, val2 FROM t WHERE id BETWEEN 101 AND 103;
SELECT t.id, t.val1, d.id, d.budget FROM t JOIN depts d ON t.val2 = d.id;
SELECT val2, COUNT(*), SUM(val1), AVG(val1), MAX(val1) FROM t GROUP BY val2;
SELECT id, val1, val2 FROM t ORDER BY val1 DESC LIMIT 2;
EOF

    SQL_B="$BENCH_DIR/bench_b.sql"
    cat > "$SQL_B" << 'EOF'
DROP TABLE IF EXISTS bench_t;
CREATE TABLE bench_t (id INT PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_b_v2 ON bench_t(val2);
BEGIN;
INSERT INTO bench_t (id, val1, val2)
SELECT g, 10000 + g * 15, 1 + (g % 5) FROM generate_series(1, 1000) g;
COMMIT;
DO $$
DECLARE
    total BIGINT := 0;
    v INT;
    k INT;
BEGIN
    FOR i IN 0..9999 LOOP
        k := 1 + ((i * 7) % 1000);
        SELECT val1 INTO v FROM bench_t WHERE id = k;
        total := total + v;
    END LOOP;
    IF total <> 175075000 THEN
        RAISE EXCEPTION 'Sum mismatch: %', total;
    END IF;
END $$;
CHECKPOINT;
EOF

    SQL_C="$BENCH_DIR/bench_c.sql"
    cat > "$SQL_C" << 'EOF'
DROP TABLE IF EXISTS bench_4k;
CREATE TABLE bench_4k (id INT PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_b4_v2 ON bench_4k(val2);
BEGIN;
INSERT INTO bench_4k (id, val1, val2)
SELECT g, 10000 + g * 15, 1 + (g % 5) FROM generate_series(1, 4000) g;
COMMIT;
DO $$
DECLARE
    total BIGINT := 0;
    v INT;
    k INT;
BEGIN
    FOR i IN 0..19999 LOOP
        k := 1 + ((i * 7) % 4000);
        SELECT val1 INTO v FROM bench_4k WHERE id = k;
        total := total + v;
    END LOOP;
    IF total <> 800150000 THEN
        RAISE EXCEPTION 'Sum mismatch: %', total;
    END IF;
END $$;
CHECKPOINT;
EOF

    echo "A) 20 consecutive runs via local PostgreSQL 17 (identical 2-table MVCC + JOIN + GROUP BY + ORDER BY):"
    /usr/bin/time -p sh -c '
      for i in $(seq 1 20); do
        "'"$PG_BIN"'/psql" -h 127.0.0.1 -p "'"$PGPORT"'" -d benchdb -q -f "'"$SQL_A"'" >/dev/null
      done
    ' 2>&1 | grep -E "^(real|user|sys)"

    echo "B) 10 consecutive runs via local PostgreSQL 17 (identical 1,000 inserts + 10,000 PK lookups + CHECKPOINT):"
    /usr/bin/time -p sh -c '
      for i in $(seq 1 10); do
        "'"$PG_BIN"'/psql" -h 127.0.0.1 -p "'"$PGPORT"'" -d benchdb -q -f "'"$SQL_B"'" >/dev/null
      done
    ' 2>&1 | grep -E "^(real|user|sys)"

    echo "C) 10 consecutive runs via local PostgreSQL 17 (identical 4,000 inserts + 20,000 PK lookups + CHECKPOINT):"
    /usr/bin/time -p sh -c '
      for i in $(seq 1 10); do
        "'"$PG_BIN"'/psql" -h 127.0.0.1 -p "'"$PGPORT"'" -d benchdb -q -f "'"$SQL_C"'" >/dev/null
      done
    ' 2>&1 | grep -E "^(real|user|sys)"

    PG_ALL_RSS_KB=$(PGM=$(head -1 "$BENCH_DIR/pgdata/postmaster.pid" 2>/dev/null); ps -eo pid=,ppid=,rss= | awk -v m="${PGM:-0}" '$1==m||$2==m{s+=$3} END{print s+0}')
    echo "PostgreSQL 17 total cluster RSS (benchmark postmaster and its children): ${PG_ALL_RSS_KB} KB"
else
    echo "PostgreSQL not installed locally (install with: brew install postgresql@17)"
fi
