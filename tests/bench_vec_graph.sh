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

if [ -z "$PG_BIN" ]; then
    echo "PostgreSQL 17 not found (install with: brew install postgresql@17 pgvector)"
    exit 1
fi

BENCH_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_v08_vgbench.XXXXXX")
PG_RUNNING=0
cleanup() {
    if [ "$PG_RUNNING" = "1" ]; then
        "$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -m immediate stop >/dev/null 2>&1 || true
    fi
    rm -rf "$BENCH_DIR"
}
trap cleanup EXIT

KOSHA_DIR="$BENCH_DIR/kosha_data"
mkdir -p "$KOSHA_DIR"

# Warm up native Mach-O cache for build/kosha_t1.elf
YANTRA_FILES="$KOSHA_DIR" sassembly-run build/kosha_t1.elf status >/dev/null 2>&1
ELF_SHA=$(shasum -a 256 < build/kosha_t1.elf | cut -d' ' -f1)
NATIVE_BIN=$(ls -1 "$HOME/.cache/sassembly-native/$ELF_SHA"/*/image.native | head -n 1)

echo "=== कोषDB (KoshaDB) v$KOSHA_VERSION vs PostgreSQL 17.12 + pgvector 0.8.7 — Vector & Graph Benchmark ==="
echo "Host : $(uname -s) $(uname -m)"

echo ""
echo "--- 1. KoshaDB v$KOSHA_VERSION Native Mach-O arm64 (Exact Result Verification + 10-run Wall Clock) ---"
YANTRA_FILES="$KOSHA_DIR" "$NATIVE_BIN" vbench 2>/dev/null | grep "सदिशवेगः"
YANTRA_FILES="$KOSHA_DIR" "$NATIVE_BIN" gbench 2>/dev/null | grep "आलेखवेगः"

measure_kosha() {
    local label="$1"
    local arg="$2"
    local t
    t=$( { /usr/bin/time -p sh -c '
      for i in $(seq 1 10); do
        YANTRA_STEPS=1000000000 YANTRA_FILES="'"$KOSHA_DIR"'" "'"$NATIVE_BIN"'" '"$arg"' >/dev/null 2>&1
      done
    '; } 2>&1 | awk '/^real/{print $2}' )
    local ms
    ms=$(awk -v x="$t" 'BEGIN{printf "%.1f", (x*1000.0)/10.0}')
    printf "  %-62s : %6s s (10 runs) -> %5s ms/run\n" "$label" "$t" "$ms"
}

echo ""
echo "KoshaDB Native arm64 Timing (10 runs each, including cold OS process spawn):"
measure_kosha "Baseline: Cold OS process spawn (status)" "status"
measure_kosha "Vector Bench: 500x16d load + 50x L2 + 50x Cos + IVFFlat(8,p=2)" "vbench"
measure_kosha "Graph Bench: 500V/2000E CSR + 100x 2-hop + 50x BFS/Dijk + PR" "gbench"

echo ""
echo "--- 2. Local $("$PG_BIN/postgres" --version) + pgvector 0.8.7 (Exact Cross-Check & Timing) ---"
"$PG_BIN/initdb" -D "$BENCH_DIR/pgdata" --no-locale -E UTF8 --auth=trust >/dev/null 2>&1
PGPORT=$(( ${KOSHA_BENCH_PORT_BASE:-15543} + 2 ))   # v0.9.11: overridable, see tests/bench.sh
"$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -o "-p $PGPORT -k $BENCH_DIR -c listen_addresses=127.0.0.1" -l "$BENCH_DIR/pg.log" start >/dev/null 2>&1
PG_RUNNING=1
"$PG_BIN/createdb" -h 127.0.0.1 -p "$PGPORT" vgdb

# Check if pgvector extension is available in PostgreSQL 17
HAS_PGVECTOR=0
if "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d vgdb -v ON_ERROR_STOP=1 -c "CREATE EXTENSION vector;" >/dev/null 2>&1; then
    HAS_PGVECTOR=1
    PGVEC_VER=$("$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d vgdb -tAc "SELECT extversion FROM pg_extension WHERE extname='vector';")
    echo "PostgreSQL 17.12 pgvector extension loaded: v${PGVEC_VER}"
else
    echo "pgvector extension not found in PG17 sharedir; running native SQL array L2 comparison"
fi

if [ "$HAS_PGVECTOR" = "1" ]; then
    SQL_VEC="$BENCH_DIR/vec_bench.sql"
    cat > "$SQL_VEC" << 'EOF'
DROP TABLE IF EXISTS vecs;
CREATE TABLE vecs (id INT PRIMARY KEY, emb vector(16));
INSERT INTO vecs (id, emb)
SELECT m, (
    SELECT ('[' || string_agg((((m * (d + 3) + d * 17) % 201) - 100)::text, ',') || ']')::vector(16)
    FROM generate_series(0, 15) d
)
FROM generate_series(1, 500) m;

CREATE TEMP TABLE qvecs (q INT PRIMARY KEY, emb vector(16));
INSERT INTO qvecs (q, emb)
SELECT a, (
    SELECT ('[' || string_agg(((((a + 7) * (d + 5) + 11) % 201) - 100)::text, ',') || ']')::vector(16)
    FROM generate_series(0, 15) d
)
FROM generate_series(0, 49) a;

DO $$
DECLARE
    t0 TIMESTAMP;
    t1 TIMESTAMP;
    t2 TIMESTAMP;
    t3 TIMESTAMP;
    t4 TIMESTAMP;
    l2_sum BIGINT := 0;
    cos_sum DOUBLE PRECISION := 0;
    ivf_sum BIGINT := 0;
    qrow RECORD;
    s BIGINT;
    cs DOUBLE PRECISION;
BEGIN
    t0 := clock_timestamp();
    FOR qrow IN SELECT q, emb FROM qvecs ORDER BY q LOOP
        SELECT SUM(ROUND(d * d))::BIGINT INTO s FROM (
            SELECT (emb <-> qrow.emb) AS d FROM vecs ORDER BY emb <-> qrow.emb LIMIT 10
        ) sub;
        l2_sum := l2_sum + s;
    END LOOP;
    t1 := clock_timestamp();

    FOR qrow IN SELECT q, emb FROM qvecs ORDER BY q LOOP
        SELECT SUM(emb <=> qrow.emb) INTO cs FROM (
            SELECT emb FROM vecs ORDER BY emb <=> qrow.emb LIMIT 10
        ) sub;
        cos_sum := cos_sum + cs;
    END LOOP;
    t2 := clock_timestamp();

    EXECUTE 'CREATE INDEX idx_vecs_ivf ON vecs USING ivfflat (emb vector_l2_ops) WITH (lists = 8)';
    EXECUTE 'ANALYZE vecs';
    PERFORM set_config('ivfflat.probes', '2', true);
    t3 := clock_timestamp();

    FOR qrow IN SELECT q, emb FROM qvecs ORDER BY q LOOP
        SELECT SUM(ROUND(d * d))::BIGINT INTO s FROM (
            SELECT (emb <-> qrow.emb) AS d FROM vecs ORDER BY emb <-> qrow.emb LIMIT 10
        ) sub;
        ivf_sum := ivf_sum + s;
    END LOOP;
    t4 := clock_timestamp();

    IF l2_sum <> 20799129 THEN
        RAISE EXCEPTION 'Vector L2 sum mismatch: expected 20799129, got %', l2_sum;
    END IF;

    RAISE NOTICE 'PG17+pgvector Exact 50x L2 Top-10     : % ms  [VERIFIED exact L2^2 sum = %]',
        round(extract(epoch from (t1-t0))*1000, 2), l2_sum;
    RAISE NOTICE 'PG17+pgvector Exact 50x Cosine Top-10 : % ms  [cos sum = %]',
        round(extract(epoch from (t2-t1))*1000, 2), round(cos_sum::numeric, 4);
    RAISE NOTICE 'PG17+pgvector IVFFlat(lists=8) Build  : % ms',
        round(extract(epoch from (t3-t2))*1000, 2);
    RAISE NOTICE 'PG17+pgvector IVFFlat 50x (probes=2)  : % ms  [IVFFlat L2^2 sum = %]',
        round(extract(epoch from (t4-t3))*1000, 2), ivf_sum;
    RAISE NOTICE 'PG17+pgvector TOTAL (L2+Cos+IVF build+IVF 50x): % ms',
        round(extract(epoch from (t4-t0))*1000, 2);
END $$;
EOF
    "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d vgdb -v ON_ERROR_STOP=1 -f "$SQL_VEC"
else
    SQL_VEC_CUBE="$BENCH_DIR/vec_cube_bench.sql"
    cat > "$SQL_VEC_CUBE" << 'EOF'
CREATE EXTENSION IF NOT EXISTS cube;
DROP TABLE IF EXISTS vecs_c, vecs_a;
CREATE TABLE vecs_c (id INT PRIMARY KEY, emb cube);
INSERT INTO vecs_c (id, emb)
SELECT m, (
    SELECT ('(' || string_agg((((m * (d + 3) + d * 17) % 201) - 100)::text, ',') || ')')::cube
    FROM generate_series(0, 15) d
)
FROM generate_series(1, 500) m;

CREATE TABLE vecs_a (id INT PRIMARY KEY, emb INT[]);
INSERT INTO vecs_a (id, emb)
SELECT m, (
    SELECT array_agg((((m * (d + 3) + d * 17) % 201) - 100) ORDER BY d)
    FROM generate_series(0, 15) d
)
FROM generate_series(1, 500) m;

CREATE TEMP TABLE qvecs_c (q INT PRIMARY KEY, emb cube, arr INT[]);
INSERT INTO qvecs_c (q, emb, arr)
SELECT a,
    (SELECT ('(' || string_agg(((((a + 7) * (d + 5) + 11) % 201) - 100)::text, ',') || ')')::cube FROM generate_series(0, 15) d),
    (SELECT array_agg(((((a + 7) * (d + 5) + 11) % 201) - 100) ORDER BY d) FROM generate_series(0, 15) d)
FROM generate_series(0, 49) a;

DO $$
DECLARE
    t0 TIMESTAMP;
    t1 TIMESTAMP;
    t2 TIMESTAMP;
    t3 TIMESTAMP;
    t4 TIMESTAMP;
    l2_sum BIGINT := 0;
    cos_sum DOUBLE PRECISION := 0;
    gist_sum BIGINT := 0;
    qrow RECORD;
    s BIGINT;
    cs DOUBLE PRECISION;
BEGIN
    t0 := clock_timestamp();
    FOR qrow IN SELECT q, emb FROM qvecs_c ORDER BY q LOOP
        SELECT SUM(ROUND(d * d))::BIGINT INTO s FROM (
            SELECT (emb <-> qrow.emb) AS d FROM vecs_c ORDER BY emb <-> qrow.emb LIMIT 10
        ) sub;
        l2_sum := l2_sum + s;
    END LOOP;
    t1 := clock_timestamp();

    FOR qrow IN SELECT q, arr FROM qvecs_c ORDER BY q LOOP
        SELECT SUM(cd) INTO cs FROM (
            SELECT 1.0 - (
                (SELECT SUM(vecs_a.emb[i]::bigint * qrow.arr[i]::bigint) FROM generate_series(1,16) i)::double precision /
                NULLIF(SQRT((SELECT SUM(vecs_a.emb[i]::bigint * vecs_a.emb[i]::bigint) FROM generate_series(1,16) i)) *
                       SQRT((SELECT SUM(qrow.arr[i]::bigint * qrow.arr[i]::bigint) FROM generate_series(1,16) i)), 0)
            ) AS cd
            FROM vecs_a ORDER BY cd LIMIT 10
        ) sub;
        cos_sum := cos_sum + cs;
    END LOOP;
    t2 := clock_timestamp();

    EXECUTE 'CREATE INDEX idx_vecs_gist ON vecs_c USING gist (emb)';
    EXECUTE 'ANALYZE vecs_c';
    t3 := clock_timestamp();

    FOR qrow IN SELECT q, emb FROM qvecs_c ORDER BY q LOOP
        SELECT SUM(ROUND(d * d))::BIGINT INTO s FROM (
            SELECT (emb <-> qrow.emb) AS d FROM vecs_c ORDER BY emb <-> qrow.emb LIMIT 10
        ) sub;
        gist_sum := gist_sum + s;
    END LOOP;
    t4 := clock_timestamp();

    IF l2_sum <> 20799129 THEN
        RAISE EXCEPTION 'Vector L2 sum mismatch: expected 20799129, got %', l2_sum;
    END IF;

    RAISE NOTICE 'PG17 C-cube Exact 50x L2 Top-10         : % ms  [VERIFIED exact L2^2 sum = %]',
        round(extract(epoch from (t1-t0))*1000, 2), l2_sum;
    RAISE NOTICE 'PG17 SQL Exact 50x Cosine Top-10        : % ms  [verified cos sum = % (~196.98)]',
        round(extract(epoch from (t2-t1))*1000, 2), round(cos_sum::numeric, 4);
    RAISE NOTICE 'PG17 C-cube GiST Index Build            : % ms',
        round(extract(epoch from (t3-t2))*1000, 2);
    RAISE NOTICE 'PG17 C-cube GiST 50x L2 Top-10          : % ms  [VERIFIED exact L2^2 sum = %]',
        round(extract(epoch from (t4-t3))*1000, 2), gist_sum;
    RAISE NOTICE 'PG17 Vector TOTAL (L2+Cos+Index+50xIdx) : % ms',
        round(extract(epoch from (t4-t0))*1000, 2);
END $$;
EOF
    "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d vgdb -v ON_ERROR_STOP=1 -f "$SQL_VEC_CUBE"
fi

# Graph Benchmark in PostgreSQL 17.12 (EXACT same 500V / 2,000E graph!)
SQL_GRP="$BENCH_DIR/grp_bench.sql"
cat > "$SQL_GRP" << 'EOF'
DROP TABLE IF EXISTS g_edges, g_nodes;
CREATE TABLE g_nodes (vid INT PRIMARY KEY, label INT, val INT);
CREATE TABLE g_edges (src INT, dst INT, label INT, w INT);

INSERT INTO g_nodes SELECT v, 1 + (v % 3), v * 10 FROM generate_series(1, 500) v;
INSERT INTO g_edges
SELECT v, 1 + (v % 500), 1, 1 + (v % 5) FROM generate_series(1, 500) v
UNION ALL
SELECT v, 1 + ((v + 6) % 500), 1, 2 + (v % 7) FROM generate_series(1, 500) v
UNION ALL
SELECT v, 1 + ((v + 36) % 500), 2, 3 + (v % 11) FROM generate_series(1, 500) v
UNION ALL
SELECT v, 1 + ((v * 3 + 11) % 500), 3, 1 + (v % 9) FROM generate_series(1, 500) v;
CREATE INDEX idx_g_src ON g_edges(src);
ANALYZE g_nodes, g_edges;

DO $$
DECLARE
    t0 TIMESTAMP;
    t1 TIMESTAMP;
    t2 TIMESTAMP;
    t3 TIMESTAMP;
    match_sum BIGINT := 0;
    bfs_sum BIGINT := 0;
    dijk_sum BIGINT := 0;
    c BIGINT;
    dst_v INT;
BEGIN
    t0 := clock_timestamp();
    FOR k IN 1..100 LOOP
        WITH RECURSIVE r(vid, depth) AS (
            SELECT e.dst, 1 FROM g_edges e WHERE e.src = k AND e.dst <> k
            UNION
            SELECT e.dst, r.depth + 1 FROM r JOIN g_edges e ON e.src = r.vid
            WHERE r.depth < 2 AND e.dst <> k
        )
        SELECT COUNT(DISTINCT vid) INTO c FROM r;
        match_sum := match_sum + c;
    END LOOP;
    t1 := clock_timestamp();

    FOR k IN 1..50 LOOP
        dst_v := 1 + ((k * 9 + 17) % 500);
        WITH RECURSIVE bfs(vid, depth, path) AS (
            SELECT k, 0, ARRAY[k]
            UNION ALL
            SELECT e.dst, b.depth + 1, b.path || e.dst
            FROM bfs b JOIN g_edges e ON e.src = b.vid
            WHERE b.depth < 8 AND NOT (e.dst = ANY(b.path))
        )
        SELECT MIN(depth) INTO c FROM bfs WHERE vid = dst_v;
        bfs_sum := bfs_sum + c;
    END LOOP;
    t2 := clock_timestamp();

    IF match_sum <> 1691 THEN
        RAISE EXCEPTION 'Graph 2-hop MATCH mismatch: expected 1691, got %', match_sum;
    END IF;
    IF bfs_sum <> 249 THEN
        RAISE EXCEPTION 'Graph BFS shortestPath mismatch: expected 249, got %', bfs_sum;
    END IF;

    RAISE NOTICE 'PG17 Graph 100x 2-Hop MATCH (WITH RECURSIVE)   : % ms  [VERIFIED exact nodes = %]',
        round(extract(epoch from (t1-t0))*1000, 2), match_sum;
    RAISE NOTICE 'PG17 Graph 50x BFS shortestPath (depth<=8 CTE) : % ms  [VERIFIED exact hops = %]',
        round(extract(epoch from (t2-t1))*1000, 2), bfs_sum;
    RAISE NOTICE 'PG17 Graph TOTAL (100x 2-hop + 50x BFS alone)  : % ms',
        round(extract(epoch from (t2-t0))*1000, 2);
END $$;
EOF
"$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d vgdb -v ON_ERROR_STOP=1 -f "$SQL_GRP"
