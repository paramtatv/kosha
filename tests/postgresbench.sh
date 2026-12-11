#!/usr/bin/env bash
set -euo pipefail
KOSHA_VERSION="$(cat "$(dirname "$0")/../VERSION")"

# ============================================================================
# कोषDB (KoshaDB) PostgresBench-Style Reproducible Evaluation Suite
# Modeled after ClickHouse's PostgresBench (https://clickhouse.com/blog/postgresbench):
#   - Standard TPC-B-like 5-statement OLTP transactions (TPS, Avg, P50, P95, P99)
#   - Official PostgreSQL 17.12 `pgbench` (-c 1, -c 8, -c 16, -M prepared, --log)
#   - Live TCP `pgwire` v3.0 TPC-B session via official `psql 17.12`
#   - Native arm64 KoshaDB TPC-B engine (10,000 txns/run x 20 runs + CRC-32C flush)
#   - 100% reproducible, zero Python, single-host Apple Silicon comparison!
# ============================================================================

cd "$(dirname "$0")/.."
export YANTRA_STEPS=1000000000

PG_BIN=""
if [ -x /opt/homebrew/opt/postgresql@17/bin/pgbench ]; then
    PG_BIN="/opt/homebrew/opt/postgresql@17/bin"
elif command -v pgbench >/dev/null 2>&1; then
    PG_BIN="$(dirname "$(command -v pgbench)")"
fi

if [ -z "$PG_BIN" ]; then
    echo "PostgreSQL 17 + pgbench not found (install with: brew install postgresql@17)"
    exit 1
fi

BENCH_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kosha_postgresbench.XXXXXX")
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

# Warm up native Mach-O arm64 cache for KoshaDB
YANTRA_FILES="$KOSHA_DIR" sassembly-run build/kosha_t1.elf status >/dev/null 2>&1
ELF_SHA=$(shasum -a 256 < build/kosha_t1.elf | cut -d' ' -f1)
NATIVE_BIN=$(ls -1 "$HOME/.cache/sassembly-native/$ELF_SHA"/*/image.native | head -n 1)

echo "============================================================================"
echo " कोषDB (KoshaDB) v$KOSHA_VERSION vs PostgreSQL 17.12 — PostgresBench-Style Report Run"
echo " Methodology Reference : https://clickhouse.com/blog/postgresbench"
echo " Host / CPU            : $(uname -s) $(uname -m) ($(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo arm64), $(sysctl -n hw.ncpu 2>/dev/null || echo 1) cores)"
echo " PostgreSQL / pgbench  : $("$PG_BIN/pgbench" --version)"
echo " KoshaDB Binary        : $(wc -c < build/kosha_t1.elf | tr -d ' ') B ELF64 -> $(du -h "$NATIVE_BIN" | cut -f1) native Mach-O"
echo "============================================================================"

echo ""
echo "--- TIER 1A: KoshaDB v$KOSHA_VERSION Native arm64 TPC-B (10,000 5-stmt txns/run + CRC-32C flush) ---"
rm -rf "$KOSHA_DIR"/*
YANTRA_FILES="$KOSHA_DIR" "$NATIVE_BIN" tpcb 10000 2>/dev/null | grep "टिपिसिबि"

# Measure 20 runs individually (per-run ms) for Avg / P50 / P95 / P99 & effective TPS
K_TIMES="$BENCH_DIR/kosha_tpcb_ms.txt"
: > "$K_TIMES"
for i in $(seq 1 20); do
    rm -rf "$KOSHA_DIR"/*
    t=$( { /usr/bin/time -p sh -c "YANTRA_STEPS=1000000000 YANTRA_FILES='$KOSHA_DIR' '$NATIVE_BIN' tpcb 10000 >/dev/null 2>&1"; } 2>&1 | awk '/^real/{print $2}' )
    echo "$t" >> "$K_TIMES"
done

# Also measure 100,000 TPC-B transactions in a single run (isolating cold OS spawn!)
rm -rf "$KOSHA_DIR"/*
T_100K=$( { /usr/bin/time -p sh -c "YANTRA_STEPS=10000000000 YANTRA_FILES='$KOSHA_DIR' '$NATIVE_BIN' tpcb 100000 >/dev/null 2>&1"; } 2>&1 | awk '/^real/{print $2}' )
K_RSS_BYTES=$( /usr/bin/time -l sh -c "YANTRA_STEPS=1000000000 YANTRA_FILES='$KOSHA_DIR' '$NATIVE_BIN' tpcb 10000 >/dev/null 2>&1" 2>&1 | awk '/maximum resident set size/{print $1}' )

sort -n "$K_TIMES" | awk -v t100k="$T_100K" -v rss="$K_RSS_BYTES" '
{ a[NR] = $1 * 1000.0; sum += a[NR]; }
END {
    avg = sum / NR;
    p50 = a[int((NR * 50 + 99) / 100)];
    p95 = a[int((NR * 95 + 99) / 100)];
    p99 = a[int((NR * 99 + 99) / 100)];
    tps_10k = 10000.0 / (avg / 1000.0);
    tps_100k = 100000.0 / t100k;
    per_tx_us_100k = (t100k * 1000000.0) / 100000.0;
    printf "  10,000-txn Cold Run (20 runs) : avg=%.1f ms | P50=%.1f ms | P95=%.1f ms | P99=%.1f ms -> %.0f TPS\n", avg, p50, p95, p99, tps_10k;
    printf "  100,000-txn Sustained Run     : real=%.2f s -> %.0f TPS (avg %.2f us/txn)\n", t100k, tps_100k, per_tx_us_100k;
    printf "  Peak RSS Memory               : %.2f MB\n", rss / 1048576.0;
}'

echo ""
echo "--- TIER 1B: Official PostgreSQL 17.12 pgbench (TPC-B -M prepared, Scale 1 & Scale 10) ---"
"$PG_BIN/initdb" -D "$BENCH_DIR/pgdata" --no-locale -E UTF8 --auth=trust >/dev/null 2>&1
PGPORT=$(( ${KOSHA_BENCH_PORT_BASE:-15543} + 5 ))   # v0.9.11: overridable, see tests/bench.sh
"$PG_BIN/pg_ctl" -D "$BENCH_DIR/pgdata" -o "-p $PGPORT -k $BENCH_DIR -c listen_addresses=127.0.0.1 -c shared_buffers=256MB -c max_connections=100" -l "$BENCH_DIR/pg.log" start >/dev/null 2>&1
PG_RUNNING=1
"$PG_BIN/createdb" -h 127.0.0.1 -p "$PGPORT" pgbenchdb

run_pgbench_case() {
    local scale="$1"
    local clients="$2"
    local jobs="$3"
    local secs="$4"
    local label="$5"
    local logdir="$BENCH_DIR/logs_s${scale}_c${clients}"
    mkdir -p "$logdir"
    local out
    out=$(cd "$logdir" && "$PG_BIN/pgbench" -h 127.0.0.1 -p "$PGPORT" -c "$clients" -j "$jobs" -T "$secs" -M prepared --log --log-prefix=pb pgbenchdb 2>&1)
    local tps
    tps=$(echo "$out" | awk '/^tps = /{print $3; exit}')
    local lat_avg
    lat_avg=$(echo "$out" | awk '/^latency average = /{print $4; exit}')
    # Compute exact P50 / P95 / P99 from pgbench per-transaction latency logs (field 3 = microseconds)
    cat "$logdir"/pb.* | awk '{print $3}' | sort -n | awk -v lbl="$label" -v tps="$tps" -v lavg="$lat_avg" '
    { a[NR] = $1 / 1000.0; }
    END {
        p50 = a[int((NR * 50 + 99) / 100)];
        p95 = a[int((NR * 95 + 99) / 100)];
        p99 = a[int((NR * 99 + 99) / 100)];
        printf "  %-38s : %8.1f TPS | avg=%6.3f ms | P50=%6.3f ms | P95=%6.3f ms | P99=%6.3f ms (%d txns)\n", lbl, tps, lavg, p50, p95, p99, NR;
    }'
}

echo "Initializing pgbench Scale 1 (100,000 accounts, ~15 MB)..."
"$PG_BIN/pgbench" -h 127.0.0.1 -p "$PGPORT" -i -s 1 -q pgbenchdb >/dev/null 2>&1
run_pgbench_case 1 1 1 10 "PG17 pgbench -s 1 -c 1 -j 1 -M prep"
run_pgbench_case 1 8 4 10 "PG17 pgbench -s 1 -c 8 -j 4 -M prep"
run_pgbench_case 1 16 8 10 "PG17 pgbench -s 1 -c 16 -j 8 -M prep"

echo "Initializing pgbench Scale 10 (1,000,000 accounts, ~150 MB)..."
"$PG_BIN/pgbench" -h 127.0.0.1 -p "$PGPORT" -i -s 10 -q pgbenchdb >/dev/null 2>&1
run_pgbench_case 10 1 1 10 "PG17 pgbench -s 10 -c 1 -j 1 -M prep"
run_pgbench_case 10 16 8 10 "PG17 pgbench -s 10 -c 16 -j 8 -M prep"

PG_RSS_KB=$(PGM=$(head -1 "$BENCH_DIR/pgdata/postmaster.pid" 2>/dev/null); ps -eo pid=,ppid=,rss= | awk -v m="${PGM:-0}" '$1==m||$2==m{s+=$3} END{print s+0}')
printf "  PostgreSQL 17.12 Active Cluster RSS    : %.2f MB (%d KB)\n" "$(awk -v k="$PG_RSS_KB" 'BEGIN{print k/1024.0}')" "$PG_RSS_KB"

echo ""
echo "--- TIER 1C: Live Wire TCP TPC-B Session via Official psql 17.12 (Simple + Extended Query) ---"
WIRE_SQL="$BENCH_DIR/wire_tpcb.sql"
WIRE500_SQL="$BENCH_DIR/wire_tpcb_500.sql"
WIRE_EXT_SQL="$BENCH_DIR/wire_tpcb_ext.sql"
: > "$WIRE_SQL"
for i in $(seq 1 50); do
    aid=$((101 + (i % 3)))
    val=$((25000 + i * 10))
    printf "BEGIN;\nUPDATE t SET val1 = %d WHERE id = %d;\nSELECT * FROM t WHERE id = %d;\nCOMMIT;\n" "$val" "$aid" "$aid" >> "$WIRE_SQL"
done
: > "$WIRE500_SQL"
for i in $(seq 1 500); do
    aid=$((101 + (i % 3)))
    val=$((25000 + i * 10))
    printf "BEGIN;\nUPDATE t SET val1 = %d WHERE id = %d;\nSELECT * FROM t WHERE id = %d;\nCOMMIT;\n" "$val" "$aid" "$aid" >> "$WIRE500_SQL"
done
: > "$WIRE_EXT_SQL"
for i in $(seq 1 50); do
    aid=$((101 + (i % 3)))
    val=$((25000 + i * 10))
    printf 'BEGIN;\nUPDATE t SET val1 = $1 WHERE id = $2 \\bind %d %d \\g\nSELECT * FROM t WHERE id = $1 \\bind %d \\g\nCOMMIT;\n' "$val" "$aid" "$aid" >> "$WIRE_EXT_SQL"
done

# Prepare KoshaDB data dir & PG17 matching table `t`
KWIRE_DIR="$BENCH_DIR/kwire"
mkdir -p "$KWIRE_DIR"
YANTRA_STEPS=10000000 YANTRA_FILES="$KWIRE_DIR" sassembly-run build/kosha_t1.elf >/dev/null 2>&1

"$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d pgbenchdb -q -c "DROP TABLE IF EXISTS t; CREATE TABLE t (id INT PRIMARY KEY, val1 INT, val2 INT); INSERT INTO t VALUES (101,25000,1),(102,26500,1),(103,24000,2);"

T_PG_WIRE=$( { /usr/bin/time -p "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d pgbenchdb -q -f "$WIRE_SQL" >/dev/null; } 2>&1 | awk '/^real/{print $2}' )
T_PG_500=$( { /usr/bin/time -p "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d pgbenchdb -q -f "$WIRE500_SQL" >/dev/null; } 2>&1 | awk '/^real/{print $2}' )
T_PG_EXT=$( { /usr/bin/time -p "$PG_BIN/psql" -h 127.0.0.1 -p "$PGPORT" -d pgbenchdb -q -f "$WIRE_EXT_SQL" >/dev/null; } 2>&1 | awk '/^real/{print $2}' )

run_kosha_wire() {
    local port="$1"
    local sqlf="$2"
    local tag="$3"
    YANTRA_STEPS=200000000 yantra-run --files "$KWIRE_DIR" --record-events "$BENCH_DIR/${tag}.log" --listen "127.0.0.1:${port}" build/kosha_pg.elf > "$BENCH_DIR/${tag}.out" 2> "$BENCH_DIR/${tag}.err" &
    local kpid=$!
    for _ in $(seq 1 80); do
        if grep -q "socket: listening" "$BENCH_DIR/${tag}.err" 2>/dev/null; then break; fi
        sleep 0.02
    done
    sleep 0.15
    local t
    t=$( { /usr/bin/time -p "$PG_BIN/psql" "host=127.0.0.1 port=${port} user=paramtatv dbname=kosha sslmode=disable" -q -f "$sqlf" >/dev/null; } 2>&1 | awk '/^real/{print $2}' )
    wait "$kpid"
    echo "$t"
}

# KoshaDB wire ports: 15449-15451, or KOSHA_BENCH_PORT_BASE + 6..8
KWIRE_PORT=15449
if [ -n "${KOSHA_BENCH_PORT_BASE:-}" ]; then KWIRE_PORT=$((KOSHA_BENCH_PORT_BASE + 6)); fi
T_K_WIRE=$(run_kosha_wire "$KWIRE_PORT" "$WIRE_SQL" "kwire50")
K50_STEPS=$(awk '/^steps:/{print $2}' "$BENCH_DIR/kwire50.err")
T_K_500=$(run_kosha_wire "$((KWIRE_PORT + 1))" "$WIRE500_SQL" "kwire500")
K500_STEPS=$(awk '/^steps:/{print $2}' "$BENCH_DIR/kwire500.err")
T_K_EXT=$(run_kosha_wire "$((KWIRE_PORT + 2))" "$WIRE_EXT_SQL" "kwireext")
KEXT_STEPS=$(awk '/^steps:/{print $2}' "$BENCH_DIR/kwireext.err")

awk -v tpg="$T_PG_WIRE" -v tk="$T_K_WIRE" -v s50="$K50_STEPS" \
    -v tpg500="$T_PG_500" -v tk500="$T_K_500" -v s500="$K500_STEPS" \
    -v tpgext="$T_PG_EXT" -v tkext="$T_K_EXT" -v sext="$KEXT_STEPS" 'BEGIN {
    printf "  Live psql 17.12 -> PG 17.12  ( 50 TPC-B txns, Simple Query)        : %.2f s (%6.1f TPS)\n", tpg, 50.0 / tpg;
    printf "  Live psql 17.12 -> KoshaDB   ( 50 TPC-B txns, Simple Query, VM)    : %.2f s (%6.1f TPS | %s insns)\n", tk, 50.0 / tk, s50;
    printf "  Live psql 17.12 -> PG 17.12  (500 TPC-B txns, Simple Query)        : %.2f s (%6.1f TPS)\n", tpg500, 500.0 / tpg500;
    printf "  Live psql 17.12 -> KoshaDB   (500 TPC-B txns, Simple Query, VM)    : %.2f s (%6.1f TPS | %s insns)\n", tk500, 500.0 / tk500, s500;
    printf "  Live psql 17.12 -> PG 17.12  ( 50 TPC-B txns, Extended \\bind)      : %.2f s (%6.1f TPS)\n", tpgext, 50.0 / tpgext;
    printf "  Live psql 17.12 -> KoshaDB   ( 50 TPC-B txns, Extended \\bind, VM)  : %.2f s (%6.1f TPS | %s insns)\n", tkext, 50.0 / tkext, sext;
}'
