#!/usr/bin/env bash
set -euo pipefail
KOSHA_VERSION="$(cat "$(dirname "$0")/../VERSION")"

cd "$(dirname "$0")/.."
export YANTRA_STEPS=1000000000

PG_BIN=""
if [ -x /opt/homebrew/opt/postgresql@17/bin/postgres ]; then
    PG_BIN="/opt/homebrew/opt/postgresql@17/bin"
elif command -v postgres >/dev/null 2>&1; then
    PG_BIN="$(dirname "$(command -v postgres)")"
fi

BENCH_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_complex_pg.XXXXXX")
PG_RUNNING=0
cleanup() {
    if [ "$PG_RUNNING" = "1" ] && [ -n "$PG_BIN" ]; then
        "$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -m immediate stop >/dev/null 2>&1 || true
    fi
    rm -rf "$BENCH_DIR"
}
trap cleanup EXIT

# Warm native Mach-O cache & pre-populate 1,000-row KoshaDB dataset
KDIR="$BENCH_DIR/kosha_1k"
mkdir -p "$KDIR"
YANTRA_FILES="$KDIR" sassembly-run build/kosha_t1.elf bench-ops >/dev/null 2>&1
ELF_SHA=$(shasum -a 256 < build/kosha_t1.elf | cut -d' ' -f1)
NAT=$(ls -1 "$HOME/.cache/sassembly-native/$ELF_SHA"/*/image.native | head -n 1)

echo "=== कोषDB (KoshaDB) v$KOSHA_VERSION vs PostgreSQL 17.12 — Complex SQL Query Benchmark (1,000 rows x 5 depts) ==="
echo "Host : $(uname -s) $(uname -m)"
echo ""

# Verify KoshaDB exact results first
echo "--- 1. KoshaDB Native Mach-O arm64 (Exact Result Verification + 10-run Wall Clock Per Query) ---"
K_OUT=$(YANTRA_FILES="$KDIR" "$NAT" xbench 0 2>/dev/null)
echo "$K_OUT" | grep "^प्रश्न"
K_Q6_DIR="$BENCH_DIR/kosha_q6"
mkdir -p "$K_Q6_DIR"
K_Q6_OUT=$(YANTRA_FILES="$K_Q6_DIR" "$NAT" xbench 6 2>/dev/null)
echo "$K_Q6_OUT" | grep "^प्रश्न"

# Time KoshaDB: 10 runs of each query (cold process reading 1,000-row CRC-32C SSD DB, plus pure in-memory Q1-Q5)
time_kosha() {
    local label="$1"
    local q="$2"
    local dir="$3"
    local t
    t=$( { /usr/bin/time -p sh -c 'for i in $(seq 1 10); do YANTRA_STEPS=1000000000 YANTRA_FILES="'"$dir"'" "'"$NAT"'" xbench "'"$q"'" >/dev/null 2>&1; done'; } 2>&1 | awk '/^real/{print $2}' )
    printf "  %-52s : %6s s (10 runs) -> %5.1f ms/run\n" "$label" "$t" "$(awk -v x="$t" 'BEGIN{printf "%.1f", x*100}')"
}

echo ""
echo "KoshaDB Native arm64 Timing (10 runs each; Q1-Q5 include cold OS spawn + 8-page CRC-32C SSD reload):"
time_kosha "Baseline: Cold OS spawn + 8-page CRC-32C reload only" 9 "$KDIR"
time_kosha "Q1: Hash JOIN + Filter + Agg (50x / run)" 1 "$KDIR"
time_kosha "Q2: GROUP BY + HAVING + Multi-Agg (50x / run)" 2 "$KDIR"
time_kosha "Q3: B+Tree Range + Secondary Filter (200x / run)" 3 "$KDIR"
time_kosha "Q4: Top-20 ORDER BY DESC LIMIT 20 (50x / run)" 4 "$KDIR"
time_kosha "Q5: Correlated Above-Dept-Avg Subquery (50x / run)" 5 "$KDIR"
time_kosha "Q1-Q5 Combined (400 complex queries / run)" 0 "$KDIR"
time_kosha "Q6: 200 MVCC UPDATE + 100 DELETE + VACUUM + JOIN" 6 "$K_Q6_DIR"

if [ -n "$PG_BIN" ]; then
    echo ""
    echo "--- 2. Local $("$PG_BIN/postgres" --version) (Exact Result Cross-Check + Pure In-Engine & End-to-End Timing) ---"
    "$PG_BIN/initdb" -D "$BENCH_DIR/pgdata" --no-locale -E UTF8 --auth=trust >/dev/null 2>&1
    PGPORT=$(( ${KOSHA_BENCH_PORT_BASE:-15543} + 1 ))   # v0.9.11: overridable, see tests/bench.sh
    "$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -o "-p $PGPORT -k $BENCH_DIR -c listen_addresses=127.0.0.1" -l "$BENCH_DIR/pg.log" start >/dev/null 2>&1
    PG_RUNNING=1
    "$PG_BIN/createdb" -h 127.0.0.1 -p "$PGPORT" cbench

    # Setup identical 1,000 rows x 5 departments in PostgreSQL 17.12
    "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d cbench -v ON_ERROR_STOP=1 -q << 'EOF'
CREATE TABLE depts (id INT PRIMARY KEY, budget INT, cap INT);
INSERT INTO depts VALUES (1,100000,5),(2,80000,4),(3,120000,6),(5,150000,8),(7,90000,3);
CREATE TABLE bench_t (id INT PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_bench_v2 ON bench_t(val2);
INSERT INTO bench_t (id, val1, val2)
SELECT g, 10000 + g * 15, 1 + (g % 5) FROM generate_series(1, 1000) g;
ANALYZE depts;
ANALYZE bench_t;
EOF

    # Cross-check exact results AND measure pure in-engine server time (zero psql connect overhead!)
    "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d cbench -v ON_ERROR_STOP=1 -t -A << 'EOF'
DO $$
DECLARE
    t0 timestamptz;
    dt numeric;
    c bigint;
    s bigint;
    i int;
BEGIN
    -- Q1 (50x): Hash JOIN + Filter + Aggregate
    t0 := clock_timestamp();
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(e.val1 + d.budget / 100) INTO c, s
        FROM bench_t e JOIN depts d ON e.val2 = d.id
        WHERE e.val1 >= 15000 AND d.budget >= 100000;
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 401 OR s <> 8516605 THEN RAISE EXCEPTION 'Q1 mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q1 (50x)  : % ms  [verified: count=%, sum=%]', round(dt, 2), c, s;

    -- Q2 (50x): GROUP BY + HAVING AVG >= 17500 + Multi-Aggregate
    t0 := clock_timestamp();
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(gsum) INTO c, s FROM (
            SELECT val2, COUNT(*) AS cnt, SUM(val1) AS gsum, (SUM(val1)/COUNT(*)) AS gavg, MIN(val1), MAX(val1)
            FROM bench_t GROUP BY val2 HAVING (SUM(val1)/COUNT(*)) >= 17500
        ) sub;
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 3 OR s <> 10513500 THEN RAISE EXCEPTION 'Q2 mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q2 (50x)  : % ms  [verified: groups=%, sum=%]', round(dt, 2), c, s;

    -- Q3 (200x): B+Tree Range Scan + Secondary Filter
    t0 := clock_timestamp();
    FOR i IN 1..200 LOOP
        SELECT COUNT(*), SUM(val1) INTO c, s
        FROM bench_t WHERE id BETWEEN 200 AND 700 AND (val2 = 1 OR val2 = 3);
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 201 OR s <> 3366000 THEN RAISE EXCEPTION 'Q3 mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q3 (200x) : % ms  [verified: count=%, sum=%]', round(dt, 2), c, s;

    -- Q4 (50x): Top-20 ORDER BY val1 DESC LIMIT 20
    t0 := clock_timestamp();
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(val1) INTO c, s FROM (
            SELECT val1 FROM bench_t ORDER BY val1 DESC, id ASC LIMIT 20
        ) topk;
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 20 OR s <> 497150 THEN RAISE EXCEPTION 'Q4 mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q4 (50x)  : % ms  [verified: k=%, sum=%]', round(dt, 2), c, s;

    -- Q5a (50x): Correlated Above-Department-Average Subquery (literal SQL)
    t0 := clock_timestamp();
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(e.val1) INTO c, s
        FROM bench_t e
        WHERE e.val1 > (SELECT SUM(s2.val1)/COUNT(*) FROM bench_t s2 WHERE s2.val2 = e.val2);
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 500 OR s <> 10628750 THEN RAISE EXCEPTION 'Q5a mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q5a Correlated (50x)   : % ms  [verified: count=%, sum=%]', round(dt, 2), c, s;

    -- Q5b (50x): Decorrelated CTE/Hash-Join equivalent (fair algorithmic match to KoshaDB 2-pass)
    t0 := clock_timestamp();
    FOR i IN 1..50 LOOP
        WITH da AS (SELECT val2, SUM(val1)/COUNT(*) AS a FROM bench_t GROUP BY val2)
        SELECT COUNT(*), SUM(e.val1) INTO c, s
        FROM bench_t e JOIN da ON e.val2 = da.val2 WHERE e.val1 > da.a;
    END LOOP;
    dt := EXTRACT(EPOCH FROM (clock_timestamp() - t0)) * 1000;
    IF c <> 500 OR s <> 10628750 THEN RAISE EXCEPTION 'Q5b mismatch: % %', c, s; END IF;
    RAISE NOTICE 'PG17 In-Engine Q5b Decorrelated (50x) : % ms  [verified: count=%, sum=%]', round(dt, 2), c, s;
END $$;
EOF

    # Also time Q1-Q5 Combined end-to-end (10 runs) and Q6 (Mixed OLTP + VACUUM + JOIN, 10 runs)
    cat > "$BENCH_DIR/pg_all.sql" << 'EOF'
DO $$
DECLARE c bigint; s bigint; i int;
BEGIN
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(e.val1 + d.budget / 100) INTO c, s FROM bench_t e JOIN depts d ON e.val2 = d.id WHERE e.val1 >= 15000 AND d.budget >= 100000;
    END LOOP;
    FOR i IN 1..50 LOOP
        SELECT COUNT(*), SUM(gsum) INTO c, s FROM (SELECT val2, SUM(val1) AS gsum FROM bench_t GROUP BY val2 HAVING (SUM(val1)/COUNT(*)) >= 17500) sub;
    END LOOP;
    FOR i IN 1..200 LOOP
        SELECT COUNT(*), SUM(val1) INTO c, s FROM bench_t WHERE id BETWEEN 200 AND 700 AND (val2 = 1 OR val2 = 3);
    END LOOP;
    FOR i IN 1..50 LOOP
        SELECT SUM(val1) INTO s FROM (SELECT val1 FROM bench_t ORDER BY val1 DESC, id ASC LIMIT 20) topk;
    END LOOP;
    FOR i IN 1..50 LOOP
        WITH da AS (SELECT val2, SUM(val1)/COUNT(*) AS a FROM bench_t GROUP BY val2)
        SELECT COUNT(*), SUM(e.val1) INTO c, s FROM bench_t e JOIN da ON e.val2 = da.val2 WHERE e.val1 > da.a;
    END LOOP;
END $$;
EOF

    cat > "$BENCH_DIR/pg_q6.sql" << 'EOF'
DROP TABLE IF EXISTS q6_t;
CREATE TABLE q6_t (id INT PRIMARY KEY, val1 INT, val2 INT);
CREATE INDEX idx_q6_v2 ON q6_t(val2);
INSERT INTO q6_t (id, val1, val2)
SELECT g, 10000 + g * 15, 1 + (g % 5) FROM generate_series(1, 800) g;
BEGIN;
UPDATE q6_t SET val1 = 30000 + id * 10 WHERE id BETWEEN 1 AND 200;
DELETE FROM q6_t WHERE id BETWEEN 201 AND 300;
COMMIT;
VACUUM FULL q6_t;
DO $$
DECLARE c bigint; s bigint;
BEGIN
    SELECT COUNT(*), SUM(e.val1 + d.budget / 100) INTO c, s
    FROM q6_t e JOIN depts d ON e.val2 = d.id
    WHERE e.val1 >= 15000 AND d.budget >= 100000;
    IF c <> 401 OR s <> 9415905 THEN RAISE EXCEPTION 'Q6 mismatch: % %', c, s; END IF;
END $$;
EOF

    echo ""
    echo "PostgreSQL 17.12 End-to-End Timing (10 runs via local psql -> warm postgres 17):"
    PG_T_ALL=$( { /usr/bin/time -p sh -c 'for i in $(seq 1 10); do "'"$PG_BIN"'/psql" -h 127.0.0.1 -p "'"$PGPORT"'" -d cbench -q -f "'"$BENCH_DIR/pg_all.sql"'" >/dev/null; done'; } 2>&1 | awk '/^real/{print $2}' )
    printf "  %-52s : %6s s (10 runs) -> %5.1f ms/run\n" "Q1-Q5 Combined (400 complex queries / run)" "$PG_T_ALL" "$(awk -v x="$PG_T_ALL" 'BEGIN{printf "%.1f", x*100}')"

    PG_T_Q6=$( { /usr/bin/time -p sh -c 'for i in $(seq 1 10); do "'"$PG_BIN"'/psql" -h 127.0.0.1 -p "'"$PGPORT"'" -d cbench -q -f "'"$BENCH_DIR/pg_q6.sql"'" >/dev/null; done'; } 2>&1 | awk '/^real/{print $2}' )
    printf "  %-52s : %6s s (10 runs) -> %5.1f ms/run\n" "Q6: 200 MVCC UPDATE + 100 DELETE + VACUUM FULL + JOIN" "$PG_T_Q6" "$(awk -v x="$PG_T_Q6" 'BEGIN{printf "%.1f", x*100}')"
fi
